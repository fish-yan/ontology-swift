// Deterministic ONT ID construction and Go verification of fresh Swift signatures.
// Normal verification never signs with Go or contacts a blockchain node.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"github.com/ontio/ontology-crypto/keypair"
	cryptoSig "github.com/ontio/ontology-crypto/signature"
	sdk "github.com/ontio/ontology-go-sdk"
	"github.com/ontio/ontology/common"
	coreSig "github.com/ontio/ontology/core/signature"
	"github.com/ontio/ontology/core/types"
	"github.com/ontio/ontology/core/validation"
	"os"
	"reflect"
)

type attribute struct {
	Key       string `json:"keyHex"`
	ValueType string `json:"valueTypeHex"`
	Value     string `json:"valueHex"`
}
type record struct {
	ID             string      `json:"id"`
	Operation      string      `json:"operation"`
	Identity       string      `json:"identityHex"`
	Attributes     []attribute `json:"attributes"`
	Selector       string      `json:"selectorHex"`
	NewKey         string      `json:"newKeyHex"`
	Controller     string      `json:"controllerHex"`
	Index          uint32      `json:"index"`
	Profile        string      `json:"profile"`
	Chain          uint32      `json:"chainID"`
	Nonce          uint32      `json:"nonce"`
	Unsigned       string      `json:"unsignedHex"`
	SignedUnsigned string      `json:"signedUnsignedHex"`
	Hash           string      `json:"hashHex"`
}
type fixture struct {
	Revision      string   `json:"goSDKRevision"`
	Source        string   `json:"source"`
	OriginalTests []string `json:"originalGoTests"`
	Keys          []string `json:"publishedTestKeys"`
	Records       []record `json:"records"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func hx(b []byte) string  { return hex.EncodeToString(b) }
func raw(s string) []byte { b, e := hex.DecodeString(s); check(e); return b }
func unsigned(tx *types.MutableTransaction) string {
	v, e := tx.IntoImmutable()
	check(e)
	return hx(v.Raw[:len(v.Raw)-1])
}
func construct(c *sdk.OntologySdk, r record, public keypair.PublicKey) (*types.MutableTransaction, error) {
	id := string(raw(r.Identity))
	key := raw(r.NewKey)
	selector := raw(r.Selector)
	controller := string(raw(r.Controller))
	attributes := make([]*sdk.DDOAttribute, 0, len(r.Attributes))
	for _, a := range r.Attributes {
		attributes = append(attributes, &sdk.DDOAttribute{Key: raw(a.Key), ValueType: raw(a.ValueType), Value: raw(a.Value)})
	}
	switch r.Operation {
	case "register":
		return c.Native.OntId.NewRegIDWithPublicKeyTransaction(500, 20000, id, public)
	case "registerWithAttributes":
		return c.Native.OntId.NewRegIDWithAttributesTransaction(500, 20000, id, public, attributes)
	case "revoke":
		return c.Native.OntId.NewRevokeIDTransaction(500, 20000, id, r.Index)
	case "addKey":
		return c.Native.OntId.NewAddKeyTransaction(500, 20000, id, key, public, controller)
	case "addKeyByIndex":
		return c.Native.OntId.NewAddKeyByIndexTransaction(500, 20000, id, key, r.Index, controller)
	case "removeKey":
		return c.Native.OntId.NewRemoveKeyTransaction(500, 20000, id, key, public)
	case "removeKeyByIndex":
		return c.Native.OntId.NewRemoveKeyByIndexTransaction(500, 20000, id, key, r.Index)
	case "addAttributes":
		return c.Native.OntId.NewAddAttributesTransaction(500, 20000, id, attributes, public)
	case "addAttributesByIndex":
		return c.Native.OntId.NewAddAttributesByIndexTransaction(500, 20000, id, attributes, r.Index)
	case "removeAttribute":
		return c.Native.OntId.NewRemoveAttributeTransaction(500, 20000, id, selector, public)
	case "removeAttributeByIndex":
		return c.Native.OntId.NewRemoveAttributeByIndexTransaction(500, 20000, id, selector, r.Index)
	default:
		panic(r.Operation)
	}
}
func accounts(keys []string) []*sdk.Account {
	a := []*sdk.Account{}
	for _, key := range keys {
		v, e := sdk.NewAccountFromPrivateKey(raw(key), cryptoSig.SHA256withECDSA)
		check(e)
		a = append(a, v)
	}
	return a
}
func signers(r record, a []*sdk.Account) []*sdk.Account {
	if r.Profile == "separatePayer" || r.Profile == "layer2" {
		return []*sdk.Account{a[1], a[0]}
	}
	return []*sdk.Account{a[0]}
}
func export() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "actual public OntId transaction constructors, SetSignerAddresses; no Go signing or node access. Original attribute triple key=1,valueType=3,value=2 copied from native_contract_test.go TestOntId; published ont_sdk_test.go private keys; fixed CreateID nonce replaces random identity. Added empty/binary/duplicate attributes, UInt32 endpoints, payer deduplication and Layer2 domain. Signed preimages use inspected SignAllToTransaction address ordering, not wrapper execution.", OriginalTests: []string{"native_contract_test.go:TestOntId"}, Keys: []string{"75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb7cf", "75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb8cf", "75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb9cf"}}
	a := accounts(f.Keys)
	id, e := sdk.CreateID([]byte("ont-sdk-stage6-write"))
	check(e)
	inputs := []record{
		{Identity: hx([]byte(id)), Attributes: []attribute{{"31", "33", "32"}}, Selector: "31", NewKey: hx(keypair.SerializePublicKey(a[2].PublicKey)), Controller: hx([]byte(id)), Index: 1},
		{Identity: "", Attributes: []attribute{}, Selector: "", NewKey: "", Controller: "", Index: 0},
		{Identity: "ff0001", Attributes: []attribute{{"00ff", "e4b8ad00", "ff0001"}, {"00ff", "", ""}}, Selector: "00ff", NewKey: "ff0001", Controller: "ff0001", Index: 4294967295},
	}
	for ii, input := range inputs {
		for _, op := range []string{"register", "registerWithAttributes", "revoke", "addKey", "addKeyByIndex", "removeKey", "removeKeyByIndex", "addAttributes", "addAttributesByIndex", "removeAttribute", "removeAttributeByIndex"} {
			for _, profile := range []string{"single", "separatePayer", "samePayer", "layer2"} {
				r := input
				r.ID = fmt.Sprintf("%d-%s-%s", ii, op, profile)
				r.Operation = op
				r.Profile = profile
				r.Nonce = uint32(len(f.Records) + 1)
				if profile == "layer2" {
					r.Chain = 1
				}
				c := sdk.NewOntologySdk()
				tx, e := construct(c, r, a[0].PublicKey)
				check(e)
				tx.Nonce = r.Nonce
				r.Unsigned = unsigned(tx)
				addresses := []common.Address{}
				for _, signer := range signers(r, a) {
					addresses = append(addresses, signer.Address)
				}
				if profile == "samePayer" {
					addresses = append(addresses, a[0].Address)
				}
				check(c.SetSignerAddresses(tx, addresses...))
				r.SignedUnsigned = unsigned(tx)
				immutable, e := tx.IntoImmutable()
				check(e)
				r.Hash = immutable.Hash().ToHexString()
				f.Records = append(f.Records, r)
			}
		}
	}
	return f
}
func verifySigned(r record, signed string, a []*sdk.Account) {
	b := raw(signed)
	tx, e := types.TransactionFromRawBytes(b)
	check(e)
	if !bytes.Equal(tx.Raw, b) || tx.Hash().ToHexString() != r.Hash || !bytes.HasPrefix(b, raw(r.SignedUnsigned)) {
		panic("transaction bytes/hash changed: " + r.ID)
	}
	expected := signers(r, a)
	if len(tx.Sigs) != len(expected) {
		panic("witness count changed: " + r.ID)
	}
	h := tx.SigHashForChain(r.Chain)
	for i, s := range tx.Sigs {
		if s.M != 1 || len(s.PubKeys) != 1 || len(s.SigData) != 1 || !bytes.Equal(keypair.SerializePublicKey(s.PubKeys[0]), keypair.SerializePublicKey(expected[i].PublicKey)) {
			panic("witness metadata changed: " + r.ID)
		}
		if coreSig.Verify(s.PubKeys[0], h[:], s.SigData[0]) != nil {
			panic("Go signature rejected: " + r.ID)
		}
	}
	if r.Chain == 0 && validation.VerifyTransaction(tx, true) != 0 {
		panic("Go transaction validation rejected: " + r.ID)
	}
}
func main() {
	output := flag.String("output", "", "export")
	verify := flag.String("verify", "", "verify frozen fixture")
	swift := flag.String("verify-swift", "", "verify Swift signatures")
	flag.Parse()
	f := export()
	switch {
	case *output != "":
		b, e := json.MarshalIndent(f, "", "  ")
		check(e)
		check(os.WriteFile(*output, append(b, '\n'), 0644))
	case *verify != "":
		var previous fixture
		b, e := os.ReadFile(*verify)
		check(e)
		check(json.Unmarshal(b, &previous))
		if !reflect.DeepEqual(previous, f) {
			panic("ONT ID constructors changed")
		}
	case *swift != "":
		var outputs []struct {
			ID       string `json:"id"`
			Unsigned string `json:"unsignedHex"`
			Signed   string `json:"signedHex"`
			Hash     string `json:"hashHex"`
		}
		b, e := os.ReadFile(*swift)
		check(e)
		check(json.Unmarshal(b, &outputs))
		if len(outputs) != len(f.Records) {
			panic("incomplete outputs")
		}
		a := accounts(f.Keys)
		for i, o := range outputs {
			r := f.Records[i]
			if o.ID != r.ID || o.Unsigned != r.Unsigned || o.Hash != r.Hash {
				panic("Swift differs: " + r.ID)
			}
			verifySigned(r, o.Signed, a)
		}
	default:
		panic("specify output/verify/verify-swift")
	}
	fmt.Printf("Go checked %d ONT ID transaction cases\n", len(f.Records))
}
