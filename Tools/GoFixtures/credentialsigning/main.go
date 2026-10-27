// Explicit export alone creates randomized Go signatures. Verification never signs.
package main

import (
	"bytes"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"
	"strings"
	"time"

	"github.com/ontio/ontology-crypto/keypair"
	sig "github.com/ontio/ontology-crypto/signature"
	sdk "github.com/ontio/ontology-go-sdk"
	"github.com/ontio/ontology/core/payload"
	"github.com/ontio/ontology/core/types"
)

type key struct {
	ID                string `json:"id"`
	Private           string `json:"privateHex"`
	SerializedPrivate string `json:"serializedPrivateHex"`
	Public            string `json:"publicHex"`
	SerializedPublic  string `json:"serializedPublicHex"`
	Type              string `json:"type"`
}
type record struct {
	ID               string   `json:"id"`
	KeyID            string   `json:"keyID"`
	Scheme           byte     `json:"scheme"`
	Group            string   `json:"group"`
	Kind             string   `json:"kind"`
	Source           string   `json:"source"`
	Original         string   `json:"original"`
	Now              int64    `json:"now"`
	Identifier       string   `json:"identifier"`
	Replay           bool     `json:"replay"`
	CreationMessages []string `json:"creationMessages"`
	GoVerified       bool     `json:"goVerified"`
	SwiftVerified    bool     `json:"swiftVerified"`
}
type fixture struct {
	Revision string   `json:"goSDKRevision"`
	Source   string   `json:"source"`
	Identity string   `json:"identity"`
	Holder   string   `json:"holder"`
	Contract string   `json:"contract"`
	Subject  string   `json:"subjectJSON"`
	Keys     []key    `json:"keys"`
	Records  []record `json:"records"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func js(v interface{}) string { b, e := json.Marshal(v); check(e); return string(b) }
func raw(s string) []byte     { b, e := hex.DecodeString(s); check(e); return b }
func decode(s string, v interface{}) {
	d := json.NewDecoder(strings.NewReader(s))
	d.UseNumber()
	check(d.Decode(v))
}
func parseJWT(s string) *sdk.JWTCredential {
	p := strings.Split(s, ".")
	if len(p) != 3 {
		panic("JWT segments")
	}
	h, e := base64.StdEncoding.DecodeString(p[0])
	check(e)
	b, e := base64.StdEncoding.DecodeString(p[1])
	check(e)
	j := &sdk.JWTCredential{Header: &sdk.Header{}, Payload: &sdk.Payload{}, Jws: p[2]}
	decode(string(h), j.Header)
	decode(string(b), j.Payload)
	return j
}
func compact(j *sdk.JWTCredential) string { s, e := j.ToString(); check(e); return s }
func withSDK(f fixture, k key, fn func(*sdk.OntologySdk)) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var q struct {
			ID     string
			Method string
			Params []json.RawMessage
		}
		check(json.NewDecoder(r.Body).Decode(&q))
		if q.Method != "sendrawtransaction" || len(q.Params) != 2 || string(q.Params[1]) != "1" {
			panic("only native pre-execution allowed")
		}
		var h string
		check(json.Unmarshal(q.Params[0], &h))
		tx, e := types.TransactionFromRawBytes(raw(h))
		check(e)
		invoke, ok := tx.Payload.(*payload.InvokeCode)
		if !ok || !bytes.Contains(invoke.Code, []byte("getPublicKeysJson")) {
			panic("unexpected query")
		}
		identity := ""
		for _, id := range []string{f.Identity, f.Holder} {
			if bytes.Contains(invoke.Code, []byte(id)) {
				identity = id
			}
		}
		keys := sdk.PublicKeyList{}
		if identity != "" {
			keys = append(keys, &sdk.PublicKey{Id: identity + "#keys-5", Type: k.Type, PublicKeyHex: k.SerializedPublic})
		}
		fmt.Fprintf(w, `{"id":%q,"error":0,"result":{"State":1,"Gas":0,"Result":%q}}`, q.ID, hex.EncodeToString([]byte(js(keys))))
	}))
	defer server.Close()
	c := sdk.NewOntologySdk()
	c.NewRpcClient().SetAddress(server.URL).SetHttpClient(server.Client())
	check(c.SetCredContractAddress(f.Contract))
	fn(c)
}
func model(kind, input string) interface{} {
	switch kind {
	case "request":
		v := &sdk.Request{}
		decode(input, v)
		return v
	case "vc":
		v := &sdk.VerifiableCredential{}
		decode(input, v)
		return v
	case "vp":
		v := &sdk.VerifiablePresentation{}
		decode(input, v)
		return v
	case "jwtVC", "jwtVP":
		return parseJWT(input)
	}
	panic(kind)
}
func messages(kind, input string, creation bool) []string {
	v := model(kind, input)
	switch v := v.(type) {
	case *sdk.Request:
		b, e := sdk.GenRequestMsg(v)
		check(e)
		return []string{string(b)}
	case *sdk.VerifiableCredential:
		b, e := sdk.GenCredentialMsg(v)
		check(e)
		return []string{string(b)}
	case *sdk.VerifiablePresentation:
		out := []string{}
		for _, p := range v.Proof {
			copy := *v
			copy.Proof = []*sdk.Proof{p}
			b, e := sdk.GenPresentationMsg(&copy)
			check(e)
			out = append(out, string(b))
		}
		return out
	case *sdk.JWTCredential:
		if creation && kind == "jwtVC" {
			if m, ok := v.Payload.VC.CredentialSubject.(map[string]interface{}); ok {
				if id, ok := m["id"].(string); ok {
					delete(m, "id")
					v.Payload.Sub = id
					if len(m) == 0 {
						v.Payload.VC.CredentialSubject = nil
					}
				}
			}
		}
		if creation && kind == "jwtVP" {
			v.Payload.VP.Type[0] = "VerifiablePresentation"
		}
		b, e := v.SignData()
		check(e)
		return []string{string(b)}
	}
	panic(kind)
}
func signatures(kind, input string) [][]byte {
	switch v := model(kind, input).(type) {
	case *sdk.Request:
		return [][]byte{raw(v.Proof.Hex)}
	case *sdk.VerifiableCredential:
		return [][]byte{raw(v.Proof.Hex)}
	case *sdk.VerifiablePresentation:
		out := [][]byte{}
		for _, p := range v.Proof {
			out = append(out, raw(p.Hex))
		}
		return out
	case *sdk.JWTCredential:
		b, e := base64.StdEncoding.DecodeString(v.Jws)
		check(e)
		return [][]byte{b}
	}
	panic(kind)
}
func verifyDirect(kind, input string, k key) bool {
	pk, e := keypair.DeserializePublicKey(raw(k.SerializedPublic))
	check(e)
	msgs := messages(kind, input, false)
	signs := signatures(kind, input)
	if len(msgs) == 0 || len(msgs) != len(signs) {
		return false
	}
	for i, b := range signs {
		s, e := sig.Deserialize(b)
		if e != nil || !sig.Verify(pk, []byte(msgs[i]), s) {
			return false
		}
	}
	return true
}
func verifySDK(c *sdk.OntologySdk, kind, input string) (ok bool) {
	defer func() {
		if recover() != nil {
			ok = false
		}
	}()
	switch v := model(kind, input).(type) {
	case *sdk.Request:
		return c.Credential.VerifySignReq(v) == nil
	case *sdk.VerifiableCredential:
		return c.Credential.VerifyIssuerSignature(v) == nil
	case *sdk.VerifiablePresentation:
		if len(v.Proof) == 0 {
			return false
		}
		for i := range v.Proof {
			if _, e := c.Credential.VerifyPresentationProof(v, i); e != nil {
				return false
			}
		}
		return true
	case *sdk.JWTCredential:
		return c.Credential.VerifyJWTIssuerSignature(input) == nil
	}
	return false
}
func metadata(r *record) {
	switch v := model(r.Kind, r.Original).(type) {
	case *sdk.Request:
		t, e := time.Parse("2006-01-02T15:04:05Z", v.Proof.Created)
		check(e)
		r.Now = t.Unix()
	case *sdk.VerifiableCredential:
		t, e := time.Parse("2006-01-02T15:04:05Z", v.IssuanceDate)
		check(e)
		r.Now = t.Unix()
		r.Identifier = v.Id
	case *sdk.VerifiablePresentation:
		t, e := time.Parse("2006-01-02T15:04:05Z", v.Proof[0].Created)
		check(e)
		r.Now = t.Unix()
		r.Identifier = v.Id
	case *sdk.JWTCredential:
		r.Identifier = v.Payload.Jti
		p := v.Payload.VC
		if p != nil {
			r.Now = v.Payload.Iat
		} else {
			t, e := time.Parse("2006-01-02T15:04:05Z", v.Payload.VP.Proof.Created)
			check(e)
			r.Now = t.Unix()
		}
	}
}
func export() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "Explicit export calls all five pinned Go Credential creators and Account.Sign using frozen public test keys, actual key lookup over local httptest; no broadcasting. Subject reuses upstream RelationshipCredential data; metadata/time/UUID/signatures are original Go export data. Scheme combinations reuse cryptography.json. Original Go verifier outcomes kept; single-proof VP preimages and JWT subject/default-type corrections recorded separately. Verify mode NEVER regenerates signatures.", Contract: "11223344556677889900aabbccddeeff00112233", Subject: `{"id":"did:example:ebfeb1f712ebc6f1c276e12ec21","name":"Jayden Doe","spouse":"did:example:c276e12ec21ebfeb1f712ebc6f1"}`}
	var e error
	f.Identity, e = sdk.CreateID([]byte("credential-signing-issuer"))
	check(e)
	f.Holder, e = sdk.CreateID([]byte("credential-signing-holder"))
	check(e)
	var crypto struct {
		Keys       []key
		Signatures []struct {
			KeyID            string
			Scheme           byte
			Group, InputMode string
		}
	}
	b, e := os.ReadFile("../../Tests/OntMigrationTests/Fixtures/cryptography.json")
	check(e)
	check(json.Unmarshal(b, &crypto))
	names := map[string]string{"P224": "EcdsaSecp224r1VerificationKey2019", "P256": "EcdsaSecp256r1VerificationKey2019", "P384": "EcdsaSecp384r1VerificationKey2019", "P521": "EcdsaSecp521r1VerificationKey2019", "secp256k1": "EcdsaSecp256k1VerificationKey2019", "SM2": "SM2VerificationKey2019", "Ed25519": "Ed25519VerificationKey2018"}
	lookup := map[string]key{}
	for _, k := range crypto.Keys {
		if name, ok := names[k.ID]; ok {
			k.Type = name
			f.Keys = append(f.Keys, k)
			lookup[k.ID] = k
		}
	}
	add := func(c *sdk.OntologySdk, k key, scheme byte, group, kind, input, source string, replay, accepted bool) {
		r := record{ID: fmt.Sprint(len(f.Records)), KeyID: k.ID, Scheme: scheme, Group: group, Kind: kind, Original: input, Source: source, Replay: replay, SwiftVerified: accepted}
		metadata(&r)
		r.GoVerified = verifySDK(c, kind, input)
		if replay {
			r.CreationMessages = messages(kind, input, true)
		}
		if accepted && !verifyDirect(kind, input, k) {
			panic("Go signature failed direct reference")
		}
		f.Records = append(f.Records, r)
	}
	seen := map[string]bool{}
	for _, s := range crypto.Signatures {
		k, ok := lookup[s.KeyID]
		if !ok || s.InputMode != "message" {
			continue
		}
		tag := fmt.Sprint(s.KeyID, "/", s.Scheme)
		if seen[tag] {
			continue
		}
		seen[tag] = true
		private, e := keypair.DeserializePrivateKey(raw(k.SerializedPrivate))
		check(e)
		account := &sdk.Account{PrivateKey: private, PublicKey: private.Public(), SigScheme: sig.SignatureScheme(s.Scheme)}
		withSDK(f, k, func(c *sdk.OntologySdk) {
			var subject interface{}
			decode(f.Subject, &subject)
			r, e := c.Credential.GenSignReq(subject, f.Identity, account)
			check(e)
			add(c, k, s.Scheme, s.Group, "request", js(r), "actual GenSignReq / frozen scheme matrix", true, true)
			vc, e := c.Credential.CreateCredential([]string{"context1", "context2"}, []string{"RelationshipCredential"}, subject, f.Identity, 253402300799, "challenge", "ontology.example", account)
			check(e)
			add(c, k, s.Scheme, s.Group, "vc", js(vc), "actual CreateCredential / frozen scheme matrix", true, true)
			vp, e := c.Credential.CreatePresentation(nil, []string{"context1", "context2"}, []string{"RelationshipPresentation"}, f.Holder, []string{f.Identity, f.Holder}, []string{"first", "second"}, []interface{}{"domain-1", false}, []*sdk.Account{account, account})
			check(e)
			add(c, k, s.Scheme, s.Group, "vp", js(vp), "actual CreatePresentation two-proof creator; Go all-proof verifier bug retained", true, true)
			jvc, e := c.Credential.CreateJWTCredential([]string{"context1", "context2"}, []string{"RelationshipCredential"}, subject, f.Identity, 253402300799, "challenge", "ontology.example", account)
			check(e)
			add(c, k, s.Scheme, s.Group, "jwtVC", jvc, "actual CreateJWTCredential; Swift extracts subject id", true, true)
			jvp, e := c.Credential.CreateJWTPresentation(nil, []string{"context1", "context2"}, []string{"RelationshipPresentation"}, f.Holder, "nonce", []interface{}{"aud-1", false}, account)
			check(e)
			add(c, k, s.Scheme, s.Group, "jwtVP", jvp, "actual CreateJWTPresentation; Swift corrects default presentation type", true, true)
			if s.KeyID == "P256" && s.Scheme == 1 {
				r.Proof.VerificationMethod = f.Identity + "#keys-9"
				data, e := sdk.GenRequestMsg(r)
				check(e)
				signed, e := account.Sign(data)
				check(e)
				r.Proof.Hex = hex.EncodeToString(signed)
				add(c, k, s.Scheme, s.Group, "request", js(r), "new valid Go signature but request verification method not bound by original verifier", false, false)
				vc.Proof.Type = "Ed25519VerificationKey2018"
				data, e = sdk.GenCredentialMsg(vc)
				check(e)
				signed, e = account.Sign(data)
				check(e)
				vc.Proof.Hex = hex.EncodeToString(signed)
				add(c, k, s.Scheme, s.Group, "vc", js(vc), "new valid signature but proof type mismatches node key", false, false)
				for _, mode := range []string{"alg", "typ"} {
					j := parseJWT(jvc)
					if mode == "alg" {
						j.Header.Alg = "EdDSA"
					} else {
						j.Header.Typ = ""
					}
					data, e := j.SignData()
					check(e)
					signed, e := account.Sign(data)
					check(e)
					j.Jws = base64.StdEncoding.EncodeToString(signed)
					add(c, k, s.Scheme, s.Group, "jwtVC", compact(j), "new valid signature but JWT "+mode+" not bound by Go verifier", false, false)
				}
				one, e := c.Credential.CreatePresentation(nil, nil, nil, f.Holder, []string{f.Identity}, []string{""}, []interface{}{nil}, []*sdk.Account{account})
				check(e)
				add(c, k, s.Scheme, s.Group, "vp", js(one), "actual single-proof presentation verifier", false, true)
				expired, e := c.Credential.CreateJWTCredential(nil, nil, subject, f.Identity, 1, "", nil, account)
				check(e)
				add(c, k, s.Scheme, s.Group, "jwtVC", expired, "actual expired JWT creator accepted; signature verification separate from dates", false, true)
			}
		})
	}
	if len(seen) != 56 {
		panic(fmt.Sprint("unexpected standard-key scheme combinations ", len(seen)))
	}
	return f
}
func verify(f fixture) {
	if f.Revision != "7be3a87f67896f1f18a0c404107896d244d00f4a" || len(f.Keys) != 7 || len(f.Records) != 286 {
		panic("incomplete signing fixture")
	}
	keys := map[string]key{}
	for _, k := range f.Keys {
		if _, exists := keys[k.ID]; exists {
			panic("duplicate signing key")
		}
		keys[k.ID] = k
	}
	var source struct {
		Keys       []key
		Signatures []struct {
			KeyID            string
			Scheme           byte
			Group, InputMode string
		}
	}
	b, e := os.ReadFile("../../Tests/OntMigrationTests/Fixtures/cryptography.json")
	check(e)
	check(json.Unmarshal(b, &source))
	for _, k := range source.Keys {
		if stored, ok := keys[k.ID]; ok {
			k.Type = stored.Type
			if !reflect.DeepEqual(k, stored) {
				panic("changed frozen signing key input")
			}
		}
	}
	expected := map[string]string{}
	for _, s := range source.Signatures {
		if _, ok := keys[s.KeyID]; ok && s.InputMode == "message" {
			expected[fmt.Sprint(s.KeyID, "/", s.Scheme)] = s.Group
		}
	}
	if len(expected) != 56 {
		panic("changed standard credential scheme matrix")
	}
	replayed := map[string]bool{}
	for i, r := range f.Records {
		if r.ID != fmt.Sprint(i) {
			panic("noncanonical signing record ID")
		}
		if r.Replay {
			tag := fmt.Sprint(r.KeyID, "/", r.Scheme)
			group, ok := expected[tag]
			if !ok || group != r.Group {
				panic("unmapped signing scheme")
			}
			name := tag + "/" + r.Kind
			if replayed[name] {
				panic("duplicate creator replay")
			}
			replayed[name] = true
		}
		if r.Replay && !reflect.DeepEqual(messages(r.Kind, r.Original, true), r.CreationMessages) {
			panic("creation preimage changed")
		}
		withSDK(f, keys[r.KeyID], func(c *sdk.OntologySdk) {
			if verifySDK(c, r.Kind, r.Original) != r.GoVerified {
				panic("original Go verification changed: " + r.ID)
			}
		})
		if r.SwiftVerified && !verifyDirect(r.Kind, r.Original, keys[r.KeyID]) {
			panic("original direct Go signature rejected")
		}
	}
	if len(replayed) != 280 {
		panic("missing creator/scheme replays")
	}
	for tag := range expected {
		for _, kind := range []string{"request", "vc", "vp", "jwtVC", "jwtVP"} {
			if !replayed[tag+"/"+kind] {
				panic("missing creator coverage")
			}
		}
	}
}
func main() {
	out := flag.String("output", "", "explicit random-signature export only")
	path := flag.String("verify", "", "frozen fixture")
	swift := flag.String("swift", "", "fresh Swift creations")
	group := flag.String("group", "native", "native or extra")
	flag.Parse()
	if *out != "" {
		f := export()
		b, e := json.MarshalIndent(f, "", "  ")
		check(e)
		check(os.WriteFile(*out, append(b, '\n'), 0644))
		fmt.Printf("Exported %d actual Go signed credentials/presentations, 56 scheme combinations\n", len(f.Records))
		return
	}
	var f fixture
	b, e := os.ReadFile(*path)
	check(e)
	check(json.Unmarshal(b, &f))
	verify(f)
	if *swift != "" {
		var got []struct {
			ID       string `json:"id"`
			Verified bool   `json:"verified"`
			Output   string `json:"output"`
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
			panic("missing Swift signing records")
		}
		keys := map[string]key{}
		for _, k := range f.Keys {
			keys[k.ID] = k
		}
		creations := 0
		for i, r := range got {
			w := selected[i]
			if r.ID != w.ID || r.Verified != w.SwiftVerified {
				panic("Swift verification policy mismatch: " + w.ID)
			}
			if !w.Replay {
				continue
			}
			if !reflect.DeepEqual(messages(w.Kind, r.Output, false), w.CreationMessages) || !verifyDirect(w.Kind, r.Output, keys[w.KeyID]) {
				panic("Swift preimage/signature mismatch: " + w.ID)
			}
			for _, b := range signatures(w.Kind, r.Output) {
				s, e := sig.Deserialize(b)
				check(e)
				if byte(s.Scheme) != w.Scheme {
					panic("Swift signature scheme mismatch")
				}
			}
			withSDK(f, keys[w.KeyID], func(c *sdk.OntologySdk) {
				if w.Kind != "vp" && !verifySDK(c, w.Kind, r.Output) {
					panic("actual SDK rejected Swift signature: " + w.ID)
				}
			})
			creations++
		}
		fmt.Printf("Go verified %d fresh Swift %s creations and %d frozen-signature decisions\n", creations, *group, len(got))
	}
	fmt.Printf("Frozen Go credential signatures verified without regeneration: %d records\n", len(f.Records))
}
