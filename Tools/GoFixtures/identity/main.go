// Identity/controller fixtures reuse all encrypted account test records.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"reflect"

	"github.com/ontio/ontology-crypto/keypair"
	signature "github.com/ontio/ontology-crypto/signature"
	sdk "github.com/ontio/ontology-go-sdk"
)

type record struct {
	ID             string              `json:"id"`
	Native         bool                `json:"native"`
	PrivateHex     string              `json:"privateHex"`
	PasswordHex    string              `json:"passwordHex"`
	Parameters     keypair.ScryptParam `json:"parameters"`
	ControllerJSON string              `json:"controllerJSON"`
	IdentityJSON   string              `json:"identityJSON"`
}
type fixture struct {
	Revision string   `json:"goSDKRevision"`
	Source   string   `json:"source"`
	Records  []record `json:"records"`
}
type outputRecord struct {
	ID              string `json:"id"`
	ControllerJSON  string `json:"controllerJSON"`
	IdentityJSON    string `json:"identityJSON"`
	SignatureHex    string `json:"signatureHex"`
	ReencryptedJSON string `json:"reencryptedJSON"`
	NewPasswordHex  string `json:"newPasswordHex"`
}
type generatedRecord struct {
	Scheme         byte                `json:"scheme"`
	PasswordHex    string              `json:"passwordHex"`
	Parameters     keypair.ScryptParam `json:"parameters"`
	ControllerJSON string              `json:"controllerJSON"`
	SignatureHex   string              `json:"signatureHex"`
}
type output struct {
	Group     string            `json:"group"`
	Records   []outputRecord    `json:"records"`
	Generated []generatedRecord `json:"generated"`
}

