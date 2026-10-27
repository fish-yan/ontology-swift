// Actual SDK credential lookups over local HTTP, with raw-node key adaptation.
package main

import (
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"
	"strconv"
	"strings"

	"github.com/ontio/ontology-crypto/keypair"
	sdk "github.com/ontio/ontology-go-sdk"
	"github.com/ontio/ontology/core/types"
)

type record struct {
	ID                string `json:"id"`
	Source            string `json:"source"`
	Group             string `json:"group"`
	Identity          string `json:"identity"`
	List              string `json:"listJSON"`
	Response          string `json:"responseJSON"`
	Method            string `json:"verificationMethod"`
	Target            string `json:"targetPublicHex"`
	Unsigned          string `json:"unsignedHex"`
	GoList            bool   `json:"goListAccepted"`
	GoByID            bool   `json:"goByIDAccepted"`
	GoByPublic        bool   `json:"goByPublicAccepted"`
	GoIndex           uint32 `json:"goIndex"`
	GoPanicked        bool   `json:"goPanicked"`
	GoMaterial        bool   `json:"goMaterialAccepted"`
	GoMaterialMatches bool   `json:"goMaterialMatchesTarget"`
	SwiftList         bool   `json:"swiftListAccepted"`
	SwiftByID         bool   `json:"swiftByIDAccepted"`
	SwiftByPublic     bool   `json:"swiftByPublicAccepted"`
	Index             uint32 `json:"expectedIndex"`
	PublicIndex       uint32 `json:"expectedPublicIndex"`
	Public            string `json:"expectedPublicHex,omitempty"`
	ListProtocol      string `json:"listProtocolJSON,omitempty"`
}
type trust struct {
	ID      string   `json:"id"`
	Issuer  string   `json:"issuerJSON"`
	Allowed []string `json:"allowed"`
	GoJSON  bool     `json:"goJSONAccepted"`
	GoJWT   bool     `json:"goJWTAccepted"`
	Swift   bool     `json:"swiftAccepted"`
}
type fixture struct {
	Revision string   `json:"goSDKRevision"`
	Source   string   `json:"source"`
	Records  []record `json:"records"`
	Trust    []trust  `json:"trust"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func js(v interface{}) string { b, e := json.Marshal(v); check(e); return string(b) }
func raw(s string) []byte     { b, e := hex.DecodeString(s); check(e); return b }
func protect(fn func()) (panicked bool) {
	defer func() {
		if recover() != nil {
			panicked = true
		}
	}()
	fn()
	return
}

var headers = map[string][]byte{"EcdsaSecp224r1VerificationKey2019": {0x12, 1}, "EcdsaSecp256r1VerificationKey2019": {0x12, 2}, "EcdsaSecp384r1VerificationKey2019": {0x12, 3}, "EcdsaSecp521r1VerificationKey2019": {0x12, 4}, "EcdsaSecp256k1VerificationKey2019": {0x12, 5}, "Ed25519VerificationKey2018": {0x14, 25}, "SM2VerificationKey2019": {0x13, 20}}

func keyType(b []byte) string {
	if len(b) < 2 {
		return ""
	}
	if b[0] == 2 || b[0] == 3 || b[0] == 4 {
		return "EcdsaSecp256r1VerificationKey2019"
	}
	if b[0] == 0x13 {
		return "SM2VerificationKey2019"
	}
	for name, h := range headers {
		if b[0] == h[0] && b[1] == h[1] {
			return name
		}
	}
	return ""
}
func material(p *sdk.PublicKey) (result string, ok bool) {
	defer func() {
		if recover() != nil {
			result = ""
			ok = false
		}
	}()
	h, exists := headers[p.Type]
	if !exists {
		return "", false
	}
	b, e := hex.DecodeString(p.PublicKeyHex)
	if e != nil {
		return "", false
	}
	size := 32
	switch h[1] {
	case 1:
		size = 28
	case 3:
		size = 48
	case 4:
		size = 66
	}
	if (h[0] == 0x14 && len(b) == 32) || (h[0] != 0x14 && (len(b) == size+1 || len(b) == 2*size+1)) {
		b = append(append([]byte{}, h...), b...)
	}
	k, e := keypair.DeserializePublicKey(b)
	if e != nil {
		return "", false
	}
	b = keypair.SerializePublicKey(k)
	if keyType(b) != p.Type {
		return "", false
	}
	return hex.EncodeToString(b), true
}
func index(identity, id string) (uint32, bool) {
	p := identity + "#keys-"
	if !strings.HasPrefix(id, p) {
		return 0, false
	}
	s := strings.TrimPrefix(id, p)
	if s == "" || s[0] < '1' || s[0] > '9' {
		return 0, false
	}
	for _, b := range []byte(s) {
		if b < '0' || b > '9' {
			return 0, false
		}
	}
	n, e := strconv.ParseUint(s, 10, 32)
	return uint32(n), e == nil
}
func reference(r *record) {
	var response struct{ State byte }
	check(json.Unmarshal([]byte(r.Response), &response))
	if response.State != 1 {
		return
	}
	var list sdk.PublicKeyList
	if json.Unmarshal([]byte(r.List), &list) != nil {
		return
	}
	seen := map[string]bool{}
	for _, p := range list {
		if p == nil {
			return
		}
		if _, ok := index(r.Identity, p.Id); !ok || seen[p.Id] {
			return
		}
		seen[p.Id] = true
	}
	r.SwiftList = true
	if list == nil {
		r.ListProtocol = "[]"
	} else {
		r.ListProtocol = js(list)
	}
	matches := 0
	for _, p := range list {
		pub, ok := material(p)
		if p.Id == r.Method && ok {
			r.SwiftByID = true
			r.Public = pub
			r.Index, _ = index(r.Identity, p.Id)
		}
		if ok && pub == r.Target {
			matches++
			r.PublicIndex, _ = index(r.Identity, p.Id)
		}
	}
	r.SwiftByPublic = matches == 1
	if !r.SwiftByPublic {
		r.PublicIndex = 0
	}
}
func build() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "Actual pinned GetPublicKeyList/GetPublicKey/GetPublicKeyId via local httptest and captured native pre-execution normalized nonce 77. Reuses frozen cryptography.json public vectors, not new keys/signatures. Raw-node encoding follows pinned ontology owner.go keyType (algorithm/curve headers removed); separate type-aware Go keypair adapter and literal #keys-N parser freeze corrected behavior. Go original outcomes/material mismatches retained. Trust calls actual SDK; object-id and empty-id fixes labelled."}
	var crypto struct {
		Keys []struct{ ID, PublicHex, SerializedPublicHex, UncompressedHex string }
	}
	b, e := os.ReadFile("../../Tests/OntMigrationTests/Fixtures/cryptography.json")
	check(e)
	check(json.Unmarshal(b, &crypto))
	keys := map[string]struct{ raw, serialized, uncompressed, typ, group string }{}
	names := map[string]string{"P224": "EcdsaSecp224r1VerificationKey2019", "P256": "EcdsaSecp256r1VerificationKey2019", "P384": "EcdsaSecp384r1VerificationKey2019", "P521": "EcdsaSecp521r1VerificationKey2019", "secp256k1": "EcdsaSecp256k1VerificationKey2019", "SM2": "SM2VerificationKey2019", "Ed25519": "Ed25519VerificationKey2018", "SM2-P256": "SM2VerificationKey2019"}
	for _, k := range crypto.Keys {
		if t, ok := names[k.ID]; ok {
			g := "native"
			if k.ID == "P224" || k.ID == "SM2" || k.ID == "SM2-P256" {
				g = "extra"
			}
			keys[k.ID] = struct{ raw, serialized, uncompressed, typ, group string }{k.PublicHex, k.SerializedPublicHex, k.UncompressedHex, t, g}
		}
	}
	identity, e := sdk.CreateID([]byte("ont-sdk-credential-keys"))
	check(e)
	makeKey := func(name, encoding, id string) *sdk.PublicKey {
		k := keys[name]
		h := k.raw
		if encoding == "serialized" {
			h = k.serialized
		}
		if encoding == "uncompressed" {
			h = k.uncompressed
		}
		return &sdk.PublicKey{Id: identity + "#keys-" + id, Type: k.typ, PublicKeyHex: h}
	}
	add := func(list, method, target, group, source string, state byte) {
		r := record{ID: fmt.Sprint(len(f.Records)), Source: source, Group: group, Identity: identity, List: list, Method: method, Target: target}
		r.Response = fmt.Sprintf(`{"State":%d,"Gas":0,"Result":%q}`, state, hex.EncodeToString([]byte(list)))
		var unsigned string
		server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
			var q struct {
				ID     string
				Method string
				Params []json.RawMessage
			}
			check(json.NewDecoder(req.Body).Decode(&q))
			if q.Method != "sendrawtransaction" || len(q.Params) != 2 || string(q.Params[1]) != "1" {
				panic("expected read-only native pre-execution")
			}
			var h string
			check(json.Unmarshal(q.Params[0], &h))
			tx, e := types.TransactionFromRawBytes(raw(h))
			check(e)
			m := tx.IntoMutable()
			m.Nonce = 77
			v, e := m.IntoImmutable()
			check(e)
			got := hex.EncodeToString(v.Raw[:len(v.Raw)-1])
			if unsigned != "" && unsigned != got {
				panic("different lookup scripts")
			}
			unsigned = got
			fmt.Fprintf(w, `{"id":%q,"error":0,"result":%s}`, q.ID, r.Response)
		}))
		c := sdk.NewOntologySdk()
		c.NewRpcClient().SetAddress(server.URL).SetHttpClient(server.Client())
		r.GoPanicked = protect(func() { _, e := c.Credential.GetPublicKeyList(identity); r.GoList = e == nil }) || r.GoPanicked
		var byID string
		r.GoPanicked = protect(func() { var e error; byID, e = c.Credential.GetPublicKey(identity, method); r.GoByID = e == nil }) || r.GoPanicked
		r.GoPanicked = protect(func() {
			var e error
			r.GoIndex, _, e = c.Credential.GetPublicKeyId(identity, target)
			r.GoByPublic = e == nil
		}) || r.GoPanicked
		if r.GoByID {
			protect(func() {
				k, e := keypair.DeserializePublicKey(raw(byID))
				r.GoMaterial = e == nil
				if e == nil {
					r.GoMaterialMatches = hex.EncodeToString(keypair.SerializePublicKey(k)) == target
				}
			})
		}
		server.Close()
		if unsigned == "" {
			panic("no lookup request")
		}
		r.Unsigned = unsigned
		reference(&r)
		f.Records = append(f.Records, r)
	}
	for _, name := range []string{"P224", "P256", "P384", "P521", "secp256k1", "SM2", "Ed25519"} {
		for _, encoding := range []string{"raw", "serialized", "uncompressed"} {
			p := makeKey(name, encoding, "5")
			add(js([]*sdk.PublicKey{p}), p.Id, keys[name].serialized, keys[name].group, "new "+name+" "+encoding+" with revoked-key gap index 5", 1)
		}
	}
	p := makeKey("SM2-P256", "serialized", "9")
	add(js([]*sdk.PublicKey{p}), p.Id, keys["SM2-P256"].serialized, "extra", "legacy explicit SM2 non-default curve retained only by full header", 1)
	p = makeKey("P256", "raw", "5")
	p.PublicKeyHex = "1202" + p.PublicKeyHex
	add(js([]*sdk.PublicKey{p}), p.Id, keys["P256"].serialized, "native", "legacy noncanonical P256 algorithm header", 1)
	p = makeKey("P256", "raw", "5")
	p.PublicKeyHex = strings.ToUpper(p.PublicKeyHex)
	add(js([]*sdk.PublicKey{p}), p.Id, keys["P256"].serialized, "native", "new uppercase hex, byte-wise key matching", 1)
	for _, suffix := range []string{"0", "01", "+1", "4294967295", "4294967296", "x", ""} {
		p := makeKey("P256", "raw", suffix)
		add(js([]*sdk.PublicKey{p}), p.Id, keys["P256"].serialized, "native", "new canonical uint32 index boundary "+suffix, 1)
	}
	p = makeKey("P256", "raw", "2")
	method := p.Id
	target := keys["P256"].serialized
	for _, list := range []string{"null", "[]", "[null]", "{}", "[1]", "not json", `[{"id":null,"type":null,"publicKeyHex":null}]`, js([]*sdk.PublicKey{p, p}), js([]*sdk.PublicKey{p, makeKey("P256", "raw", "5")})} {
		add(list, method, target, "native", "new nullable/malformed/duplicate key list", 1)
	}
	for _, mode := range []string{"foreign-id", "unknown-type", "mismatched-header", "invalid-hex", "invalid-point", "empty-hex", "missing-id", "missing-type", "extensions"} {
		p := makeKey("P256", "raw", "2")
		var v interface{} = p
		switch mode {
		case "foreign-id":
			p.Id = "did:ont:other#keys-2"
		case "unknown-type":
			p.Type = "future"
		case "mismatched-header":
			p.PublicKeyHex = keys["Ed25519"].serialized
		case "invalid-hex":
			p.PublicKeyHex = "zz"
		case "invalid-point":
			p.PublicKeyHex = "02" + strings.Repeat("ff", 32)
		case "empty-hex":
			p.PublicKeyHex = ""
		case "missing-id":
			p.Id = ""
		case "missing-type":
			p.Type = ""
		case "extensions":
			v = map[string]interface{}{"id": p.Id, "type": p.Type, "publicKeyHex": p.PublicKeyHex, "controller": identity, "future": map[string]interface{}{"n": json.Number("9007199254740993")}}
		}
		add(js([]interface{}{v}), p.Id, target, "native", "new "+mode, 1)
	}
	p = makeKey("P256", "raw", "2")
	add(js([]*sdk.PublicKey{makeKey("P224", "raw", "1"), p}), p.Id, target, "native", "unrelated optional curve does not require an extra provider", 1)
	bad := makeKey("P256", "raw", "1")
	bad.PublicKeyHex = "02" + strings.Repeat("ff", 32)
	add(js([]*sdk.PublicKey{bad, p}), p.Id, target, "native", "unrelated malformed point does not hide valid public key binding", 1)
	add(js([]*sdk.PublicKey{p}), p.Id, target, "native", "VM fault with otherwise valid keys", 0)
	add(js([]*sdk.PublicKey{p}), identity+"#keys-3", target, "native", "missing exact verification method", 1)
	for _, input := range []struct {
		i interface{}
		a []string
	}{{identity, []string{identity}}, {identity, []string{"other"}}, {identity, nil}, {map[string]interface{}{"id": identity, "name": "Issuer"}, []string{identity}}, {nil, []string{""}}, {"", []string{""}}, {"did:ont:é", []string{"did:ont:e\u0301"}}, {"did:ont:e\u0301", []string{"did:ont:e\u0301"}}, {identity + "#keys-2", []string{identity}}} {
		r := trust{ID: fmt.Sprint(len(f.Trust)), Issuer: js(input.i), Allowed: input.a}
		c := new(sdk.Credential)
		r.GoJSON = c.VerifyCredibleOntId(input.a, &sdk.VerifiableCredential{Issuer: input.i}) == nil
		id := ""
		switch v := input.i.(type) {
		case string:
			id = v
		case map[string]interface{}:
			id, _ = v["id"].(string)
		}
		j := &sdk.JWTCredential{Header: &sdk.Header{}, Payload: &sdk.Payload{Iss: id}}
		s, e := j.ToString()
		check(e)
		r.GoJWT = c.VerifyJWTCredibleOntId(input.a, s) == nil
		if id != "" {
			for _, a := range input.a {
				if id == a {
					r.Swift = true
				}
			}
		}
		f.Trust = append(f.Trust, r)
	}
	return f
}
func main() {
	out := flag.String("output", "", "explicit fixture export")
	verify := flag.String("verify", "", "frozen fixture")
	swift := flag.String("swift", "", "fresh Swift results")
	group := flag.String("group", "native", "native or extra")
	flag.Parse()
	f := build()
	if *out != "" {
		b, e := json.MarshalIndent(f, "", "  ")
		check(e)
		check(os.WriteFile(*out, append(b, '\n'), 0644))
		fmt.Printf("Exported %d key lookup cases and %d trust cases\n", len(f.Records), len(f.Trust))
		return
	}
	var old fixture
	b, e := os.ReadFile(*verify)
	check(e)
	check(json.Unmarshal(b, &old))
	if !reflect.DeepEqual(old, f) {
		panic("credential key fixture changed")
	}
	if *swift != "" {
		var got []struct {
			ID               string   `json:"id"`
			ListAccepted     bool     `json:"listAccepted"`
			ByIDAccepted     bool     `json:"byIDAccepted"`
			ByPublicAccepted bool     `json:"byPublicAccepted"`
			Index            uint32   `json:"index"`
			PublicIndex      uint32   `json:"publicIndex"`
			Public           string   `json:"publicHex"`
			ListProtocol     string   `json:"listProtocolJSON"`
			Unsigned         []string `json:"unsignedHex"`
		}
		b, e := os.ReadFile(*swift)
		check(e)
		check(json.Unmarshal(b, &got))
		var selected []record
		for _, r := range f.Records {
			if r.Group == *group {
				selected = append(selected, r)
			}
		}
		if len(got) != len(selected) {
			panic("missing Swift key results")
		}
		for i, r := range got {
			w := selected[i]
			if r.ID != w.ID || r.ListAccepted != w.SwiftList || r.ByIDAccepted != w.SwiftByID || r.ByPublicAccepted != w.SwiftByPublic || r.Index != w.Index || r.PublicIndex != w.PublicIndex || r.Public != w.Public || r.ListProtocol != w.ListProtocol {
				panic("Swift key mismatch: " + w.ID)
			}
			if len(r.Unsigned) != 3 {
				panic("missing Swift lookups")
			}
			for _, h := range r.Unsigned {
				if h != w.Unsigned {
					panic("Swift ONT ID query script mismatch")
				}
			}
		}
		fmt.Printf("Go checked %d fresh Swift %s key lookups and their native query bytes\n", len(got), *group)
	}
	fmt.Println("Credential key fixtures and original SDK differences verified")
}
