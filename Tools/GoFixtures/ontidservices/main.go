// Normal verification constructs deterministic preimages and verifies signatures.
// Only explicit -output samples three actual Go verification RPC calls once.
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
	sc "github.com/ontio/ontology-go-sdk/common"
	"github.com/ontio/ontology/common"
	coreSig "github.com/ontio/ontology/core/signature"
	"github.com/ontio/ontology/core/types"
	"github.com/ontio/ontology/core/validation"
	"github.com/ontio/ontology/smartcontract/service/native/ontid"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"
	"strings"
)

type participant struct {
	Identity string `json:"identityHex"`
	Index    uint32 `json:"keyIndex"`
}
type record struct {
	ID                string        `json:"id"`
	Operation         string        `json:"operation"`
	Identity          string        `json:"identityHex"`
	Index             uint32        `json:"index"`
	SignIndex         uint32        `json:"signIndex"`
	VerificationIndex uint64        `json:"verificationIndex"`
	PublicKey         string        `json:"publicKeyHex"`
	Controller        string        `json:"controllerHex"`
	ServiceID         string        `json:"serviceIDHex"`
	ServiceType       string        `json:"serviceTypeHex"`
	Endpoint          string        `json:"endpointHex"`
	Contexts          []string      `json:"contextsHex"`
	Participants      []participant `json:"participants"`
	Profile           string        `json:"profile"`
	Chain             uint32        `json:"chainID"`
	Nonce             uint32        `json:"nonce"`
	Unsigned          string        `json:"unsignedHex"`
	SignedUnsigned    string        `json:"signedUnsignedHex"`
	Hash              string        `json:"hashHex"`
	OriginalUnsigned  string        `json:"originalGoUnsignedHex,omitempty"`
	Response          string        `json:"responseJSON,omitempty"`
	GoAccepted        bool          `json:"goAccepted"`
	GoPanics          bool          `json:"goPanics"`
	SwiftAccepted     bool          `json:"swiftAccepted"`
	Value             bool          `json:"value"`
}
type sample struct {
	RecordID string `json:"recordID"`
	Signed   string `json:"signedHex"`
	Value    bool   `json:"value"`
}
type fixture struct {
	Revision      string   `json:"goSDKRevision"`
	Source        string   `json:"source"`
	Keys          []string `json:"publishedTestKeys"`
	Transactions  []record `json:"transactions"`
	Verifications []record `json:"verifications"`
	Samples       []sample `json:"actualGoVerificationSamples,omitempty"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func raw(s string) []byte { b, e := hex.DecodeString(s); check(e); return b }
func hx(b []byte) string  { return hex.EncodeToString(b) }
func unsigned(t *types.MutableTransaction) string {
	v, e := t.IntoImmutable()
	check(e)
	return hx(v.Raw[:len(v.Raw)-1])
}
func accounts(keys []string) []*sdk.Account {
	a := []*sdk.Account{}
	for _, k := range keys {
		v, e := sdk.NewAccountFromPrivateKey(raw(k), cryptoSig.SHA256withECDSA)
		check(e)
		a = append(a, v)
	}
	return a
}
func participants(ps []participant) []ontid.Signer {
	s := []ontid.Signer{}
	for _, p := range ps {
		s = append(s, ontid.Signer{Id: raw(p.Identity), Index: p.Index})
	}
	return s
}
func signers(r record, a []*sdk.Account) []*sdk.Account {
	switch r.Profile {
	case "one", "signature":
		return []*sdk.Account{a[0]}
	case "duplicate", "controller":
		return []*sdk.Account{a[0], a[1]}
	case "unsignedController":
		return nil
	default:
		return []*sdk.Account{a[2], a[0], a[1]}
	}
}
func construct(c *sdk.OntologySdk, r record, original bool) (*types.MutableTransaction, error) {
	id := string(raw(r.Identity))
	key := raw(r.PublicKey)
	controller := string(raw(r.Controller))
	s := participants(r.Participants)
	switch r.Operation {
	case "addNewAuthKey":
		return c.Native.OntId.NewAddNewAuthKeyTransaction(500, 20000, id, key, controller, r.SignIndex)
	case "addNewAuthKeyByController":
		return c.Native.OntId.NewAddNewAuthKeyByControllerTransaction(500, 20000, id, key, controller, s)
	case "addNewAuthKeyByRecovery":
		return c.Native.OntId.NewAddNewAuthKeyByRecoveryTransaction(500, 20000, id, key, controller, s)
	case "setAuthKey", "setAuthKeyByController", "setAuthKeyByRecovery":
		if original {
			switch r.Operation {
			case "setAuthKey":
				return c.Native.OntId.NewSetAuthKeyTransaction(500, 20000, id, r.Index, r.SignIndex)
			case "setAuthKeyByController":
				return c.Native.OntId.NewSetAuthKeyByControllerTransaction(500, 20000, id, r.Index, s)
			default:
				return c.Native.OntId.NewSetAuthKeyByRecoveryTransaction(500, 20000, id, r.Index, s)
			}
		}
		var fields interface{} = struct {
			ID        []byte
			Index     uint32
			SignIndex uint32
		}{[]byte(id), r.Index, r.SignIndex}
		if r.Operation != "setAuthKey" {
			fields = struct {
				ID      []byte
				Index   uint32
				Signers []byte
			}{[]byte(id), r.Index, ontid.SerializeSigners(s)}
		}
		return c.Native.NewNativeInvokeTransaction(500, 20000, 0, sdk.ONT_ID_CONTRACT_ADDRESS, r.Operation, []interface{}{fields})
	case "removeAuthKey":
		return c.Native.OntId.NewRemoveAuthKeyTransaction(500, 20000, id, r.Index, r.SignIndex)
	case "removeAuthKeyByController":
		return c.Native.OntId.NewRemoveAuthKeyByControllerTransaction(500, 20000, id, r.Index, s)
	case "removeAuthKeyByRecovery":
		return c.Native.OntId.NewRemoveAuthKeyByRecoveryTransaction(500, 20000, id, r.Index, s)
	case "addService":
		return c.Native.OntId.NewAddServiceTransaction(500, 20000, id, raw(r.ServiceID), raw(r.ServiceType), raw(r.Endpoint), r.Index)
	case "updateService":
		return c.Native.OntId.NewUpdateServiceTransaction(500, 20000, id, raw(r.ServiceID), raw(r.ServiceType), raw(r.Endpoint), r.Index)
	case "removeService":
		return c.Native.OntId.NewRemoveServiceTransaction(500, 20000, id, raw(r.ServiceID), r.Index)
	case "addContext", "removeContext":
		contexts := [][]byte{}
		for _, s := range r.Contexts {
			contexts = append(contexts, raw(s))
		}
		if r.Operation == "addContext" {
			return c.Native.OntId.NewAddContextTransaction(500, 20000, id, contexts, r.Index)
		}
		return c.Native.OntId.NewRemoveContextTransaction(500, 20000, id, contexts, r.Index)
	case "verifySignature":
		return c.Native.NewNativeInvokeTransaction(0, 0, 0, sdk.ONT_ID_CONTRACT_ADDRESS, r.Operation, []interface{}{struct {
			ID    string
			Index uint64
		}{id, r.VerificationIndex}})
	case "verifyController":
		return c.Native.NewNativeInvokeTransaction(0, 0, 0, sdk.ONT_ID_CONTRACT_ADDRESS, r.Operation, []interface{}{struct {
			ID      string
			Signers []byte
		}{id, ontid.SerializeSigners(s)}})
	default:
		panic(r.Operation)
	}
}
func prepare(c *sdk.OntologySdk, r *record, a []*sdk.Account) {
	tx, e := construct(c, *r, false)
	check(e)
	tx.Nonce = r.Nonce
	r.Unsigned = unsigned(tx)
	addresses := []common.Address{}
	for _, s := range signers(*r, a) {
		addresses = append(addresses, s.Address)
	}
	if len(addresses) > 0 {
		check(c.SetSignerAddresses(tx, addresses...))
	}
	r.SignedUnsigned = unsigned(tx)
	v, e := tx.IntoImmutable()
	check(e)
	r.Hash = v.Hash().ToHexString()
}
func evaluate(response string) (accepted, panics, value bool) {
	defer func() {
		if recover() != nil {
			panics = true
			accepted = false
		}
	}()
	var p sc.PreExecResult
	if json.Unmarshal([]byte(response), &p) != nil {
		return
	}
	v, e := p.Result.ToBool()
	return e == nil, false, v
}
func build() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "actual public ONT ID constructors except corrected setAuthKey method names (original Go addNewAuthKey bytes retained). Original core CaseAuthentication indices 1/1, CaseService someService/sss/http;;s;s;s;;s, CaseContext URL list including duplicate entries; random identity replaced by fixed CreateID input and published SDK keys. Added empty/binary inputs, UInt32/UInt64 boundaries and payer/domain profiles. Verification preimages mirror public wrappers; bool expectations use actual Go PreExecResult.ToBool. Only explicit export samples actual VerifySignature and signed/unsigned VerifyController calls against local httptest; normal verify validates frozen samples without new Go signing. No blockchain node or VM execution.", Keys: []string{"75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb7cf", "75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb8cf", "75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb9cf"}}
	a := accounts(f.Keys)
	id, e := sdk.CreateID([]byte("ont-sdk-stage6-auth"))
	check(e)
	inputs := []record{
		{Identity: hx([]byte(id)), Index: 1, SignIndex: 1, VerificationIndex: 1, PublicKey: hx(keypair.SerializePublicKey(a[1].PublicKey)), Controller: hx([]byte(id)), ServiceID: hx([]byte("someService")), ServiceType: hx([]byte("sss")), Endpoint: hx([]byte("http;;s;s;s;;s")), Contexts: []string{hx([]byte("https://www.w3.org/ns0/did/v1")), hx([]byte("https://ontid.ont.io0/did/v1")), hx([]byte("https://ontid.ont.io0/did/v1"))}, Participants: []participant{{hx([]byte(id)), 1}, {hx([]byte(id)), 2}}},
		{Contexts: []string{}, Participants: []participant{}},
		{Identity: "ff0001", Index: 4294967295, SignIndex: 4294967295, VerificationIndex: 18446744073709551615, PublicKey: "ff0001", Controller: "ff00", ServiceID: "00ff", ServiceType: hx([]byte("服务\x00😀")), Endpoint: "ff00", Contexts: []string{"ff00", "", "ff00"}, Participants: []participant{{"ff0001", 0}, {"ff0001", 4294967295}}},
	}
	for ii, input := range inputs {
		for _, op := range []string{"addNewAuthKey", "addNewAuthKeyByController", "addNewAuthKeyByRecovery", "setAuthKey", "setAuthKeyByController", "setAuthKeyByRecovery", "removeAuthKey", "removeAuthKeyByController", "removeAuthKeyByRecovery", "addService", "updateService", "removeService", "addContext", "removeContext"} {
			for _, profile := range []string{"one", "multiple", "duplicate", "layer2"} {
				r := input
				r.ID = fmt.Sprintf("%d-%s-%s", ii, op, profile)
				r.Operation = op
				r.Profile = profile
				r.Nonce = uint32(len(f.Transactions) + 1)
				if profile == "layer2" {
					r.Chain = 1
				}
				c := sdk.NewOntologySdk()
				prepare(c, &r, a)
				if strings.HasPrefix(op, "setAuthKey") {
					tx, e := construct(c, r, true)
					check(e)
					tx.Nonce = r.Nonce
					r.OriginalUnsigned = unsigned(tx)
					if r.OriginalUnsigned == r.Unsigned {
						panic("missing method correction")
					}
				}
				f.Transactions = append(f.Transactions, r)
			}
		}
	}
	responses := []string{`{"State":1,"Gas":0,"Result":"01"}`, `{"State":1,"Gas":0,"Result":"00"}`, `{"State":1,"Gas":0,"Result":"not-hex"}`, `{"State":1,"Gas":0,"Result":[]}`, `{"State":1,"Gas":0}`, `{"State":0,"Gas":0,"Result":"01"}`, `{"State":1,"Gas":0,"Result":null}`}
	for ii, input := range inputs {
		for _, profile := range []string{"signature", "controller", "unsignedController"} {
			for _, chain := range []uint32{0, 1} {
				for ri, response := range responses {
					r := input
					r.ID = fmt.Sprintf("%d-%s-%d-%d", ii, profile, chain, ri)
					r.Operation = "verifyController"
					if profile == "signature" {
						r.Operation = "verifySignature"
					}
					r.Profile = profile
					r.Chain = chain
					r.Nonce = uint32(len(f.Verifications) + 1)
					r.Response = response
					r.GoAccepted, r.GoPanics, r.Value = evaluate(response)
					r.SwiftAccepted = r.GoAccepted && ri != 5
					prepare(sdk.NewOntologySdk(), &r, a)
					f.Verifications = append(f.Verifications, r)
				}
			}
		}
	}
	return f
}
func verifySigned(r record, serialized string, a []*sdk.Account) {
	b := raw(serialized)
	tx, e := types.TransactionFromRawBytes(b)
	check(e)
	if !bytes.Equal(tx.Raw, b) || !bytes.HasPrefix(b, raw(r.SignedUnsigned)) || tx.Hash().ToHexString() != r.Hash {
		panic("signed preimage mismatch: " + r.ID)
	}
	ss := signers(r, a)
	if len(tx.Sigs) != len(ss) {
		panic("witness count mismatch")
	}
	h := tx.SigHashForChain(r.Chain)
	for i, s := range tx.Sigs {
		if s.M != 1 || len(s.PubKeys) != 1 || len(s.SigData) != 1 || !bytes.Equal(keypair.SerializePublicKey(s.PubKeys[0]), keypair.SerializePublicKey(ss[i].PublicKey)) {
			panic("wrong witness")
		}
		if coreSig.Verify(s.PubKeys[0], h[:], s.SigData[0]) != nil {
			panic("Go signature rejected: " + r.ID)
		}
	}
	if r.Chain == 0 && len(ss) > 0 && validation.VerifyTransaction(tx, true) != 0 {
		panic("Go transaction rejected")
	}
}
func samples(f fixture) []sample {
	a := accounts(f.Keys)
	out := []sample{}
	for _, profile := range []string{"signature", "controller", "unsignedController"} {
		var r record
		for _, v := range f.Verifications {
			if v.ID == "0-"+profile+"-0-0" {
				r = v
				break
			}
		}
		if r.ID == "" {
			panic("missing sample spec")
		}
		var serialized string
		server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, request *http.Request) {
			var body struct {
				ID     string
				Method string
				Params []json.RawMessage
			}
			check(json.NewDecoder(request.Body).Decode(&body))
			if body.Method != "sendrawtransaction" || len(body.Params) != 2 || string(body.Params[1]) != "1" {
				panic("not read-only pre-execution")
			}
			check(json.Unmarshal(body.Params[0], &serialized))
			fmt.Fprintf(w, `{"id":%q,"error":0,"result":%s}`, body.ID, r.Response)
		}))
		c := sdk.NewOntologySdk()
		c.NewRpcClient().SetAddress(server.URL).SetHttpClient(server.Client())
		var value bool
		var e error
		if profile == "signature" {
			value, e = c.Native.OntId.VerifySignature(string(raw(r.Identity)), r.VerificationIndex, a[0])
		} else {
			ss := signers(r, a)
			value, e = c.Native.OntId.VerifyController(string(raw(r.Identity)), participants(r.Participants), ss)
		}
		server.Close()
		check(e)
		if serialized == "" || !value {
			panic("missing actual SDK sample")
		}
		out = append(out, sample{r.ID, serialized, value})
	}
	return out
}
func verifySamples(f fixture, samples_ []sample) {
	if len(samples_) != 3 {
		panic("missing actual Go samples")
	}
	a := accounts(f.Keys)
	for i, profile := range []string{"signature", "controller", "unsignedController"} {
		s := samples_[i]
		var r record
		for _, v := range f.Verifications {
			if v.ID == "0-"+profile+"-0-0" {
				r = v
				break
			}
		}
		if s.RecordID != r.ID || !s.Value {
			panic("sample identity changed")
		}
		tx, e := types.TransactionFromRawBytes(raw(s.Signed))
		check(e)
		r.Nonce = tx.Nonce
		prepare(sdk.NewOntologySdk(), &r, a)
		verifySigned(r, s.Signed, a)
	}
}
func main() {
	output := flag.String("output", "", "explicitly export and sample Go verification signatures")
	verify := flag.String("verify", "", "verify frozen data without Go signing")
	swift := flag.String("verify-swift", "", "verify fresh Swift results")
	flag.Parse()
	f := build()
	switch {
	case *output != "":
		f.Samples = samples(f)
		verifySamples(f, f.Samples)
		b, e := json.MarshalIndent(f, "", "  ")
		check(e)
		check(os.WriteFile(*output, append(b, '\n'), 0644))
	case *verify != "":
		var old fixture
		b, e := os.ReadFile(*verify)
		check(e)
		check(json.Unmarshal(b, &old))
		verifySamples(f, old.Samples)
		old.Samples = nil
		if !reflect.DeepEqual(old, f) {
			panic("auth/service fixture changed")
		}
	case *swift != "":
		type result struct {
			ID       string `json:"id"`
			Unsigned string `json:"unsignedHex"`
			Signed   string `json:"signedHex"`
			Hash     string `json:"hashHex"`
			Accepted bool   `json:"accepted"`
			Value    bool   `json:"value"`
		}
		var outputs struct {
			Transactions  []result `json:"transactions"`
			Verifications []result `json:"verifications"`
		}
		b, e := os.ReadFile(*swift)
		check(e)
		check(json.Unmarshal(b, &outputs))
		if len(outputs.Transactions) != len(f.Transactions) || len(outputs.Verifications) != len(f.Verifications) {
			panic("incomplete outputs")
		}
		a := accounts(f.Keys)
		for _, pair := range []struct {
			values   []result
			expected []record
		}{{outputs.Transactions, f.Transactions}, {outputs.Verifications, f.Verifications}} {
			for i, o := range pair.values {
				r := pair.expected[i]
				if o.ID != r.ID || o.Unsigned != r.Unsigned || o.Hash != r.Hash {
					panic("Swift preimage differs: " + r.ID)
				}
				verifySigned(r, o.Signed, a)
				if r.Response != "" && (o.Accepted != r.SwiftAccepted || (o.Accepted && o.Value != r.Value)) {
					panic("Swift verification result differs: " + r.ID)
				}
			}
		}
	default:
		panic("specify output/verify/verify-swift")
	}
	fmt.Printf("Go checked %d auth/service transactions and %d verification cases\n", len(f.Transactions), len(f.Verifications))
}
