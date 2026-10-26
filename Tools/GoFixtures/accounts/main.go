// SDK Account/AccountData vectors built from the existing public encrypted-key fixtures.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"reflect"

	"github.com/ontio/ontology-crypto/ec"
	"github.com/ontio/ontology-crypto/keypair"
	signature "github.com/ontio/ontology-crypto/signature"
	sdk "github.com/ontio/ontology-go-sdk"
	"github.com/ontio/ontology/core/types"
)

type record struct {
	ID          string              `json:"id"`
	Native      bool                `json:"native"`
	PrivateHex  string              `json:"privateHex"`
	PasswordHex string              `json:"passwordHex"`
	Parameters  keypair.ScryptParam `json:"parameters"`
	AccountJSON string              `json:"accountJSON"`
}
type curveCheck struct {
	Algorithm byte `json:"algorithm"`
	Curve     byte `json:"curve"`
	Go        bool `json:"go"`
	Expected  bool `json:"expected"`
}
type schemeCheck struct {
	Algorithm byte `json:"algorithm"`
	Scheme    byte `json:"scheme"`
	Valid     bool `json:"valid"`
}
type nameCheck struct {
	Algorithm byte   `json:"algorithm"`
	Name      string `json:"name"`
}
type prefixCheck struct {
	InputHex string `json:"inputHex"`
	Name     string `json:"name"`
}
type fixture struct {
	Revision string        `json:"goSDKRevision"`
	Records  []record      `json:"records"`
	Curves   []curveCheck  `json:"curves"`
	Schemes  []schemeCheck `json:"schemes"`
	Names    []nameCheck   `json:"names"`
	Prefixes []prefixCheck `json:"prefixes"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func decode(s string) []byte { d, e := hex.DecodeString(s); check(e); return d }
func accountData(r record) *sdk.AccountData {
	var d sdk.AccountData
	check(json.Unmarshal([]byte(r.AccountJSON), &d))
	d.SetScript(&r.Parameters)
	return &d
}
func export() fixture {
	raw, e := os.ReadFile("../../Tests/OntMigrationTests/Fixtures/protection.json")
	check(e)
	var input struct {
		Records []struct {
			ID            string
			Native        bool
			PrivateHex    string
			PasswordHex   string
			Parameters    keypair.ScryptParam
			ProtectedJSON string
		}
	}
	check(json.Unmarshal(raw, &input))
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a"}
	for _, v := range input.Records {
		if v.ID == "original-default" {
			continue
		} // keypair's arbitrary AAD is not a wallet account address.
		var protected keypair.ProtectedKey
		check(json.Unmarshal([]byte(v.ProtectedJSON), &protected))
		private, e := keypair.DecryptWithCustomScrypt(&protected, decode(v.PasswordHex), &v.Parameters)
		check(e)
		scheme := signature.SHA256withECDSA
		if protected.Alg == "Ed25519" {
			scheme = signature.SHA512withEDDSA
		} else if key, ok := private.(*ec.PrivateKey); ok {
			switch key.Params().Name {
			case "P-224":
				scheme = signature.SHA224withECDSA
			case "P-384":
				scheme = signature.SHA384withECDSA
			case "P-521":
				scheme = signature.SHA512withECDSA
			case "sm2p256v1":
				if protected.Alg == "SM2" {
					scheme = signature.SM3withSM2
				}
			}
		}
		data := &sdk.AccountData{Label: "账户 " + v.ID, PubKey: hex.EncodeToString(keypair.SerializePublicKey(private.Public())), SigSch: scheme.Name(), IsDefault: false, Lock: true}
		data.SetKeyPair(&protected)
		data.SetScript(&v.Parameters)
		account, e := data.GetAccount(decode(v.PasswordHex))
		check(e)
		if !bytes.Equal(keypair.SerializePrivateKey(account.GetPrivateKey()), decode(v.PrivateHex)) {
			panic("SDK account private key differs")
		}
		if account.Address.ToBase58() != protected.Address || account.GetSigScheme() != scheme {
			panic("SDK account metadata differs")
		}
		signed, e := account.Sign([]byte("account Go interop"))
		check(e)
		decoded, e := signature.Deserialize(signed)
		check(e)
		if !signature.Verify(account.GetPublicKey(), []byte("account Go interop"), decoded) {
			panic("SDK account signature failed")
		}
		copy := data.Clone()
		copy.SetScript(data.GetScrypt())
		raw, e := json.Marshal(copy)
		check(e)
		f.Records = append(f.Records, record{v.ID, v.Native, v.PrivateHex, v.PasswordHex, v.Parameters, string(raw)})
	}
	for _, algorithm := range []byte{0, 0x12, 0x13, 0x14, 0x15, 255} {
		f.Names = append(f.Names, nameCheck{algorithm, sdk.GetKeyTypeString(keypair.KeyType(algorithm))})
		for _, curve := range []byte{1, 2, 3, 4, 5, 20, 25, 255} {
			actual := sdk.CheckKeyTypeCurve(keypair.KeyType(algorithm), curve)
			// The Go helper has no default rejection and returns true for unknown types.
			expected := actual
			if algorithm != 0x12 && algorithm != 0x13 && algorithm != 0x14 {
				expected = false
			}
			f.Curves = append(f.Curves, curveCheck{algorithm, curve, actual, expected})
		}
		for scheme := byte(0); scheme < 12; scheme++ {
			f.Schemes = append(f.Schemes, schemeCheck{algorithm, scheme, sdk.CheckSigScheme(keypair.KeyType(algorithm), signature.SignatureScheme(scheme))})
		}
		for _, curve := range []byte{1, 2, 3, 4, 5, 20, 25, 255} {
			input := []byte{algorithm, curve}
			f.Prefixes = append(f.Prefixes, prefixCheck{hex.EncodeToString(input), sdk.GetCurveName(input)})
		}
	}
	for _, input := range [][]byte{{}, {2}, {2, 3}, {3, 3}, {4, 2}} {
		f.Prefixes = append(f.Prefixes, prefixCheck{hex.EncodeToString(input), sdk.GetCurveName(input)})
	}
	return f
}

type generated struct {
	Scheme       byte                `json:"scheme"`
	PasswordHex  string              `json:"passwordHex"`
	Parameters   keypair.ScryptParam `json:"parameters"`
	AccountJSON  string              `json:"accountJSON"`
	SignatureHex string              `json:"signatureHex"`
}

func main() {
	output := flag.String("output", "", "export deterministic data")
	verify := flag.String("verify", "", "verify full fixture or Swift output")
	generatedPath := flag.String("verify-generated", "", "verify the complete eleven-scheme Swift account factory")
	flag.Parse()
	if *generatedPath != "" {
		raw, e := os.ReadFile(*generatedPath)
		check(e)
		var records []generated
		check(json.Unmarshal(raw, &records))
		if len(records) != 11 {
			panic("incomplete generated scheme coverage")
		}
		seen := map[byte]bool{}
		for _, r := range records {
			if r.Scheme > 10 || seen[r.Scheme] {
				panic("unknown/duplicate generated scheme")
			}
			seen[r.Scheme] = true
			data := accountData(record{Parameters: r.Parameters, AccountJSON: r.AccountJSON})
			account, e := data.GetAccount(decode(r.PasswordHex))
			check(e)
			expected := sdk.NewAccount(signature.SignatureScheme(r.Scheme))
			if expected == nil {
				panic("unexpected factory scheme")
			}
			if keypair.GetKeyType(account.GetPublicKey()) != keypair.GetKeyType(expected.GetPublicKey()) || sdk.GetCurveName(keypair.SerializePublicKey(account.GetPublicKey())) != sdk.GetCurveName(keypair.SerializePublicKey(expected.GetPublicKey())) || account.GetSigScheme() != signature.SignatureScheme(r.Scheme) {
				panic("generated factory descriptor mismatch")
			}
			address := types.AddressFromPubKey(account.GetPublicKey())
			if address.ToBase58() != data.Address {
				panic("generated account address mismatch")
			}
			sig, e := signature.Deserialize(decode(r.SignatureHex))
			check(e)
			if !signature.Verify(account.GetPublicKey(), []byte("Swift account factory"), sig) {
				panic("generated Swift account signature rejected")
			}
		}
		fmt.Println("Go accepted eleven generated Swift account schemes and signatures")
		return
	}
	expected := export()
	if *verify != "" {
		raw, e := os.ReadFile(*verify)
		check(e)
		var actual fixture
		check(json.Unmarshal(raw, &actual))
		if len(actual.Records) != len(expected.Records) {
			panic("incomplete account data coverage")
		}
		for i, r := range actual.Records {
			a := accountData(r)
			b := accountData(expected.Records[i])
			if !reflect.DeepEqual(a, b) {
				panic("account exchange fields differ from Go")
			}
			account, e := a.GetAccount(decode(r.PasswordHex))
			check(e)
			if hex.EncodeToString(keypair.SerializePrivateKey(account.GetPrivateKey())) != r.PrivateHex {
				panic("Swift account rejected by Go")
			}
			expected.Records[i].AccountJSON = r.AccountJSON
		}
		if !reflect.DeepEqual(actual, expected) {
			panic("account/helper metadata differs")
		}
		fmt.Printf("Go accepted %d accounts and complete helper tables\n", len(actual.Records))
		return
	}
	if *output == "" {
		panic("specify -output or -verify")
	}
	raw, e := json.MarshalIndent(expected, "", "  ")
	check(e)
	check(os.WriteFile(*output, append(raw, '\n'), 0644))
}