func check(err error) {
	if err != nil {
		panic(err)
	}
}
func decode(value string) []byte { raw, err := hex.DecodeString(value); check(err); return raw }
func encoded(value interface{}) string {
	raw, err := json.Marshal(value)
	check(err)
	return string(raw)
}
func jsonEqual(a, b string) bool {
	var left, right interface{}
	check(json.Unmarshal([]byte(a), &left))
	check(json.Unmarshal([]byte(b), &right))
	return reflect.DeepEqual(left, right)
}
func loadController(raw string, parameters *keypair.ScryptParam) *sdk.ControllerData {
	var data sdk.ControllerData
	check(json.Unmarshal([]byte(raw), &data))
	return sdk.NewControllerDataFromProtectedKey(data.ID, data.Public, data.GetKeyPair(), data.SigSch, parameters)
}
func export() fixture {
	raw, err := os.ReadFile("../../Tests/OntMigrationTests/Fixtures/accounts.json")
	check(err)
	var accounts struct {
		Records []struct {
			ID          string              `json:"id"`
			Native      bool                `json:"native"`
			PrivateHex  string              `json:"privateHex"`
			PasswordHex string              `json:"passwordHex"`
			Parameters  keypair.ScryptParam `json:"parameters"`
			AccountJSON string              `json:"accountJSON"`
		}
	}
	check(json.Unmarshal(raw, &accounts))
	result := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "derived from all 19 accounts.json encrypted Go test vectors; NewControllerDataFromProtectedKey / GetController and IdentityData exchange format; no new random fixture data"}
	for _, item := range accounts.Records {
		var account sdk.AccountData
		check(json.Unmarshal([]byte(item.AccountJSON), &account))
		controller := sdk.NewControllerDataFromProtectedKey("controller-"+item.ID, account.PubKey, account.GetKeyPair(), account.SigSch, &item.Parameters)
		recovered, err := controller.GetController(decode(item.PasswordHex))
		check(err)
		if !bytes.Equal(keypair.SerializePrivateKey(recovered.GetPrivateKey()), decode(item.PrivateHex)) {
			panic("Go controller private key differs")
		}
		id, err := sdk.CreateID([]byte(item.ID))
		check(err)
		identity := &sdk.IdentityData{ID: id, Label: "身份 " + item.ID, Lock: true, IsDefault: true, Control: []*sdk.ControllerData{controller}, Extra: map[string]interface{}{"source": item.ID}}
		recoveredIdentity, err := sdk.NewIdentityFromIdentityData(identity)
		check(err)
		if recoveredIdentity.ControllerCount() != 1 {
			panic("Go identity lost controller")
		}
		_, err = recoveredIdentity.GetControllerByIndex(1, decode(item.PasswordHex))
		check(err)
		result.Records = append(result.Records, record{item.ID, item.Native, item.PrivateHex, item.PasswordHex, item.Parameters, encoded(controller), encoded(identity)})
	}
	if len(result.Records) != 19 {
		panic("incomplete source accounts")
	}
	return result
}
func verifySwift(expected fixture, path string) {
	raw, err := os.ReadFile(path)
	check(err)
	var actual output
	check(json.Unmarshal(raw, &actual))
	if actual.Group != "native" && actual.Group != "extra" {
		panic("invalid output group")
	}
	selected := map[string]record{}
	for _, item := range expected.Records {
		if item.Native == (actual.Group == "native") {
			selected[item.ID] = item
		}
	}
	if len(actual.Records) != len(selected) {
		panic("incomplete output")
	}
	seen := map[string]bool{}
	for _, item := range actual.Records {
		original, ok := selected[item.ID]
		if !ok || seen[item.ID] {
			panic("unexpected or repeated record")
		}
		seen[item.ID] = true
		if !jsonEqual(item.ControllerJSON, original.ControllerJSON) || !jsonEqual(item.IdentityJSON, original.IdentityJSON) {
			panic("exchange metadata differs")
		}
		controller := loadController(item.ControllerJSON, &original.Parameters)
		recovered, err := controller.GetController(decode(original.PasswordHex))
		check(err)
		if !bytes.Equal(keypair.SerializePrivateKey(recovered.GetPrivateKey()), decode(original.PrivateHex)) {
			panic("imported private key differs")
		}
		signed, err := signature.Deserialize(decode(item.SignatureHex))
		check(err)
		if signed.Scheme != recovered.GetSigScheme() || !signature.Verify(recovered.GetPublicKey(), []byte("controller Go interop"), signed) {
			panic("Swift signature invalid")
		}
		changed := loadController(item.ReencryptedJSON, &original.Parameters)
		if changed.ID != controller.ID || changed.Public != controller.Public || changed.SigSch != controller.SigSch || item.NewPasswordHex != "010203" {
			panic("reencrypted metadata changed")
		}
		opened, err := changed.GetController(decode(item.NewPasswordHex))
		check(err)
		if !bytes.Equal(keypair.SerializePrivateKey(opened.GetPrivateKey()), decode(original.PrivateHex)) {
			panic("reencrypted private key differs")
		}
	}
	expectedSchemes := map[byte]bool{}
	for scheme := byte(0); scheme < 11; scheme++ {
		native := scheme != 0 && scheme != 4 && scheme != 9
		if native == (actual.Group == "native") {
			expectedSchemes[scheme] = true
		}
	}
	if len(actual.Generated) != len(expectedSchemes) {
		panic("incomplete factory output")
	}
	for _, item := range actual.Generated {
		if !expectedSchemes[item.Scheme] {
			panic("unknown or duplicate factory scheme")
		}
		delete(expectedSchemes, item.Scheme)
		data := loadController(item.ControllerJSON, &item.Parameters)
		controller, err := data.GetController(decode(item.PasswordHex))
		check(err)
		expected := sdk.NewAccount(signature.SignatureScheme(item.Scheme))
		if expected == nil || keypair.GetKeyType(controller.GetPublicKey()) != keypair.GetKeyType(expected.GetPublicKey()) || sdk.GetCurveName(keypair.SerializePublicKey(controller.GetPublicKey())) != sdk.GetCurveName(keypair.SerializePublicKey(expected.GetPublicKey())) || controller.GetSigScheme() != signature.SignatureScheme(item.Scheme) || controller.ID != fmt.Sprintf("generated-%d", item.Scheme) {
			panic("factory metadata differs")
		}
		signed, err := signature.Deserialize(decode(item.SignatureHex))
		check(err)
		if signed.Scheme != controller.GetSigScheme() || !signature.Verify(controller.GetPublicKey(), []byte("controller factory"), signed) {
			panic("factory signature invalid")
		}
	}
	fmt.Printf("Go verified %d %s controller factory schemes and signatures\n", len(actual.Generated), actual.Group)

	fmt.Printf("Go verified %d %s controller exchanges, signatures, identities and password changes\n", len(actual.Records), actual.Group)
}
func main() {
	destination := flag.String("output", "", "export fixture")
	verify := flag.String("verify", "", "verify full deterministic fixture")
	swift := flag.String("verify-swift", "", "verify actual Swift exchange and signatures")
	flag.Parse()
	expected := export()
	if *swift != "" {
		verifySwift(expected, *swift)
		return
	}
	if *verify != "" {
		raw, err := os.ReadFile(*verify)
		check(err)
		var actual fixture
		check(json.Unmarshal(raw, &actual))
		if !reflect.DeepEqual(expected, actual) {
			panic("fixture differs from pinned Go")
		}
		fmt.Println("Go verified all 19 controller and identity fixtures")
		return
	}
	if *destination == "" {
		panic("specify -output, -verify or -verify-swift")
	}
	raw, err := json.MarshalIndent(expected, "", "  ")
	check(err)
	check(os.WriteFile(*destination, append(raw, '\n'), 0644))
}
