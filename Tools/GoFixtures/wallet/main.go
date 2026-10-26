// Complete Go wallets derived from the existing account/controller fixtures.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"reflect"
	"strings"

	"github.com/ontio/ontology-crypto/keypair"
	signature "github.com/ontio/ontology-crypto/signature"
	sdk "github.com/ontio/ontology-go-sdk"
)

type record struct {
	ID          string `json:"id"`
	Native      bool   `json:"native"`
	PrivateHex  string `json:"privateHex"`
	PasswordHex string `json:"passwordHex"`
	WalletJSON  string `json:"walletJSON"`
}
type fixture struct {
	Revision string   `json:"goSDKRevision"`
	Source   string   `json:"source"`
	Records  []record `json:"records"`
}
type output struct {
	Group   string `json:"group"`
	Records []struct {
		ID           string `json:"id"`
		WalletJSON   string `json:"walletJSON"`
		SignatureHex string `json:"signatureHex"`
	} `json:"records"`
}

func check(err error) {
	if err != nil {
		panic(err)
	}
}
func decoded(value string) []byte { raw, err := hex.DecodeString(value); check(err); return raw }
func normalized(value string) interface{} {
	decoder := json.NewDecoder(strings.NewReader(value))
	decoder.UseNumber()
	var result interface{}
	check(decoder.Decode(&result))
	return result
}
func open(raw, passwordHex, privateHex string) *sdk.Account {
	// Only the Go compatibility tool uses a temporary file for upstream's
	// path-only API. Swift wallet storage never falls back to a file.
	file, err := os.CreateTemp("", "ont-go-wallet-*.json")
	check(err)
	path := file.Name()
	defer os.Remove(path)
	_, err = file.WriteString(raw)
	check(err)
	check(file.Close())
	client := sdk.NewOntologySdk()
	if _, err := client.CreateWallet(path); err == nil {
		panic("SDK CreateWallet overwrote existing wallet")
	}
	newPath := path + "-created"
	defer os.Remove(newPath)
	created, err := client.CreateWallet(newPath)
	check(err)
	check(created.Save())
	if _, err := client.CreateWallet(newPath); err == nil {
		panic("SDK duplicate creation accepted")
	}
	reopened, err := client.OpenWallet(newPath)
	check(err)
	if reopened.GetAccountCount() != 0 {
		panic("SDK created wallet was not empty")
	}
	if _, err := client.OpenWallet(path + "-missing"); err == nil {
		panic("SDK missing wallet opened")
	}
	wallet, err := client.OpenWallet(path)
	check(err)
	if wallet.GetAccountCount() != 1 || wallet.GetIdentityCount() != 1 {
		panic("Go wallet entry counts differ")
	}
	account, err := wallet.GetAccountByIndex(1, decoded(passwordHex))
	check(err)
	if !bytes.Equal(keypair.SerializePrivateKey(account.GetPrivateKey()), decoded(privateHex)) {
		panic("Go wallet account differs")
	}
	identity, err := wallet.GetIdentityByIndex(1)
	check(err)
	controller, err := identity.GetControllerByIndex(1, decoded(passwordHex))
	check(err)
	if !bytes.Equal(keypair.SerializePrivateKey(controller.GetPrivateKey()), decoded(privateHex)) {
		panic("Go wallet controller differs")
	}
	if _, err := wallet.GetDefaultAccountData(); err != nil {
		panic(err)
	}
	if _, err := wallet.GetDefaultIdentity(); err != nil {
		panic(err)
	}
	return account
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
	raw, err = os.ReadFile("../../Tests/OntMigrationTests/Fixtures/identity.json")
	check(err)
	var identities struct {
		Records []struct {
			ID           string `json:"id"`
			IdentityJSON string `json:"identityJSON"`
		}
	}
	check(json.Unmarshal(raw, &identities))
	byID := map[string]string{}
	for _, item := range identities.Records {
		byID[item.ID] = item.IdentityJSON
	}
	result := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "derived from all 19 accounts.json and identity.json records; WalletData encoding and real OpenWallet account/controller decryption; vendor integer is a new unknown-field boundary"}
	for _, item := range accounts.Records {
		var account sdk.AccountData
		check(json.Unmarshal([]byte(item.AccountJSON), &account))
		var identity sdk.IdentityData
		check(json.Unmarshal([]byte(byID[item.ID]), &identity))
		wallet := sdk.WalletData{Name: "钱包 " + item.ID, Version: "1.1", Scrypt: &item.Parameters, Accounts: []*sdk.AccountData{&account}, Identities: []*sdk.IdentityData{&identity}, Extra: "wallet extra " + item.ID}
		raw, err := json.Marshal(wallet)
		check(err)
		var fields map[string]json.RawMessage
		check(json.Unmarshal(raw, &fields))
		fields["vendor"] = json.RawMessage(`{"integer":9007199254740993}`)
		raw, err = json.Marshal(fields)
		check(err)
		open(string(raw), item.PasswordHex, item.PrivateHex)
		result.Records = append(result.Records, record{item.ID, item.Native, item.PrivateHex, item.PasswordHex, string(raw)})
	}
	if len(result.Records) != 19 {
		panic("incomplete source fixtures")
	}
	return result
}
func main() {
	destination := flag.String("output", "", "export deterministic fixture")
	verify := flag.String("verify", "", "verify full deterministic fixture")
	swift := flag.String("verify-swift", "", "verify real Swift wallet output")
	flag.Parse()
	expected := export()
	if *swift != "" {
		raw, err := os.ReadFile(*swift)
		check(err)
		var actual output
		check(json.Unmarshal(raw, &actual))
		if actual.Group != "native" && actual.Group != "extra" {
			panic("unknown group")
		}
		selected := map[string]record{}
		for _, item := range expected.Records {
			if item.Native == (actual.Group == "native") {
				selected[item.ID] = item
			}
		}
		if len(actual.Records) != len(selected) {
			panic("incomplete actual wallet output")
		}
		for _, item := range actual.Records {
			original, ok := selected[item.ID]
			if !ok {
				panic("unknown/duplicate wallet")
			}
			delete(selected, item.ID)
			if !reflect.DeepEqual(normalized(original.WalletJSON), normalized(item.WalletJSON)) {
				panic("wallet exchange data changed")
			}
			account := open(item.WalletJSON, original.PasswordHex, original.PrivateHex)
			signed, err := signature.Deserialize(decoded(item.SignatureHex))
			check(err)
			if signed.Scheme != account.GetSigScheme() || !signature.Verify(account.GetPublicKey(), []byte("wallet Go interop"), signed) {
				panic("Go rejected wallet service signature")
			}
		}
		fmt.Printf("Go accepted %d %s complete wallet round trips and signatures\n", len(actual.Records), actual.Group)
		return
	}
	if *verify != "" {
		raw, err := os.ReadFile(*verify)
		check(err)
		var actual fixture
		check(json.Unmarshal(raw, &actual))
		if !reflect.DeepEqual(actual, expected) {
			panic("wallet fixture differs")
		}
		fmt.Println("Go verified all 19 complete wallet fixtures")
		return
	}
	if *destination == "" {
		panic("specify -output, -verify or -verify-swift")
	}
	raw, err := json.MarshalIndent(expected, "", "  ")
	check(err)
	check(os.WriteFile(*destination, append(raw, '\n'), 0644))
}
