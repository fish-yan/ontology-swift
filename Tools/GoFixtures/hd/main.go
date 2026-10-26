// Offline BIP39/P256-HD interoperability vectors. All phrases are public test data.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"reflect"

	"github.com/ontio/go-bip32"
	"github.com/ontio/ontology-crypto/keypair"
	sdk "github.com/ontio/ontology-go-sdk"
	"github.com/ontio/ontology-go-sdk/bip44"
	"github.com/ontio/ontology/core/types"
	bip39 "github.com/tyler-smith/go-bip39"
)

type node struct {
	Path           []uint32 `json:"path"`
	PrivateHex     string   `json:"privateHex"`
	PublicHex      string   `json:"publicHex"`
	ChainCodeHex   string   `json:"chainCodeHex"`
	FingerprintHex string   `json:"fingerprintHex"`
	Depth          byte     `json:"depth"`
	ChildIndex     uint32   `json:"childIndex"`
	Xprv           string   `json:"xprv"`
	Xpub           string   `json:"xpub"`
	Address        string   `json:"address"`
}
type vector struct {
	Source     string `json:"source"`
	Phrase     string `json:"phrase"`
	Canonical  bool   `json:"canonical"`
	EntropyHex string `json:"entropyHex"`
	Passphrase string `json:"passphrase"`
	SeedHex    string `json:"seedHex"`
	Nodes      []node `json:"nodes"`
}
type fixture struct {
	Revision string   `json:"goSDKRevision"`
	Vectors  []vector `json:"vectors"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func export() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a"}
	client := new(sdk.OntologySdk)
	add := func(phrase, entropy, passphrase, source string, canonical bool) {
		seed := bip39.NewSeed(phrase, passphrase)
		master, e := bip32.NewMasterKey(seed)
		check(e)
		v := vector{Source: source, Phrase: phrase, Canonical: canonical, EntropyHex: entropy, Passphrase: passphrase, SeedHex: hex.EncodeToString(seed)}
		paths := [][]uint32{{}, {0}, {0x80000000}, {0x8000002c, 0x80000400, 0x80000000, 0, 0}, {0x8000002c, 0x80000400, 0x80000000, 0, 1}, {0x8000002c, 0x80000400, 0x80000000, 0, 2}, {0x8000002c, 0x80000400, 0x80000000, 0, 3}, {0x8000002c, 0x80000400, 0x80000000, 0, 0x80000000}, {0x8000002c, 0x80000400, 0x80000000, 0, 0xffffffff}}
		expectedOriginal := []string{"915f5df65c75afe3293ed613970a1661b0b28d0cb711f21c489d8785977df0cd", "dbf1090889ba8b19aa01fa31c8b1ce29828bd2fa664afd95cc62e6055b74e112", "1487a8e53e4f4e2e1991781bcd14b3d334d3b2965cb48c976b234da29d7cf242", "79f85da015f079469c6e04aa0fc23523187d0f72c29450073d858ddeed272617"}
		for _, path := range paths {
			key := master
			for _, index := range path {
				key, e = key.NewChildKey(index)
				check(e)
			}
			public := key.PublicKey().Key
			pub, e := keypair.DeserializePublicKey(public)
			check(e)
			index := uint32(0)
			for _, b := range key.ChildNumber {
				index = (index << 8) | uint32(b)
			}
			address := types.AddressFromPubKey(pub)
			v.Nodes = append(v.Nodes, node{path, hex.EncodeToString(key.Key), hex.EncodeToString(public), hex.EncodeToString(key.ChainCode), hex.EncodeToString(key.FingerPrint), key.Depth, index, key.B58Serialize(), key.PublicKey().B58Serialize(), address.ToBase58()})
			if len(path) == 5 && passphrase == "" {
				sdkKey, e := client.GetPrivateKeyFromMnemonicCodesStrBip44(phrase, path[4])
				check(e)
				if !bytes.Equal(sdkKey, key.Key) {
					panic("SDK mnemonic derivation differs")
				}
				if source == "ont_sdk_test.go TestGenerateMemory; original fixed phrase/private keys" && path[4] < 4 && hex.EncodeToString(sdkKey) != expectedOriginal[path[4]] {
					panic("original SDK test failed")
				}
				direct, e := bip44.NewKeyFromMasterKey(master, 0x80000400, 0x80000000, 0, path[4])
				check(e)
				if direct.B58Serialize() != key.B58Serialize() {
					panic("BIP44 master wrapper differs")
				}
				if canonical {
					checked, e := bip44.NewKeyFromMnemonic(phrase, 0x80000400, 0x80000000, 0, path[4])
					check(e)
					if checked.B58Serialize() != key.B58Serialize() {
						panic("BIP44 mnemonic wrapper differs")
					}
				}
			}
		}
		f.Vectors = append(f.Vectors, v)
	}
	for _, size := range []int{16, 20, 24, 28, 32} {
		entropy := make([]byte, size)
		for i := range entropy {
			entropy[i] = byte(i)
		}
		phrase, e := bip39.NewMnemonic(entropy)
		check(e)
		recovered, e := bip39.EntropyFromMnemonic(phrase)
		check(e)
		if !bytes.Equal(recovered, entropy) {
			panic("entropy round trip failed")
		}
		add(phrase, hex.EncodeToString(entropy), "", "derived deterministic entropy bytes 00..n from pinned go-bip39", true)
	}
	original := "ecology cricket napkin scrap board purpose picnic toe bean heart coast retire"
	entropy, e := bip39.EntropyFromMnemonic(original)
	check(e)
	add(original, hex.EncodeToString(entropy), "", "ont_sdk_test.go TestGenerateMemory; original fixed phrase/private keys", true)
	for _, passphrase := range []string{"TREZOR", "é", "e\u0301"} {
		add(original, hex.EncodeToString(entropy), passphrase, "derived raw UTF8 passphrase cases; Go does not apply NFKD", true)
	}
	for _, phrase := range []string{"not a mnemonic", " " + original + " ", "ecology  cricket napkin scrap board purpose picnic toe bean heart coast retire"} {
		add(phrase, "", "", "derived SDK unchecked recovery compatibility cases", false)
	}
	return f
}
func main() {
	output := flag.String("output", "", "export deterministic fixture")
	verify := flag.String("verify", "", "verify complete fixture or Swift output")
	flag.Parse()
	canonical := export()
	if *verify != "" {
		raw, e := os.ReadFile(*verify)
		check(e)
		var actual fixture
		check(json.Unmarshal(raw, &actual))
		if !reflect.DeepEqual(actual, canonical) {
			panic("incomplete or incompatible mnemonic/HD data")
		}
		fmt.Printf("Go accepted %d mnemonic/seed records and %d complete HD nodes\n", len(actual.Vectors), len(actual.Vectors)*9)
		return
	}
	if *output == "" {
		panic("specify -output or -verify")
	}
	raw, e := json.MarshalIndent(canonical, "", "  ")
	check(e)
	check(os.WriteFile(*output, append(raw, '\n'), 0644))
}
