// Offline deterministic address, key ordering and RIPEMD160 vectors.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"math/big"
	"os"
	"reflect"

	"github.com/ontio/ontology-crypto/ec"
	"github.com/ontio/ontology-crypto/keypair"
	sdk "github.com/ontio/ontology-go-sdk"
	sdkutils "github.com/ontio/ontology-go-sdk/utils"
	"github.com/ontio/ontology/common"
	"github.com/ontio/ontology/core/program"
	"github.com/ontio/ontology/core/types"
	"golang.org/x/crypto/ripemd160"
)

type keyRecord struct {
	ID                  string `json:"id"`
	Native              bool   `json:"native"`
	SerializedPublicHex string `json:"serializedPublicHex"`
	UncompressedHex     string `json:"uncompressedHex"`
	ScriptHex           string `json:"scriptHex"`
	WireHex             string `json:"wireHex"`
	Base58              string `json:"base58"`
}
type multisigRecord struct {
	ID                 string   `json:"id"`
	Group              string   `json:"group"`
	KeyIDs             []string `json:"keyIDs"`
	SortedPublicHex    []string `json:"sortedPublicHex"`
	Threshold          int      `json:"threshold"`
	ScriptHex          string   `json:"scriptHex"`
	WireHex            string   `json:"wireHex"`
	Base58             string   `json:"base58"`
	BookkeepersWireHex string   `json:"bookkeepersWireHex"`
}
type digestRecord struct {
	InputHex  string `json:"inputHex"`
	Repeat    int    `json:"repeat"`
	DigestHex string `json:"digestHex"`
}
type fixture struct {
	Revision        string           `json:"goSDKRevision"`
	Source          string           `json:"source"`
	Keys            []keyRecord      `json:"keys"`
	Multisignatures []multisigRecord `json:"multisignatures"`
	Digests         []digestRecord   `json:"digests"`
	Sorts           []sortRecord     `json:"sorts"`
	VMCodes         []vmRecord       `json:"vmCodes"`
}
type vmRecord struct {
	InputHex string `json:"inputHex"`
	WireHex  string `json:"wireHex"`
	Base58   string `json:"base58"`
}
type sortRecord struct {
	Source string   `json:"source"`
	Input  []string `json:"input"`
	Sorted []string `json:"sorted"`
}

