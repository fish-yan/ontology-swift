// Actual lifecycle SDK calls only target an in-process HTTP peer. Random Go
// transaction signatures/nonces are discarded; only normalized unsigned bytes
// and outcomes are fixed. No real node, asset or wallet is accessed.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"math/big"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"
	"strings"

	"github.com/ontio/ontology-crypto/keypair"
	csig "github.com/ontio/ontology-crypto/signature"
	sdk "github.com/ontio/ontology-go-sdk"
	"github.com/ontio/ontology-go-sdk/common"
	corecommon "github.com/ontio/ontology/common"
	"github.com/ontio/ontology/core/payload"
	coresig "github.com/ontio/ontology/core/signature"
	"github.com/ontio/ontology/core/types"
	"github.com/ontio/ontology/core/validation"
)

type draft struct {
	ID           string `json:"id"`
	Operation    string `json:"operation"`
	CredentialID string `json:"credentialID"`
	Identity     string `json:"identity"`
	Holder       string `json:"holder"`
	Index        uint32 `json:"index"`
	GasPrice     uint64 `json:"gasPrice"`
	GasLimit     uint64 `json:"gasLimit"`
	Unsigned     string `json:"unsigned"`
}
type lifecycle struct {
	ID             string `json:"id"`
	Operation      string `json:"operation"`
	Identity       string `json:"identity"`
	Holder         string `json:"holder"`
	CredentialID   string `json:"credentialID"`
	Index          uint32 `json:"index"`
	Sponsored      bool   `json:"sponsored"`
	GoAccepted     bool   `json:"goAccepted"`
	GoUnsigned     string `json:"goUnsigned"`
	Unsigned       string `json:"unsigned"`
	SignedUnsigned string `json:"signedUnsigned"`
	Hash           string `json:"hash"`
}
type status struct {
	ID            string `json:"id"`
	Kind          string `json:"kind"`
	Input         string `json:"input"`
	Response      string `json:"response"`
	GoUnsigned    string `json:"goUnsigned"`
	GoAccepted    bool   `json:"goAccepted"`
	GoPanicked    bool   `json:"goPanicked"`
	SwiftAccepted bool   `json:"swiftAccepted"`
	SwiftQueries  bool   `json:"swiftQueries"`
	Value         string `json:"value"`
}
type fixture struct {
	Revision      string      `json:"goSDKRevision"`
	Source        string      `json:"source"`
	Contract      string      `json:"contract"`
	OtherContract string      `json:"otherContract"`
	Identity      string      `json:"identity"`
	Holder        string      `json:"holder"`
	Keys          []string    `json:"keys"`
	Drafts        []draft     `json:"drafts"`
	Lifecycle     []lifecycle `json:"lifecycle"`
	Statuses      []status    `json:"statuses"`
}

const contract = "11223344556677889900aabbccddeeff00112233"

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func js(v interface{}) string { b, e := json.Marshal(v); check(e); return string(b) }
func raw(s string) []byte     { b, e := hex.DecodeString(s); check(e); return b }
func accounts(keys []string) []*sdk.Account {
	out := []*sdk.Account{}
	for _, s := range keys {
		a, e := sdk.NewAccountFromPrivateKey(raw(s), csig.SHA256withECDSA)
		check(e)
		out = append(out, a)
	}
	return out
}
func unsigned(tx *types.MutableTransaction) string {
	copy := *tx
	copy.Sigs = nil
	v, e := copy.IntoImmutable()
	check(e)
	return hex.EncodeToString(v.Raw[:len(v.Raw)-1])
}
func params(op, id, identity, holder string, index uint32) []interface{} {
	switch op {
	case "Commit":
		return []interface{}{op, []interface{}{id, identity, index, holder}}
	case "GetStatus":
		return []interface{}{op, []interface{}{id}}
	default:
		return []interface{}{op, []interface{}{id, identity, index}}
	}
}
func construct(c *sdk.OntologySdk, op, id, identity, holder string, index uint32, gasPrice, gasLimit uint64) *types.MutableTransaction {
	a, e := corecommon.AddressFromHexString(contract)
	check(e)
	tx, e := c.NeoVM.NewNeoVMInvokeTransaction(gasPrice, gasLimit, a, params(op, id, identity, holder, index))
	check(e)
	tx.Nonce = 77
	return tx
}

