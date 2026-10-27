// Frozen codec/signing-data vectors. No Init(), wallet.dat, node or new signatures.
package main

import (
	"bytes"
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

type record struct {
	ID             string   `json:"id"`
	Kind           string   `json:"kind"`
	Input          string   `json:"inputJSON"`
	GoAccepted     bool     `json:"goAccepted"`
	SwiftAccepted  bool     `json:"swiftAccepted"`
	Protocol       string   `json:"protocolJSON,omitempty"`
	SignData       string   `json:"signingJSON,omitempty"`
	GoSignAccepted bool     `json:"goSigningAccepted"`
	SignPanicked   bool     `json:"goSigningPanicked"`
	ProofData      []string `json:"perProofSigningJSON,omitempty"`
	Source         string   `json:"source"`
}
type fixture struct {
	Revision  string                 `json:"goSDKRevision"`
	Source    string                 `json:"source"`
	Constants map[string]interface{} `json:"constants"`
	Records   []record               `json:"records"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func js(v interface{}) string { b, e := json.Marshal(v); check(e); return string(b) }
func value(kind string) interface{} {
	switch kind {
	case "status":
		return &sdk.CredentialStatus{}
	case "proof":
		return &sdk.Proof{}
	case "request":
		return &sdk.Request{}
	case "credential":
		return &sdk.VerifiableCredential{}
	case "presentation":
		return &sdk.VerifiablePresentation{}
	case "key":
		return &sdk.PublicKey{}
	case "identity":
		return &sdk.OntIdObject{}
	}
	panic(kind)
}
func signing(v interface{}) (data string, accepted, panicked bool) {
	defer func() {
		if recover() != nil {
			panicked = true
		}
	}()
	var b []byte
	var e error
	switch v := v.(type) {
	case *sdk.Request:
		b, e = sdk.GenRequestMsg(v)
	case *sdk.VerifiableCredential:
		b, e = sdk.GenCredentialMsg(v)
	case *sdk.VerifiablePresentation:
		b, e = sdk.GenPresentationMsg(v)
	default:
		return "", false, false
	}
	if e != nil {
		return "", false, false
	}
	return string(b), true, false
}
func build() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "Actual Go models plus GenRequestMsg/GenCredentialMsg/GenPresentationMsg, decoded with UseNumber to preserve legal json.Number caller inputs. Reuses live TestCredential/TestJWTCredential Relationship data and commented TestVerifyJSONCred samples as labelled; those network tests are not invoked. Added nil/error/Unicode/omitempty/resource boundary data. No new signatures, wallet or node.", Constants: map[string]interface{}{"CREDENTIAL_STATUS_TYPE": sdk.CREDENTIAL_STATUS_TYPE, "PROOF_PURPOSE": sdk.PROOF_PURPOSE, "UUID_PREFIX": sdk.UUID_PREFIX, "DefaultContext": sdk.DefaultContext, "DefaultCredentialType": sdk.DefaultCredentialType, "DefaultPresentationType": sdk.DefaultPresentationType, "HEADER_TYPE": sdk.HEADER_TYPE, "JWTSignType": sdk.JWTSignType, "JsonSignType": sdk.JsonSignType}}
	add := func(kind, input, source string) {
		r := record{ID: fmt.Sprint(len(f.Records)), Kind: kind, Input: input, Source: source}
		v := value(kind)
		d := json.NewDecoder(strings.NewReader(input))
		d.UseNumber()
		if d.Decode(v) == nil {
			r.GoAccepted = true
			r.SwiftAccepted = true
			r.Protocol = js(v)
			r.SignData, r.GoSignAccepted, r.SignPanicked = signing(v)
			if p, ok := v.(*sdk.VerifiablePresentation); ok {
				for _, proof := range p.Proof {
					if proof == nil {
						continue
					}
					copy := *p
					copy.Proof = []*sdk.Proof{proof}
					data, ok, _ := signing(&copy)
					if ok {
						r.ProofData = append(r.ProofData, data)
					}
				}
			}
		}
		// Go's ambiguous case aliases depend on decoder traversal. Swift rejects them.
		if strings.Contains(source, "ambiguous alias") {
			r.SwiftAccepted = false
		}
		f.Records = append(f.Records, r)
	}
	generic := []string{`null`, `{}`, `[]`, `true`, `1`, `"x"`, `{"future":{"integer":9007199254740993}}`}
	for _, kind := range []string{"status", "proof", "request", "credential", "presentation", "key", "identity"} {
		for _, s := range generic {
			add(kind, s, "new zero/type/extension boundary")
		}
	}
	proofs := []string{`{}`, `{"type":"EcdsaSecp256r1VerificationKey2019","created":"2020-06-29T10:11:36Z","challenge":"<>&\u2028\u2029","domain":["https://example.com/a/b"],"proofPurpose":"assertionMethod","verificationMethod":"did:ont:issuer#keys-2","hex":"0102","jws":"AA=="}`, `{"domain":""}`, `{"domain":false}`, `{"domain":0}`, `{"domain":[]}`, `{"domain":{}}`, `{"domain":null}`, `{"TYPE":null,"HEX":null}`, `{"type":1}`, `{"domain":{"z":1,"a":2,"𐀀":3,"":4}}`, `{"domain":{"large":9007199254740993,"fraction":1.234567890123456789,"exp":1e+100}}`, `{"type":"a","Type":"b"}`}
	for _, s := range proofs {
		source := "new proof and Go escaping/omitempty boundary"
		if strings.Contains(s, `"Type":"b"`) {
			source = "new ambiguous alias boundary"
		}
		add("proof", s, source)
	}
	controls := ""
	for i := 0; i < 32; i++ {
		controls += string(rune(i))
	}
	add("proof", js(map[string]interface{}{"challenge": controls + "\"\\/é😀"}), "new JSON control and UTF-8 escaping boundary")
	subject := []map[string]string{{"id": "did:example:ebfeb1f712ebc6f1c276e12ec21", "name": "Jayden Doe", "spouse": "did:example:c276e12ec21ebfeb1f712ebc6f1"}, {"id": "did:example:c276e12ec21ebfeb1f712ebc6f1", "name": "Morgan Doe", "spouse": "did:example:ebfeb1f712ebc6f1c276e12ec21"}}
	proof := json.RawMessage(proofs[1])
	status := map[string]string{"id": "52df370680de17bc5d4262c446f102a0ee0d6312", "type": "AttestContract"}
	request := map[string]interface{}{"credentialSubject": subject, "ontId": "did:ont:holder", "proof": proof}
	add("request", js(request), "exported-derived TestCredential/TestJWTCredential RelationshipCredential sample, fixed proof")
	credential := map[string]interface{}{"@context": append(append([]string{}, sdk.DefaultContext...), "context1", "context2"), "id": "urn:uuid:00000000-0000-4000-8000-000000000001", "type": []string{"VerifiableCredential", "RelationshipCredential"}, "issuer": "did:ont:issuer", "issuanceDate": "2020-06-29T10:11:36Z", "expirationDate": "2020-06-30T10:11:36Z", "credentialSubject": subject, "credentialStatus": status, "proof": proof}
	add("credential", js(credential), "exported-derived TestCredential/TestJWTCredential contexts/types/subject, fixed metadata")
	for _, subject := range []interface{}{nil, false, "", []interface{}{}, map[string]interface{}{}, json.Number("9007199254740993")} {
		copy := make(map[string]interface{})
		for k, v := range credential {
			copy[k] = v
		}
		copy["credentialSubject"] = subject
		add("credential", js(copy), "new interface omitempty/number boundary")
	}
	for _, input := range []string{`{"proof":null}`, `{"proof":{"hex":"ab"},"credentialSubject":false}`, `{"proof":[]}`, `{"ontId":null,"proof":{}}`, `{"@context":[null,"x"],"type":[],"proof":{}}`, `{"@context":"x"}`, `{"type":[1]}`, `{"credentialStatus":{}}`, `{"credentialStatus":[]}`} {
		add("request", input, "new request boundary")
		add("credential", input, "new credential boundary")
	}
	for _, proofs := range [][]interface{}{nil, {}, {proof}, {proof, proof}, {nil}, {proof, nil}} {
		p := map[string]interface{}{"@context": sdk.DefaultContext, "id": "urn:uuid:fixed", "type": sdk.DefaultPresentationType, "holder": "did:ont:holder", "verifiableCredential": []interface{}{credential, nil}, "proof": proofs}
		add("presentation", js(p), "new presentation/proof-list boundary; multi-proof issue/preimage difference")
	}
	for _, s := range []string{`{"id":"a","ID":"b"}`, `{"Id":7}`, `{"id":null}`, `{"ID":"did:ont:issuer#keys-2","TYPE":"EcdsaSecp256r1VerificationKey2019","publicKeyHex":"ab"}`} {
		source := "new key/identity boundary"
		if strings.Contains(s, `"ID":"b"`) {
			source = "new ambiguous alias boundary"
		}
		add("key", s, source)
		add("identity", s, source)
	}
	// Reuse the original commented static JSON, without claiming execution of that test.
	source, e := os.ReadFile("../../../ontology-go-sdk/cred_test.go")
	check(e)
	pattern := regexp.MustCompile(`(?m)^//(?:\\t|\s)*(\w+)\s*:=\s*("(?:[^"\\]|\\.)*")`)
	staticCount := 0
	for _, m := range pattern.FindAllStringSubmatch(string(source), -1) {
		name := m[1]
		if name != "credString" && name != "presentationString" {
			continue
		}
		s, e := strconv.Unquote(m[2])
		check(e)
		kind := "credential"
		if name == "presentationString" {
			kind = "presentation"
		}
		add(kind, s, "original commented TestVerifyJSONCred static "+name)
		staticCount++
	}
	if staticCount != 2 {
		panic("missing original commented JSON samples")
	}
	return f
}
func equalJSON(a, b string) bool {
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
	verify := flag.String("verify", "", "verify frozen")
	swift := flag.String("swift", "", "fresh Swift records")
	flag.Parse()
	f := build()
	// Normalize interface-backed metadata to the JSON types in the frozen file.
	var normalized fixture
	check(json.Unmarshal([]byte(js(f)), &normalized))
	f = normalized
	if *out != "" {
		b, e := json.MarshalIndent(f, "", "  ")
		check(e)
		check(os.WriteFile(*out, append(b, '\n'), 0644))
		fmt.Printf("Exported %d credential models\n", len(f.Records))
		return
	}
	var old fixture
	b, e := os.ReadFile(*verify)
	check(e)
	check(json.Unmarshal(b, &old))
	if !reflect.DeepEqual(old, f) {
		panic("credential fixture changed")
	}
	if *swift != "" {
		var got []struct {
			ID                  string
			Accepted            bool
			ProtocolJSON        string
			RoundTripJSON       string
			SigningJSON         string
			SigningAccepted     bool
			PerProofSigningJSON []string
		}
		b, e = os.ReadFile(*swift)
		check(e)
		check(json.Unmarshal(b, &got))
		if len(got) != len(f.Records) {
			panic("missing Swift model records")
		}
		for i, r := range got {
			w := f.Records[i]
			if r.ID != w.ID || r.Accepted != w.SwiftAccepted {
				panic("Swift acceptance: " + w.ID)
			}
			if !r.Accepted {
				continue
			}
			if r.ProtocolJSON != w.Protocol || !equalJSON(r.RoundTripJSON, w.Input) {
				panic("Swift encoding: " + w.ID)
			}
			v := value(w.Kind)
			d := json.NewDecoder(strings.NewReader(r.ProtocolJSON))
			d.UseNumber()
			check(d.Decode(v))
			if js(v) != w.Protocol {
				panic("Go reverse model: " + w.ID)
			}
			if r.SigningAccepted != w.GoSignAccepted || r.SigningJSON != w.SignData || !reflect.DeepEqual(r.PerProofSigningJSON, w.ProofData) {
				panic("Swift signing data: " + w.ID)
			}
		}
		fmt.Printf("Go reverse-verified %d fresh Swift credential models and preimages\n", len(got))
	}
	fmt.Printf("Go checked %d credential models\n", len(f.Records))
}