func check(err error) {
	if err != nil {
		panic(err)
	}
}
func decode(s string) []byte       { d, e := hex.DecodeString(s); check(e); return d }
func wire(a common.Address) string { return hex.EncodeToString(a[:]) }
func export() fixture {
	var input struct {
		Keys []struct {
			ID                  string `json:"id"`
			Native              bool   `json:"native"`
			SerializedPublicHex string `json:"serializedPublicHex"`
			UncompressedHex     string `json:"uncompressedHex"`
		} `json:"keys"`
	}
	raw, err := os.ReadFile("../../Tests/OntMigrationTests/Fixtures/cryptography.json")
	check(err)
	check(json.Unmarshal(raw, &input))
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "derived deterministic cases from fixed cryptography.json public keys, negative generator points, and pinned Go core/types,address/program/keypair.SortPublicKeys; no node or random inputs"}
	keys := map[string]keypair.PublicKey{}
	client := new(sdk.OntologySdk)
	add := func(id string, native bool, public keypair.PublicKey, uncompressed []byte) {
		keys[id] = public
		address := types.AddressFromPubKey(public)
		if client.GetAdddrByPubKey(public) != address.ToBase58() {
			panic("SDK single-key address wrapper mismatch")
		}
		f.Keys = append(f.Keys, keyRecord{id, native, hex.EncodeToString(keypair.SerializePublicKey(public)), hex.EncodeToString(uncompressed), hex.EncodeToString(program.ProgramFromPubKey(public)), wire(address), address.ToBase58()})
	}
	for _, v := range input.Keys {
		key, e := keypair.DeserializePublicKey(decode(v.SerializedPublicHex))
		check(e)
		add(v.ID, v.Native, key, decode(v.UncompressedHex))
	}
	for _, item := range []struct {
		id       string
		curve    byte
		ethereum bool
	}{{"negative-P256", 2, false}, {"negative-P384", 3, false}, {"negative-P521", 4, false}, {"negative-k1", 5, false}, {"negative-SM2", 20, false}, {"negative-Ethereum", 5, true}} {
		curve, e := keypair.GetCurve(item.curve)
		check(e)
		d := new(big.Int).Sub(curve.Params().N, big.NewInt(1))
		private := ec.ConstructPrivateKey(d.Bytes(), curve)
		if item.ethereum {
			pub := &ec.EthereumPublicKey{&private.PublicKey}
			add(item.id, true, pub, append([]byte{4}, append(private.X.FillBytes(make([]byte, 32)), private.Y.FillBytes(make([]byte, 32))...)...))
			continue
		}
		algorithm := ec.ECDSA
		if item.curve == 20 {
			algorithm = ec.SM2
		}
		pub := &ec.PublicKey{Algorithm: algorithm, PublicKey: &private.PublicKey}
		add(item.id, item.curve != 20, pub, ec.EncodePublicKey(pub.PublicKey, false))
	}
	addMulti := func(id, group string, ids []string, m int) {
		pubs := []keypair.PublicKey{}
		for _, id := range ids {
			pubs = append(pubs, keys[id])
		}
		script, e := program.ProgramFromMultiPubKey(pubs, m)
		check(e)
		address, e := types.AddressFromMultiPubKeys(pubs, m)
		check(e)
		sdkAddress, e := client.GetMultiAddr(pubs, m)
		check(e)
		if sdkAddress != address.ToBase58() {
			panic("SDK multisignature address wrapper mismatch")
		}
		bookkeepers, e := types.AddressFromBookkeepers(pubs)
		check(e)
		sorted := []string{}
		for _, key := range keypair.SortPublicKeys(pubs) {
			sorted = append(sorted, hex.EncodeToString(keypair.SerializePublicKey(key)))
		}
		f.Multisignatures = append(f.Multisignatures, multisigRecord{id, group, ids, sorted, m, hex.EncodeToString(script), wire(address), address.ToBase58(), wire(bookkeepers)})
	}
	addMulti("opposite-Y", "native", []string{"negative-P256", "P256"}, 1)
	addMulti("native-mixed", "native", []string{"Ethereum", "negative-Ethereum", "Ed25519", "secp256k1", "negative-k1", "SM2-P256", "P521", "negative-P521", "P384", "negative-P384", "P256", "negative-P256"}, 8)
	addMulti("duplicates-preserved", "native", []string{"P256", "P256"}, 2)
	all := []string{}
	for i := len(f.Keys) - 1; i >= 0; i-- {
		all = append(all, f.Keys[i].ID)
	}
	for _, m := range []int{1, 8, 16} {
		addMulti(fmt.Sprintf("all-16-of-%d", m), "extra", all, m)
	}
	for _, n := range []int{0, 1, 3, 55, 56, 63, 64, 65, 127, 128, 129, 1000000} {
		message := bytes.Repeat([]byte("a"), n)
		h := ripemd160.New()
		h.Write(message)
		f.Digests = append(f.Digests, digestRecord{"61", n, hex.EncodeToString(h.Sum(nil))})
	}
	// Original fixed public keys and expected order from keypair.TestSort.
	expected := []string{
		"0344422f19706e1433aa18d4e9fc586bbd8e707b1a8a9ca56668bf07dbb3a63a5b",
		"0244422f19706e1433aa18d4e9fc586bbd8e707b1a8a9ca56668bf07dbb3a63a5b",
		"026b302e2b2bece0f31aab29115833279f51ec1e2eb72bca79a5f2319b3e6e0801",
		"120403003ec1e93945b898b916a36d349f8495cdae04b4181c39b6a2cae159e0a9f75f2266bb9b943d5496d892ebe489cae61a927b2b44c8fc94aeda3d8b1457a215ae961e",
		"131402a7491e289e13cdea16833ccc0dd320abf8a7e93ebc4ae3854403910f3ce27ffc",
		"14193950df28273780665fbd586043903bb8f59e1e8fa8c81e3146a6fd01ec381608",
		"15043d53e1b1186c8aa80948f319c0659f8cb72d9f8580e7bea69b1c46b5b219741d67fce2fbdbd43183fbca40afea1098260ceade8a77cb19bf160810fcd3557f27",
	}
	original := sortRecord{Source: "ontology-crypto v1.2.2/keypair/publist_test.go TestSort; original fixed data", Sorted: expected}
	public := []keypair.PublicKey{}
	for _, index := range []int{4, 1, 2, 0, 5, 3, 6} {
		original.Input = append(original.Input, expected[index])
		key, e := keypair.DeserializePublicKey(decode(expected[index]))
		check(e)
		public = append(public, key)
	}
	for i, key := range keypair.SortPublicKeys(public) {
		if hex.EncodeToString(keypair.SerializePublicKey(key)) != expected[i] {
			panic("upstream fixed sort test failed")
		}
	}
	f.Sorts = append(f.Sorts, original)
	for _, code := range []string{"", "00", "51ac", "00ff01"} {
		address, e := sdkutils.GetContractAddress(code)
		check(e)
		if address != common.AddressFromVmCode(decode(code)) {
			panic("contract address wrapper mismatch")
		}
		f.VMCodes = append(f.VMCodes, vmRecord{code, wire(address), address.ToBase58()})
	}
	return f
}
func main() {
	output := flag.String("output", "", "export canonical fixture")
	verify := flag.String("verify", "", "verify complete deterministic fixture or Swift output")
	flag.Parse()
	f := export()
	if *verify != "" {
		raw, e := os.ReadFile(*verify)
		check(e)
		var actual fixture
		check(json.Unmarshal(raw, &actual))
		if !reflect.DeepEqual(actual, f) {
			panic("address/digest/key ordering coverage differs from pinned Go")
		}
		fmt.Println("Go accepted 16 public keys, 6 multisignature cases, 12 RIPEMD160 vectors and original TestSort data")
		return
	}
	if *output == "" {
		panic("specify -output or -verify")
	}
	raw, e := json.MarshalIndent(f, "", "  ")
	check(e)
	check(os.WriteFile(*output, append(raw, '\n'), 0644))
}