type capture struct {
	broadcast, query    string
	hash                corecommon.Uint256
	broadcasts, queries int
}

func peer(f fixture, index uint32, response string, a []*sdk.Account, fn func(*sdk.OntologySdk)) capture {
	var captured capture
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var q struct {
			ID     string
			Method string
			Params []json.RawMessage
		}
		check(json.NewDecoder(r.Body).Decode(&q))
		if q.Method != "sendrawtransaction" {
			panic("unexpected method")
		}
		var h string
		check(json.Unmarshal(q.Params[0], &h))
		tx, e := types.TransactionFromRawBytes(raw(h))
		check(e)
		copy := tx.IntoMutable()
		copy.Nonce = 77
		if len(q.Params) == 2 && string(q.Params[1]) == "1" {
			invoke := tx.Payload.(*payload.InvokeCode)
			if bytes.Contains(invoke.Code, []byte("getPublicKeysJson")) {
				id := f.Identity
				if bytes.Contains(invoke.Code, []byte(f.Holder)) {
					id = f.Holder
				}
				v := sdk.PublicKeyList{&sdk.PublicKey{Id: fmt.Sprint(id, "#keys-", index), Type: "EcdsaSecp256r1VerificationKey2019", PublicKeyHex: hex.EncodeToString(keypair.SerializePublicKey(a[0].PublicKey))}}
				fmt.Fprintf(w, `{"id":%q,"error":0,"result":{"State":1,"Gas":0,"Result":%q}}`, q.ID, hex.EncodeToString([]byte(js(v))))
			} else {
				captured.query = unsigned(copy)
				captured.queries++
				fmt.Fprintf(w, `{"id":%q,"error":0,"result":%s}`, q.ID, response)
			}
			return
		}
		if len(q.Params) != 1 {
			panic("unexpected broadcast shape")
		}
		captured.broadcast = unsigned(copy)
		captured.broadcasts++
		captured.hash = tx.Hash()
		fmt.Fprintf(w, `{"id":%q,"error":0,"result":%q}`, q.ID, tx.Hash().ToHexString())
	}))
	c := sdk.NewOntologySdk()
	c.NewRpcClient().SetAddress(server.URL).SetHttpClient(server.Client())
	check(c.SetCredContractAddress(contract))
	fn(c)
	server.Close()
	return captured
}
func credential(f fixture, id string, status *sdk.CredentialStatus) *sdk.VerifiableCredential {
	return &sdk.VerifiableCredential{Id: id, CredentialStatus: status}
}
func token(id string, status *sdk.CredentialStatus) string {
	j := &sdk.JWTCredential{Header: &sdk.Header{}, Payload: &sdk.Payload{Jti: id, VC: &sdk.VC{CredentialStatus: status}}}
	s, e := j.ToString()
	check(e)
	return s
}
func runLifecycle(c *sdk.OntologySdk, f fixture, r lifecycle, a []*sdk.Account) (hash corecommon.Uint256, err error) {
	payer := a[0]
	if r.Sponsored {
		payer = a[1]
	}
	st := &sdk.CredentialStatus{Id: contract, Type: sdk.CREDENTIAL_STATUS_TYPE}
	cred := credential(f, r.CredentialID, st)
	j := token(r.CredentialID, st)
	switch r.Operation {
	case "commit":
		addr, e := corecommon.AddressFromHexString(contract)
		check(e)
		return c.Credential.CommitCredential(addr, 2500, 20000, r.CredentialID, r.Identity, r.Holder, a[0], payer)
	case "revokeIssuer":
		return c.Credential.RevokeCredentialByIssuer(2500, 20000, r.CredentialID, r.Identity, a[0], payer)
	case "revokeJSON":
		return c.Credential.RevokeCredentialByHolder(2500, 20000, cred, r.Identity, a[0], payer)
	case "revokeJWT":
		return c.Credential.RevokeJWTCredentialByHolder(2500, 20000, j, r.Identity, a[0], payer)
	case "removeJSON":
		return c.Credential.RemoveCredential(2500, 20000, cred, r.Identity, a[0], payer)
	case "removeJWT":
		return c.Credential.RemoveJWTCredential(2500, 20000, j, r.Identity, a[0], payer)
	}
	panic(r.Operation)
}
func verifyStatus(c *sdk.OntologySdk, r *status) {
	defer func() {
		if recover() != nil {
			r.GoPanicked = true
		}
	}()
	var e error
	if r.Kind == "json" {
		var v sdk.VerifiableCredential
		check(json.Unmarshal([]byte(r.Input), &v))
		e = c.Credential.VerifyStatus(&v)
	} else {
		e = c.Credential.VerifyJWTStatus(r.Input)
	}
	r.GoAccepted = e == nil
}
func build() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "Actual Go credential commit/revoke/remove and VerifyStatus/VerifyJWTStatus over local httptest; normalized nonce 77, signatures discarded (not frozen/regenerated as random signature vectors). Fixed published P256 test scalars 1/2. Separate corrected draft uses actual #keys-N instead of Go array position; exact BigInt/state/configured-contract checks fix Go truncation, nil/fault and embedded-contract trust. New protocol boundary data, no live chain, assets, wallet.dat or upstream test Init.", Contract: contract, OtherContract: strings.Repeat("aa", 20), Keys: []string{strings.Repeat("00", 31) + "01", strings.Repeat("00", 31) + "02"}}
	var e error
	f.Identity, e = sdk.CreateID([]byte("credential-record-issuer"))
	check(e)
	f.Holder, e = sdk.CreateID([]byte("credential-record-holder"))
	check(e)
	a := accounts(f.Keys)
	c := sdk.NewOntologySdk()
	for _, op := range []string{"Commit", "Revoke", "Remove", "GetStatus"} {
		for _, idx := range []uint32{0, 1, 5, 4294967295} {
			for _, id := range []string{"urn:uuid:fixed", "凭证<&>\x00", ""} {
				r := draft{ID: fmt.Sprint(len(f.Drafts)), Operation: op, CredentialID: id, Identity: f.Identity, Holder: f.Holder, Index: idx, GasPrice: 2500, GasLimit: 20000}
				if op == "GetStatus" {
					r.GasPrice = 0
					r.GasLimit = 0
				}
				r.Unsigned = unsigned(construct(c, op, id, r.Identity, r.Holder, idx, r.GasPrice, r.GasLimit))
				f.Drafts = append(f.Drafts, r)
			}
		}
	}
	for _, index := range []uint32{1, 5} {
		for _, sponsor := range []bool{false, true} {
			for _, op := range []string{"commit", "revokeIssuer", "revokeJSON", "revokeJWT", "removeJSON", "removeJWT"} {
				r := lifecycle{ID: fmt.Sprint(len(f.Lifecycle)), Operation: op, Identity: f.Identity, Holder: f.Holder, CredentialID: "urn:uuid:record-fixed", Index: index, Sponsored: sponsor}
				if op == "revokeJSON" || op == "revokeJWT" {
					r.Identity = f.Holder
				}
				captured := peer(f, index, "", a, func(c *sdk.OntologySdk) {
					h, e := runLifecycle(c, f, r, a)
					r.GoAccepted = e == nil
					if e == nil && h == corecommon.UINT256_EMPTY {
						panic("empty broadcast hash")
					}
				})
				if captured.broadcasts != 1 || !r.GoAccepted {
					panic("actual Go lifecycle failed")
				}
				r.GoUnsigned = captured.broadcast
				method := "Commit"
				if strings.HasPrefix(op, "revoke") {
					method = "Revoke"
				}
				if strings.HasPrefix(op, "remove") {
					method = "Remove"
				}
				tx := construct(c, method, r.CredentialID, r.Identity, r.Holder, index, 2500, 20000)
				r.Unsigned = unsigned(tx)
				addresses := []corecommon.Address{a[0].Address}
				if sponsor {
					addresses = []corecommon.Address{a[1].Address, a[0].Address}
				}
				check(c.SetSignerAddresses(tx, addresses...))
				r.SignedUnsigned = unsigned(tx)
				v, e := tx.IntoImmutable()
				check(e)
				r.Hash = v.Hash().ToHexString()
				f.Lifecycle = append(f.Lifecycle, r)
			}
		}
	}
	responses := []string{`{"State":1,"Gas":0,"Result":"01"}`, `{"State":1,"Gas":0,"Result":"00"}`, `{"State":1,"Gas":0,"Result":"02"}`, `{"State":1,"Gas":0,"Result":"81"}`, `{"State":1,"Gas":0,"Result":"ff"}`, `{"State":1,"Gas":0,"Result":"010000000000000001"}`, `{"State":0,"Gas":0,"Result":"01"}`, `{"State":1,"Gas":0}`, `{"State":1,"Gas":0,"Result":null}`, `{"State":1,"Gas":0,"Result":["01"]}`, `{"State":1,"Gas":0,"Result":"zz"}`, `{"State":1,"Gas":0,"Result":1}`}
	for _, kind := range []string{"json", "jwt"} {
		for _, response := range responses {
			st := &sdk.CredentialStatus{Id: contract, Type: sdk.CREDENTIAL_STATUS_TYPE}
			r := status{ID: fmt.Sprint(len(f.Statuses)), Kind: kind, Response: response, SwiftQueries: true}
			if kind == "json" {
				r.Input = js(credential(f, "id", st))
			} else {
				r.Input = token("id", st)
			}
			cap := peer(f, 1, response, a, func(c *sdk.OntologySdk) { verifyStatus(c, &r) })
			r.GoUnsigned = cap.query
			var p common.PreExecResult
			if json.Unmarshal([]byte(response), &p) == nil && p.State == 1 && p.Result != nil {
				n, e := p.Result.ToInteger()
				if e == nil {
					r.Value = n.String()
					r.SwiftAccepted = n.Cmp(big.NewInt(1)) == 0
				}
			}
			f.Statuses = append(f.Statuses, r)
		}
		for _, st := range []*sdk.CredentialStatus{nil, {Id: contract, Type: "other"}, {Id: "zz", Type: sdk.CREDENTIAL_STATUS_TYPE}, {Id: f.OtherContract, Type: sdk.CREDENTIAL_STATUS_TYPE}, {Id: strings.ToUpper(contract), Type: sdk.CREDENTIAL_STATUS_TYPE}} {
			r := status{ID: fmt.Sprint(len(f.Statuses)), Kind: kind, Response: responses[0]}
			if kind == "json" {
				r.Input = js(credential(f, "id", st))
			} else {
				r.Input = token("id", st)
			}
			cap := peer(f, 1, r.Response, a, func(c *sdk.OntologySdk) { verifyStatus(c, &r) })
			r.GoUnsigned = cap.query
			r.SwiftQueries = st != nil && st.Type == sdk.CREDENTIAL_STATUS_TYPE && strings.EqualFold(st.Id, contract)
			r.SwiftAccepted = r.SwiftQueries
			if r.SwiftQueries {
				r.Value = "1"
			}
			f.Statuses = append(f.Statuses, r)
		}
	}
	return f
}
func verifyExtra(f fixture, path string) {
	var source struct {
		Keys []struct{ ID, SerializedPublicHex string }
	}
	b, e := os.ReadFile("../../Tests/OntMigrationTests/Fixtures/cryptography.json")
	check(e)
	check(json.Unmarshal(b, &source))
	keys := map[string]string{}
	for _, k := range source.Keys {
		keys[k.ID] = k.SerializedPublicHex
	}
	var got []struct{ ID, Unsigned, Signed, Hash string }
	b, e = os.ReadFile(path)
	check(e)
	check(json.Unmarshal(b, &got))
	if len(got) != 2 {
		panic("missing extra credential transactions")
	}
	a := accounts(f.Keys)
	c := sdk.NewOntologySdk()
	for i, r := range got {
		name := []string{"P224", "SM2"}[i]
		if r.ID != name {
			panic("extra key order")
		}
		pk, e := keypair.DeserializePublicKey(raw(keys[name]))
		check(e)
		expected := construct(c, "Commit", "extra-record", f.Identity, f.Holder, 5, 2500, 20000)
		if unsigned(expected) != r.Unsigned {
			panic("extra draft mismatch")
		}
		check(c.SetSignerAddresses(expected, a[1].Address, types.AddressFromPubKey(pk)))
		prefix := unsigned(expected)
		v, e := expected.IntoImmutable()
		check(e)
		tx, e := types.TransactionFromRawBytes(raw(r.Signed))
		check(e)
		if r.Hash != v.Hash().ToHexString() || tx.Hash().ToHexString() != r.Hash || !bytes.HasPrefix(tx.Raw, raw(prefix)) || len(tx.Sigs) != 2 || validation.VerifyTransaction(tx, true) != 0 {
			panic("extra credential authorization mismatch")
		}
		h := tx.SigHashForChain(0)
		for j, s := range tx.Sigs {
			want := a[1].PublicKey
			if j == 1 {
				want = pk
			}
			if s.M != 1 || len(s.PubKeys) != 1 || len(s.SigData) != 1 || !bytes.Equal(keypair.SerializePublicKey(s.PubKeys[0]), keypair.SerializePublicKey(want)) || coresig.Verify(s.PubKeys[0], h[:], s.SigData[0]) != nil {
				panic("extra credential witness rejected")
			}
		}
	}
	fmt.Println("Go verified 2 fresh P224/SM2 credential transactions with separate fee payer")
}

