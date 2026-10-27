// Actual pinned conversion outputs and separately labelled, minimal corrections.
// No account, node, new signature or upstream live test is used.
package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"reflect"
	"strings"
	"time"

	sdk "github.com/ontio/ontology-go-sdk"
)

type record struct {
	ID            string `json:"id"`
	Kind          string `json:"kind"`
	Input         string `json:"input"`
	Proof         string `json:"proof,omitempty"`
	Source        string `json:"source"`
	GoAccepted    bool   `json:"goAccepted"`
	GoPanicked    bool   `json:"goPanicked"`
	GoMutated     bool   `json:"goMutatedInput"`
	GoOutput      string `json:"goOutput,omitempty"`
	SwiftAccepted bool   `json:"swiftAccepted"`
	Expected      string `json:"expected,omitempty"`
	Difference    bool   `json:"correctedDifference"`
}
type date struct {
	Seconds       int64  `json:"seconds"`
	Go            string `json:"go"`
	SwiftAccepted bool   `json:"swiftAccepted"`
}
type fixture struct {
	Revision string   `json:"goSDKRevision"`
	Source   string   `json:"source"`
	Records  []record `json:"records"`
	Dates    []date   `json:"dates"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func js(v interface{}) string { b, e := json.Marshal(v); check(e); return string(b) }
func decode(s string, v interface{}) {
	d := json.NewDecoder(strings.NewReader(s))
	d.UseNumber()
	check(d.Decode(v))
}
func jwt(s string) *sdk.JWTCredential {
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
func original(kind, input, proof string) (output string, accepted, panicked, mutated bool) {
	defer func() {
		if recover() != nil {
			output = ""
			accepted = false
			panicked = true
		}
	}()
	c := new(sdk.Credential)
	switch kind {
	case "jsonVC":
		var v sdk.VerifiableCredential
		decode(input, &v)
		before := js(v)
		defer func() { mutated = before != js(v) }()
		s, e := c.JsonCred2JWT(&v)
		mutated = before != js(v)
		if e == nil {
			return s, true, false, mutated
		}
	case "jsonVP":
		var v sdk.VerifiablePresentation
		decode(input, &v)
		var p *sdk.Proof
		decode(proof, &p)
		before := js([]interface{}{v, p})
		defer func() { mutated = before != js([]interface{}{v, p}) }()
		s, e := c.JsonPresentation2JWT(&v, p)
		mutated = before != js([]interface{}{v, p})
		if e == nil {
			return s, true, false, mutated
		}
	case "jwtVC":
		v, e := c.JWTCred2Json(input)
		if e == nil {
			return js(v), true, false, false
		}
	case "jwtVP":
		v, e := c.JWTPresentation2Json(input)
		if e == nil {
			return js(v), true, false, false
		}
	}
	return "", false, false, mutated
}
func split(v interface{}) (interface{}, string) {
	if v == nil {
		return nil, ""
	}
	if s, ok := v.(string); ok {
		return nil, s
	}
	m, ok := v.(map[string]interface{})
	if !ok {
		return v, ""
	}
	id, has := m["id"]
	if !has {
		return m, ""
	}
	s := ""
	if id != nil {
		var ok bool
		s, ok = id.(string)
		if !ok {
			panic("invalid id")
		}
	}
	n := map[string]interface{}{}
	for k, v := range m {
		if k != "id" {
			n[k] = v
		}
	}
	if len(n) == 0 {
		return nil, s
	}
	return n, s
}
func merge(id string, raw interface{}) interface{} {
	m := map[string]interface{}{}
	if raw != nil {
		v, ok := raw.(map[string]interface{})
		if !ok {
			panic("invalid identity object")
		}
		for k, v := range v {
			m[k] = v
		}
	}
	m["id"] = id
	if len(m) == 1 {
		return id
	}
	return m
}
func proofForJSON(p *sdk.Proof, j *sdk.JWTCredential) *sdk.Proof {
	if p == nil {
		panic("missing proof")
	}
	t, ok := sdk.JsonSignType[j.Header.Alg]
	if !ok {
		panic("unknown algorithm")
	}
	n := *p
	n.Type = t
	n.VerificationMethod = j.Header.Kid
	n.Challenge = j.Payload.Nonce
	n.Domain = j.Payload.Aud
	n.Jws = j.Jws
	return &n
}
func correctedVCToJWT(v *sdk.VerifiableCredential) string {
	if v == nil || v.Proof == nil || v.Proof.Jws == "" {
		panic("missing proof/signature")
	}
	if _, ok := sdk.JWTSignType[v.Proof.Type]; !ok {
		panic("unknown proof type")
	}
	i, id := split(v.Issuer)
	s, sub := split(v.CredentialSubject)
	// Adapt only the broken identity extraction and empty expiration branches,
	// then call the real SDK conversion and restore the projected metadata.
	n := *v
	p := *v.Proof
	n.Proof = &p
	n.Issuer = id
	n.CredentialSubject = sub
	if n.ExpirationDate == "" {
		n.ExpirationDate = "1970-01-01T00:00:00Z"
	}
	r, e := new(sdk.Credential).JsonCred2JWT(&n)
	check(e)
	j := jwt(r)
	j.Payload.VC.Issuer = i
	j.Payload.VC.CredentialSubject = s
	return compact(j)
}
func correctedVPToJWT(v *sdk.VerifiablePresentation, p *sdk.Proof) string {
	if p == nil || p.Jws == "" {
		panic("missing proof/signature")
	}
	if _, ok := sdk.JWTSignType[p.Type]; !ok {
		panic("unknown proof")
	}
	h, id := split(v.Holder)
	n := *v
	q := *p
	n.Holder = id
	n.VerifiableCredential = nil
	r, e := new(sdk.Credential).JsonPresentation2JWT(&n, &q)
	check(e)
	j := jwt(r)
	j.Payload.VP.Holder = h
	for _, c := range v.VerifiableCredential {
		j.Payload.VP.VerifiableCredential = append(j.Payload.VP.VerifiableCredential, correctedVCToJWT(c))
	}
	return compact(j)
}
func inRange(s int64) bool { return s >= -62167219200 && s <= 253402300799 }
func correctedJWTToVC(s string) *sdk.VerifiableCredential {
	j := jwt(s)
	p := j.Payload
	if p.VC == nil {
		panic("no vc")
	}
	proof := proofForJSON(p.VC.Proof, j)
	t := p.Iat
	if t == 0 {
		t = p.Nbf
	}
	if !inRange(t) || !inRange(p.Exp) {
		panic("unrepresentable UTC year")
	}
	// Original conversion supplies all structural fields and formatted dates;
	// the lossless values replace only the known float64/identity loss paths.
	adapted := jwt(s)
	adapted.Payload.VC.Issuer = nil
	adapted.Payload.VC.CredentialSubject = nil
	adapted.Payload.VC.Proof.Domain = nil
	adapted.Payload.Aud = nil
	adapted.Payload.VP = nil
	v, e := new(sdk.Credential).JWTCred2Json(compact(adapted))
	check(e)
	v.Issuer = merge(p.Iss, p.VC.Issuer)
	v.CredentialSubject = p.VC.CredentialSubject
	if p.Sub != "" {
		v.CredentialSubject = merge(p.Sub, p.VC.CredentialSubject)
	}
	v.CredentialStatus = p.VC.CredentialStatus
	v.Proof = proof
	return v
}
func correctedJWTToVP(s string) *sdk.VerifiablePresentation {
	j := jwt(s)
	p := j.Payload
	if p.VP == nil {
		panic("no vp")
	}
	proof := proofForJSON(p.VP.Proof, j)
	// Run the real outer conversion separately from corrected nested VC paths.
	copyJWT := jwt(s)
	copyJWT.Payload.VP.VerifiableCredential = nil
	copyJWT.Payload.VP.Holder = nil
	copyJWT.Payload.VP.Proof.Domain = nil
	copyJWT.Payload.Aud = nil
	copyJWT.Payload.VC = nil
	v, e := new(sdk.Credential).JWTPresentation2Json(compact(copyJWT))
	check(e)
	v.Holder = merge(p.Iss, p.VP.Holder)
	v.Proof = []*sdk.Proof{proof}
	for _, s := range p.VP.VerifiableCredential {
		v.VerifiableCredential = append(v.VerifiableCredential, correctedJWTToVC(s))
	}
	return v
}
func corrected(kind, input, proof string) (output string, accepted bool) {
	defer func() {
		if recover() != nil {
			output = ""
			accepted = false
		}
	}()
	switch kind {
	case "jsonVC":
		var v sdk.VerifiableCredential
		decode(input, &v)
		return correctedVCToJWT(&v), true
	case "jsonVP":
		var v sdk.VerifiablePresentation
		decode(input, &v)
		var p *sdk.Proof
		decode(proof, &p)
		return correctedVPToJWT(&v, p), true
	case "jwtVC":
		return js(correctedJWTToVC(input)), true
	case "jwtVP":
		return js(correctedJWTToVP(input)), true
	}
	panic(kind)
}
func build() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "Actual pinned four Credential conversion methods; separate Go reference minimally adapts identity/nil/empty-expiration branches using the actual converters, restores lossless dynamic fields/sub, rejects unknown algorithms and dates outside the four-digit UTC layout. Original Go acceptance/panic/mutation/output always retained. Source samples reused as labelled; added deterministic boundary data, no new signatures or network."}
	add := func(kind, input, proof, source string) {
		r := record{ID: fmt.Sprint(len(f.Records)), Kind: kind, Input: input, Proof: proof, Source: source}
		r.GoOutput, r.GoAccepted, r.GoPanicked, r.GoMutated = original(kind, input, proof)
		r.Expected, r.SwiftAccepted = corrected(kind, input, proof)
		r.Difference = r.GoAccepted != r.SwiftAccepted || r.GoOutput != r.Expected
		f.Records = append(f.Records, r)
	}
	base := func(t string) *sdk.VerifiableCredential {
		return &sdk.VerifiableCredential{Context: sdk.DefaultContext, Id: "urn:uuid:fixed", Type: sdk.DefaultCredentialType, Issuer: "did:ont:issuer", CredentialSubject: map[string]interface{}{"name": "Jayden Doe"}, IssuanceDate: "2020-06-29T10:11:36Z", ExpirationDate: "2020-06-30T10:11:36Z", CredentialStatus: &sdk.CredentialStatus{Id: "001122", Type: sdk.CREDENTIAL_STATUS_TYPE}, Proof: &sdk.Proof{Type: t, Created: "2020-06-29T10:11:36Z", ProofPurpose: sdk.PROOF_PURPOSE, VerificationMethod: "did:ont:issuer#keys-2", Hex: "01", Jws: "AQ=="}}
	}
	types := []string{"EcdsaSecp224r1VerificationKey2019", "EcdsaSecp256r1VerificationKey2019", "EcdsaSecp384r1VerificationKey2019", "EcdsaSecp521r1VerificationKey2019", "EcdsaSecp256k1VerificationKey2019", "Ed25519VerificationKey2018", "SM2VerificationKey2019"}
	for _, t := range types {
		c := base(t)
		add("jsonVC", js(c), "", "new seven-algorithm conversion, fixed JWS bytes not an authentic signature")
		s := correctedVCToJWT(c)
		add("jwtVC", s, "", "new seven-algorithm reverse conversion")
		p := &sdk.VerifiablePresentation{Context: sdk.DefaultContext, Id: "vp", Type: sdk.DefaultPresentationType, Holder: "did:ont:holder", VerifiableCredential: []*sdk.VerifiableCredential{c}}
		q := *c.Proof
		q.Challenge = "challenge"
		q.Domain = []interface{}{"a", "b"}
		add("jsonVP", js(p), js(q), "new seven-algorithm nested VP conversion")
		add("jwtVP", correctedVPToJWT(p, &q), "", "new seven-algorithm nested reverse VP")
	}
	for _, v := range []interface{}{nil, "did:ont:subject", map[string]interface{}{"id": "did:ont:subject"}, map[string]interface{}{"id": "did:ont:subject", "n": json.Number("9007199254740993"), "name": "Morgan Doe"}, map[string]interface{}{"id": nil}, map[string]interface{}{"id": 1}, map[string]interface{}{}, []interface{}{}, false, json.Number("9007199254740993")} {
		c := base(types[1])
		c.CredentialSubject = v
		add("jsonVC", js(c), "", "new subject identity/nil/number boundary")
		c = base(types[1])
		c.Issuer = v
		add("jsonVC", js(c), "", "new issuer identity/nil/number boundary")
	}
	for _, s := range []string{"", "invalid", "0000-02-29T1:00:00,123Z", "1969-12-31T23:59:59.999Z", "9999-12-31T23:59:59Z"} {
		c := base(types[1])
		c.ExpirationDate = s
		add("jsonVC", js(c), "", "new expiration conversion boundary")
	}
	for _, mode := range []string{"nil-proof", "empty-jws", "empty-type", "unknown-type", "empty-key"} {
		c := base(types[1])
		switch mode {
		case "nil-proof":
			c.Proof = nil
		case "empty-jws":
			c.Proof.Jws = ""
		case "empty-type":
			c.Proof.Type = ""
		case "unknown-type":
			c.Proof.Type = "future"
		case "empty-key":
			c.Proof.VerificationMethod = ""
		}
		add("jsonVC", js(c), "", "new "+mode)
	}
	for _, s := range []int64{-9223372036854775808, -62167219201, -62167219200, -1, 0, 1, 1593425496, 253402300799, 253402300800, 9223372036854775807} {
		j := jwt(correctedVCToJWT(base(types[1])))
		j.Payload.Iat = s
		j.Payload.Nbf = s
		j.Payload.Exp = s
		add("jwtVC", compact(j), "", "new UTC output year/zero/int64 boundary")
		f.Dates = append(f.Dates, date{Seconds: s, Go: time.Unix(s, 0).UTC().Format("2006-01-02T15:04:05Z"), SwiftAccepted: inRange(s)})
	}
	for _, mode := range []string{"nil-proof", "no-vc", "unknown-alg", "bad-issuer", "sub-string", "sub-object", "large-number", "float64-overflow", "iat-zero", "domain-nonce"} {
		j := jwt(correctedVCToJWT(base(types[1])))
		switch mode {
		case "nil-proof":
			j.Payload.VC.Proof = nil
		case "no-vc":
			j.Payload.VC = nil
		case "unknown-alg":
			j.Header.Alg = "future"
		case "bad-issuer":
			j.Payload.VC.Issuer = "not-object"
		case "sub-string":
			j.Payload.Sub = "did:ont:subject"
			j.Payload.VC.CredentialSubject = nil
		case "sub-object":
			j.Payload.Sub = "did:ont:subject"
			j.Payload.VC.CredentialSubject = map[string]interface{}{"name": "Morgan Doe"}
		case "large-number":
			j.Payload.VC.Issuer = map[string]interface{}{"n": json.Number("9007199254740993")}
			j.Payload.VC.CredentialSubject = map[string]interface{}{"n": json.Number("1.234567890123456789")}
		case "float64-overflow":
			j.Payload.VC.CredentialSubject = map[string]interface{}{"n": json.Number("1e+1000")}
			j.Payload.Aud = json.Number("-1e+1000")
		case "iat-zero":
			j.Payload.Iat = 0
		case "domain-nonce":
			j.Payload.Nonce = "n"
			j.Payload.Aud = map[string]interface{}{"n": json.Number("9007199254740993")}
		}
		add("jwtVC", compact(j), "", "new reverse "+mode)
	}
	c := base(types[1])
	q := *c.Proof
	q.Challenge = "n"
	q.Domain = false
	overflowVP := &sdk.VerifiablePresentation{Holder: "did:ont:holder", VerifiableCredential: []*sdk.VerifiableCredential{c}}
	overflowToken := jwt(correctedVPToJWT(overflowVP, &q))
	overflowToken.Payload.VP.Holder = map[string]interface{}{"n": json.Number("1e+1000")}
	add("jwtVP", compact(overflowToken), "", "new reverse holder float64 overflow")
	for _, holder := range []interface{}{nil, map[string]interface{}{"id": "did:ont:holder", "n": json.Number("9007199254740993")}} {
		p := &sdk.VerifiablePresentation{Id: "vp", Type: sdk.DefaultPresentationType, Holder: holder, VerifiableCredential: []*sdk.VerifiableCredential{c}}
		add("jsonVP", js(p), js(q), "new structured/nil holder")
		add("jwtVP", correctedVPToJWT(p, &q), "", "new lossless holder reverse")
	}
	p := &sdk.VerifiablePresentation{Holder: "did:ont:holder", VerifiableCredential: []*sdk.VerifiableCredential{nil}}
	add("jsonVP", js(p), js(q), "new nil nested VC")
	add("jsonVP", js(p), "null", "new nil VP proof")
	for _, s := range []string{"a.b.c", "e30=.e30=.", "bnVsbA==.bnVsbA==."} {
		add("jwtVC", s, "", "new invalid/missing VC")
		add("jwtVP", s, "", "new invalid/missing VP")
	}
	var timeVectors struct {
		Parsed []struct {
			Accepted bool
			Seconds  int64
		}
	}
	b, e := os.ReadFile("../../Tests/OntMigrationTests/Fixtures/credential-time.json")
	check(e)
	check(json.Unmarshal(b, &timeVectors))
	for _, d := range timeVectors.Parsed {
		if d.Accepted {
			f.Dates = append(f.Dates, date{Seconds: d.Seconds, Go: time.Unix(d.Seconds, 0).UTC().Format("2006-01-02T15:04:05Z"), SwiftAccepted: true})
		}
	}
	var models struct {
		Records []struct{ Kind, InputJSON, Source string }
	}
	b, e = os.ReadFile("../../Tests/OntMigrationTests/Fixtures/credential-models.json")
	check(e)
	check(json.Unmarshal(b, &models))
	for _, r := range models.Records {
		if strings.HasPrefix(r.Source, "original commented TestVerifyJSONCred") {
			if r.Kind == "credential" {
				add("jsonVC", r.InputJSON, "", r.Source)
			} else {
				var v sdk.VerifiablePresentation
				decode(r.InputJSON, &v)
				proof := "null"
				if len(v.Proof) > 0 {
					proof = js(v.Proof[0])
				}
				add("jsonVP", r.InputJSON, proof, r.Source)
			}
		}
	}
	var tokens struct {
		Tokens []struct{ Input, Source string }
	}
	b, e = os.ReadFile("../../Tests/OntMigrationTests/Fixtures/credential-jwt.json")
	check(e)
	check(json.Unmarshal(b, &tokens))
	for _, r := range tokens.Tokens {
		if strings.HasPrefix(r.Source, "original commented TestVerifyStringJWT") {
			kind := "jwtVC"
			if strings.Contains(r.Source, "jwtPresentation") {
				kind = "jwtVP"
			}
			add(kind, r.Input, "", r.Source)
		}
	}
	return f
}
func main() {
	out := flag.String("output", "", "explicit export")
	verify := flag.String("verify", "", "frozen fixture")
	swift := flag.String("swift", "", "fresh Swift outputs")
	flag.Parse()
	f := build()
	if *out != "" {
		b, e := json.MarshalIndent(f, "", "  ")
		check(e)
		check(os.WriteFile(*out, append(b, '\n'), 0644))
		fmt.Printf("Exported %d conversions and %d UTC format cases\n", len(f.Records), len(f.Dates))
		return
	}
	var old fixture
	b, e := os.ReadFile(*verify)
	check(e)
	check(json.Unmarshal(b, &old))
	if !reflect.DeepEqual(old, f) {
		panic("conversion fixture changed")
	}
	if *swift != "" {
		var got struct {
			Records []struct {
				ID       string `json:"id"`
				Accepted bool   `json:"accepted"`
				Output   string `json:"output"`
			} `json:"records"`
			Dates []struct {
				Seconds  int64  `json:"seconds"`
				Accepted bool   `json:"accepted"`
				Output   string `json:"output"`
			} `json:"dates"`
		}
		b, e := os.ReadFile(*swift)
		check(e)
		check(json.Unmarshal(b, &got))
		if len(got.Records) != len(f.Records) || len(got.Dates) != len(f.Dates) {
			panic("missing Swift conversion data")
		}
		for i, r := range got.Records {
			w := f.Records[i]
			if r.ID != w.ID || r.Accepted != w.SwiftAccepted || r.Output != w.Expected {
				panic("Swift conversion mismatch: " + w.ID)
			}
			if r.Accepted {
				if strings.HasPrefix(w.Kind, "json") {
					if compact(jwt(r.Output)) != r.Output {
						panic("Go compact normalization")
					}
				} else {
					var v interface{}
					if w.Kind == "jwtVC" {
						v = &sdk.VerifiableCredential{}
					} else {
						v = &sdk.VerifiablePresentation{}
					}
					decode(r.Output, v)
					if !bytes.Equal([]byte(js(v)), []byte(r.Output)) {
						panic("Go JSON normalization")
					}
				}
			}
		}
		for i, r := range got.Dates {
			w := f.Dates[i]
			if r.Seconds != w.Seconds || r.Accepted != w.SwiftAccepted || (r.Accepted && r.Output != w.Go) {
				panic("UTC format mismatch")
			}
		}
		fmt.Printf("Go reverse-checked %d fresh Swift conversions and %d UTC formats\n", len(got.Records), len(got.Dates))
	}
	fmt.Println("Frozen conversion vectors and original Go differences verified")
}
