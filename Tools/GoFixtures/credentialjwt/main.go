// Ontology's legacy padded-Base64 JWT codec. No node, wallet or new signatures.
package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"reflect"
	"regexp"
	"strconv"
	"strings"

	sdk "github.com/ontio/ontology-go-sdk"
)

type model struct {
	ID            string `json:"id"`
	Kind          string `json:"kind"`
	Input         string `json:"inputJSON"`
	GoAccepted    bool   `json:"goAccepted"`
	SwiftAccepted bool   `json:"swiftAccepted"`
	Protocol      string `json:"protocolJSON,omitempty"`
	Signing       string `json:"signingData,omitempty"`
	Compact       string `json:"compact,omitempty"`
}
type token struct {
	ID               string `json:"id"`
	Input            string `json:"input"`
	Source           string `json:"source"`
	GoAccepted       bool   `json:"goAccepted"`
	SwiftAccepted    bool   `json:"swiftAccepted"`
	GoNormalized     string `json:"goNormalized,omitempty"`
	Normalized       string `json:"losslessNormalized,omitempty"`
	Signing          string `json:"losslessSigningData,omitempty"`
	Protocol         string `json:"losslessProtocolJSON,omitempty"`
	NumberDifference bool   `json:"goNumberPrecisionOrSpellingDifference"`
}
type fixture struct {
	Revision string  `json:"goSDKRevision"`
	Source   string  `json:"source"`
	Models   []model `json:"models"`
	Tokens   []token `json:"tokens"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func js(v interface{}) string { b, e := json.Marshal(v); check(e); return string(b) }
func value(kind string) interface{} {
	switch kind {
	case "header":
		return &sdk.Header{}
	case "vc":
		return &sdk.VC{}
	case "vp":
		return &sdk.VP{}
	case "payload":
		return &sdk.Payload{}
	case "jwt":
		return &sdk.JWTCredential{}
	case "components":
		return &sdk.VerifiableCredentialJWT{}
	}
	panic(kind)
}
func decode(data string, v interface{}) error {
	d := json.NewDecoder(strings.NewReader(data))
	d.UseNumber()
	return d.Decode(v)
}
func compact(h, p, s string) string {
	return base64.StdEncoding.EncodeToString([]byte(h)) + "." + base64.StdEncoding.EncodeToString([]byte(p)) + "." + s
}
func build() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "Actual Go Header/VC/VP/Payload/JWTCredential/VerifiableCredentialJWT with json.Decoder.UseNumber; actual DeserializeJWT acceptance and ToString normalization recorded separately from lossless UseNumber projection. Large dynamic numbers expose Go's float64 loss. Original commented TestVerifyStringJWT strings reused as data, not executed network tests. New malformed/Base64/zero/int64 boundaries; no new signatures."}
	add := func(kind, input string) {
		r := model{ID: fmt.Sprint(len(f.Models)), Kind: kind, Input: input}
		v := value(kind)
		if decode(input, v) == nil {
			r.GoAccepted = true
			r.SwiftAccepted = true
			r.Protocol = js(v)
			if jwt, ok := v.(*sdk.JWTCredential); ok {
				b, e := jwt.SignData()
				check(e)
				r.Signing = string(b)
				r.Compact, e = jwt.ToString()
				check(e)
			}
		}
		if strings.Contains(input, `"ALG"`) {
			r.SwiftAccepted = false
		}
		f.Models = append(f.Models, r)
	}
	for _, kind := range []string{"header", "vc", "vp", "payload", "jwt", "components"} {
		for _, s := range []string{`null`, `{}`, `[]`, `1`, `"x"`, `{"future":true}`} {
			add(kind, s)
		}
	}
	inputs := map[string][]string{
		"header":     {`{"alg":"ES256","kid":"did:ont:issuer#keys-2","typ":"JWT"}`, `{"alg":null,"kid":null,"typ":null}`, `{"alg":1}`, `{"alg":"ES256","ALG":"ES512"}`},
		"vc":         {`{"@context":[null,"context"],"type":["VerifiableCredential"],"issuer":{"name":"Issuer"},"credentialSubject":{"id":"did:ont:holder","n":9007199254740993},"credentialStatus":{},"proof":{"domain":false}}`, `{"proof":null,"credentialSubject":0}`, `{"type":"VC"}`, `{"issuer":false}`},
		"vp":         {`{"@context":[],"type":["VerifiablePresentation"],"verifiableCredential":[null,"token"],"holder":{"name":"Holder"},"proof":{"hex":"01","jws":"AQ=="}}`, `{"verifiableCredential":[]}`, `{"verifiableCredential":[{}]}`},
		"payload":    {`{"iss":"did:ont:i","sub":"did:ont:s","aud":[],"exp":1,"nbf":2,"iat":3,"jti":"id","nonce":"n","vc":{},"vp":{}}`, `{"exp":-9223372036854775808,"nbf":9223372036854775807}`, `{"exp":9223372036854775808}`, `{"exp":1.0}`, `{"nbf":"1"}`, `{"vc":{"credentialSubject":{"n":9007199254740993,"e":1e+100,"fraction":1.234567890123456789}}}`, `{"aud":false,"exp":null,"nbf":null,"iat":null}`},
		"jwt":        {`{"header":{},"payload":{},"jws":"AA=="}`, `{"header":null,"payload":null,"jws":null}`, `{"header":{"alg":"ES256","kid":"k","typ":"JWT"},"payload":{"iss":"did:ont:i","vc":{"proof":{"created":"2020-06-29T10:11:36Z","proofPurpose":"assertionMethod"}}},"jws":"not a signature"}`, `{"header":[],"payload":{}}`, `{"jws":"a.b"}`, `{"payload":{"iat":-1},"jws":""}`},
		"components": {`{"Header":null,"Payload":null,"Signature":null}`, `{"Signature":""}`, `{"Signature":"AQID"}`, `{"Signature":[0,null,255]}`, `{"Signature":[256]}`, `{"Signature":"AQ==="}`, `{"Header":{"alg":"future"},"Payload":{"aud":false}}`},
	}
	for _, kind := range []string{"header", "vc", "vp", "payload", "jwt", "components"} {
		for _, s := range inputs[kind] {
			add(kind, s)
		}
	}
	addToken := func(input, source string) {
		r := token{ID: fmt.Sprint(len(f.Tokens)), Input: input, Source: source}
		v, e := sdk.DeserializeJWT(input)
		if e == nil {
			r.GoAccepted = true
			r.SwiftAccepted = true
			r.GoNormalized, e = v.ToString()
			check(e)
			parts := strings.Split(input, ".")
			h, e := base64.StdEncoding.DecodeString(parts[0])
			check(e)
			p, e := base64.StdEncoding.DecodeString(parts[1])
			check(e)
			lossless := &sdk.JWTCredential{Header: &sdk.Header{}, Payload: &sdk.Payload{}, Jws: parts[2]}
			check(decode(string(h), lossless.Header))
			check(decode(string(p), lossless.Payload))
			r.Normalized, e = lossless.ToString()
			check(e)
			b, e := lossless.SignData()
			check(e)
			r.Signing = string(b)
			r.Protocol = js(lossless)
			r.NumberDifference = r.Normalized != r.GoNormalized
		}
		if strings.Contains(source, "ambiguous alias") {
			r.SwiftAccepted = false
		}
		f.Tokens = append(f.Tokens, r)
	}
	for _, s := range []string{"", "a", "a.b", "a.b.c.d", "..", compact(`[]`, `{}`, ""), compact(`{}`, `[]`, ""), compact(`null`, `null`, ""), compact(`{}`, `{}`, ""), compact(`{"typ":"JWT","alg":"ES256","kid":"did:ont:i#keys-2"}`, `{"jti":"id","iss":"did:ont:i","exp":1593508847,"iat":1593422447,"nbf":1593422447,"vc":{"type":["VerifiableCredential"],"proof":{"created":"2020-06-29T17:20:47Z","proofPurpose":"assertionMethod"}}}`, "AA=="), compact(`{"alg":"unknown","future":true}`, `{"vc":{"credentialSubject":{"n":9007199254740993,"e":1.0,"x":1e+100}}}`, "any text"), compact(`{}`, `{"exp":9223372036854775808}`, "AA=="), compact(`{}`, `{"exp":1.0}`, "AA=="), "e31=.e30=.not-base64", "e3\r\n0=.e30=.", "e30.e30=.", "e30===.e30=.", "e30-.e30=."} {
		addToken(s, "new structural/Base64/numeric boundary")
	}
	addToken(compact(`{"alg":"ES256","ALG":"ES512"}`, `{}`, ""), "new ambiguous alias boundary")
	source, e := os.ReadFile("../../../ontology-go-sdk/cred_jwt_test.go")
	check(e)
	pattern := regexp.MustCompile(`(?m)^//(?:\\t|\s)*(\w+)\s*:=\s*("(?:[^"\\]|\\.)*")`)
	count := 0
	for _, m := range pattern.FindAllStringSubmatch(string(source), -1) {
		if m[1] != "jwtCred" && m[1] != "jwtPresentation" {
			continue
		}
		s, e := strconv.Unquote(m[2])
		check(e)
		addToken(s, "original commented TestVerifyStringJWT "+m[1])
		count++
	}
	if count != 2 {
		panic("missing original JWT samples")
	}
	return f
}
func eqJSON(a, b string) bool {
	parse := func(s string) interface{} {
		d := json.NewDecoder(bytes.NewBufferString(s))
		d.UseNumber()
		var v interface{}
		check(d.Decode(&v))
		return v
	}
	return reflect.DeepEqual(parse(a), parse(b))
}
func main() {
	out := flag.String("output", "", "export")
	verify := flag.String("verify", "", "verify")
	swift := flag.String("swift", "", "fresh Swift results")
	flag.Parse()
	f := build()
	if *out != "" {
		b, e := json.MarshalIndent(f, "", "  ")
		check(e)
		check(os.WriteFile(*out, append(b, '\n'), 0644))
		fmt.Printf("Exported %d JWT models and %d tokens\n", len(f.Models), len(f.Tokens))
		return
	}
	var old fixture
	b, e := os.ReadFile(*verify)
	check(e)
	check(json.Unmarshal(b, &old))
	if !reflect.DeepEqual(old, f) {
		panic("JWT fixture changed")
	}
	if *swift != "" {
		var got struct {
			Models []struct {
				ID            string
				Accepted      bool
				ProtocolJSON  string
				RoundTripJSON string
				SigningData   string
				Compact       string
			}
			Tokens []struct {
				ID           string
				Accepted     bool
				ProtocolJSON string
				SigningData  string
				Compact      string
			}
		}
		b, e = os.ReadFile(*swift)
		check(e)
		check(json.Unmarshal(b, &got))
		if len(got.Models) != len(f.Models) || len(got.Tokens) != len(f.Tokens) {
			panic("missing Swift JWT records")
		}
		for i, r := range got.Models {
			w := f.Models[i]
			if r.ID != w.ID || r.Accepted != w.SwiftAccepted {
				panic("JWT model acceptance: " + w.ID)
			}
			if !r.Accepted {
				continue
			}
			if r.ProtocolJSON != w.Protocol || !eqJSON(r.RoundTripJSON, w.Input) || r.SigningData != w.Signing || r.Compact != w.Compact {
				panic("JWT model bytes: " + w.ID)
			}
			v := value(w.Kind)
			check(decode(r.ProtocolJSON, v))
			if js(v) != w.Protocol {
				panic("JWT reverse model: " + w.ID)
			}
		}
		for i, r := range got.Tokens {
			w := f.Tokens[i]
			if r.ID != w.ID || r.Accepted != w.SwiftAccepted {
				panic("JWT token acceptance: " + w.ID)
			}
			if !r.Accepted {
				continue
			}
			if r.ProtocolJSON != w.Protocol || r.SigningData != w.Signing || r.Compact != w.Normalized {
				panic("JWT token bytes: " + w.ID)
			}
			v := &sdk.JWTCredential{}
			check(decode(r.ProtocolJSON, v))
			s, e := v.ToString()
			check(e)
			if s != r.Compact {
				panic("JWT reverse token: " + w.ID)
			}
		}
		fmt.Printf("Go reverse-verified %d Swift JWT models and %d tokens\n", len(got.Models), len(got.Tokens))
	}
	fmt.Printf("Go checked %d JWT models and %d compact tokens\n", len(f.Models), len(f.Tokens))
}