func main() {
	out := flag.String("output", "", "export")
	verify := flag.String("verify", "", "frozen fixture")
	swift := flag.String("swift", "", "fresh Swift data")
	extra := flag.String("extra-swift", "", "fresh extra-provider transactions")
	flag.Parse()
	f := build()
	if *out != "" {
		b, e := json.MarshalIndent(f, "", "  ")
		check(e)
		check(os.WriteFile(*out, append(b, '\n'), 0644))
		fmt.Printf("Exported %d drafts, %d lifecycle calls, %d status cases\n", len(f.Drafts), len(f.Lifecycle), len(f.Statuses))
		return
	}
	var old fixture
	b, e := os.ReadFile(*verify)
	check(e)
	check(json.Unmarshal(b, &old))
	if !reflect.DeepEqual(f, old) {
		panic("credential record fixture changed")
	}
	if *swift != "" {
		var got struct {
			Drafts    []struct{ ID, Unsigned string }
			Lifecycle []struct{ ID, Unsigned, Signed, Hash string }
			Statuses  []struct {
				ID       string
				Accepted bool
				Unsigned []string
			}
		}
		b, e := os.ReadFile(*swift)
		check(e)
		check(json.Unmarshal(b, &got))
		if len(got.Drafts) != len(f.Drafts) || len(got.Lifecycle) != len(f.Lifecycle) || len(got.Statuses) != len(f.Statuses) {
			panic("missing Swift record data")
		}
		for i, r := range got.Drafts {
			w := f.Drafts[i]
			if r.ID != w.ID || r.Unsigned != w.Unsigned {
				panic("Swift draft mismatch: " + w.ID)
			}
		}
		a := accounts(f.Keys)
		for i, r := range got.Lifecycle {
			w := f.Lifecycle[i]
			data := raw(r.Signed)
			tx, e := types.TransactionFromRawBytes(data)
			check(e)
			if r.ID != w.ID || r.Unsigned != w.Unsigned || r.Hash != w.Hash || tx.Hash().ToHexString() != w.Hash || !bytes.HasPrefix(data, raw(w.SignedUnsigned)) {
				panic("Swift lifecycle fields/hash mismatch: " + w.ID)
			}
			if validation.VerifyTransaction(tx, true) != 0 {
				panic("Go transaction authorization rejected")
			}
			expected := []*sdk.Account{a[0]}
			if w.Sponsored {
				expected = []*sdk.Account{a[1], a[0]}
			}
			if len(tx.Sigs) != len(expected) {
				panic("wrong witness count")
			}
			h := tx.SigHashForChain(0)
			for j, s := range tx.Sigs {
				if s.M != 1 || len(s.PubKeys) != 1 || len(s.SigData) != 1 || !bytes.Equal(keypair.SerializePublicKey(s.PubKeys[0]), keypair.SerializePublicKey(expected[j].PublicKey)) || coresig.Verify(s.PubKeys[0], h[:], s.SigData[0]) != nil {
					panic("wrong transaction witness")
				}
			}
		}
		for i, r := range got.Statuses {
			w := f.Statuses[i]
			if r.ID != w.ID || r.Accepted != w.SwiftAccepted {
				panic("Swift status mismatch: " + w.ID)
			}
			want := []string{}
			if w.SwiftQueries {
				want = append(want, w.GoUnsigned)
			}
			if !reflect.DeepEqual(r.Unsigned, want) {
				panic("Swift status query mismatch: " + w.ID)
			}
		}
		fmt.Printf("Go verified %d Swift drafts, %d signed lifecycle transactions and %d status decisions\n", len(got.Drafts), len(got.Lifecycle), len(got.Statuses))
	}
	if *extra != "" {
		verifyExtra(f, *extra)
	}
	fmt.Println("Credential record fixtures verified; Go original random witness data was not frozen")
}
