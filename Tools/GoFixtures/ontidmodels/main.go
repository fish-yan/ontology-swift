// Pure encoding/json oracle for public Go DDO models; no keys or signing.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	sdk "github.com/ontio/ontology-go-sdk"
	"os"
	"reflect"
)

type record struct {
	ID            string `json:"id"`
	Kind          string `json:"kind"`
	Input         string `json:"inputJSON"`
	GoAccepted    bool   `json:"goAccepted"`
	SwiftAccepted bool   `json:"swiftAccepted"`
	Projection    string `json:"protocolJSON,omitempty"`
	Index         uint32 `json:"index"`
}
type fixture struct {
	Revision string   `json:"goSDKRevision"`
	Source   string   `json:"source"`
	States   []string `json:"states"`
	Records  []record `json:"records"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func evaluate(kind, input string) (projection string, index uint32, accepted bool) {
	var value interface{}
	switch kind {
	case "owner":
		value = &sdk.DDOOwner{}
	case "attribute":
		value = &sdk.DDOAttribute{}
	case "document":
		value = &sdk.DDO{}
	default:
		panic(kind)
	}
	if json.Unmarshal([]byte(input), value) != nil {
		return
	}
	if o, ok := value.(*sdk.DDOOwner); ok {
		index = o.GetIndex()
	}
	b, e := json.Marshal(value)
	check(e)
	return string(b), index, true
}
func build() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "actual public DDOOwner.GetIndex, DDOOwner/DDOAttribute/DDO encoding/json behavior. Attribute triple key=1/valueType=3/value=2 from SDK native_contract_test.go TestOntId, ID from fixed CreateID nonce instead of random original identity. Added nil/empty arrays, Base64/numeric bytes, Unicode fold, private index, unknown fields and rejected malformed/ambiguous inputs. No node or signatures.", States: []string{sdk.KEY_STATUS_REVOKE, sdk.KEY_STSTUS_IN_USE}}
	add := func(kind, input string, strict bool) {
		projection, index, ok := evaluate(kind, input)
		f.Records = append(f.Records, record{fmt.Sprintf("%s-%d", kind, len(f.Records)), kind, input, ok, ok && !strict, projection, index})
	}
	for _, kind := range []string{"owner", "attribute", "document"} {
		for _, input := range []string{`null`, `{}`, `[]`, `1`, `"text"`, `{"future":{"n":9007199254740993}}`} {
			add(kind, input, false)
		}
	}
	for _, s := range []string{
		`{"PubKeyId":"did:ont:test#keys-7","Type":"ECDSA","Curve":"P-256","Value":"00ff"}`,
		`{"pubkeyid":"lower","type":"","curve":null,"value":null}`,
		`{"PubKeyId":"kelvin","pubKeyIndex":4294967295,"Index":12}`,
		`{"PubKeyId":null,"Type":null,"Curve":null,"Value":null}`,
		`{"PubKeyId":"😀\u0000","Type":"unknown","Curve":"unknown","Value":"not a key","extension":[1,true,null]}`,
		`{"Value":123}`, `{"Curve":false}`, `{"PubKeyId":[]}`, `{"Type":{}}`,
	} {
		add("owner", s, false)
	}
	for _, s := range []string{`{"Key":"MQ==","ValueType":"Mw==","Value":"Mg=="}`, `{"Key":null,"ValueType":null,"Value":null}`, `{"Key":"","ValueType":[],"Value":""}`, `{"key":[null,0,255],"valuetype":[49],"value":[50]}`, `{"Key":"/w==","ValueType":"AA==","Value":"AQ=="}`, `{"Key":"M\r\nQ=="}`, `{"Key":"/x=="}`, `{"Key":"AB=="}`, `{"Key":"AQI="}`, `{"Key":"AQI"}`, `{"Key":"A Q=="}`, `{"Key":"AQ==="}`, `{"Key":true}`, `{"Key":{}}`, `{"Key":[256]}`, `{"Key":[-1]}`, `{"Key":[1.0]}`, `{"Key":["1"]}`} {
		add("attribute", s, false)
	}
	id, e := sdk.CreateID([]byte("ont-sdk-stage6-model"))
	check(e)
	for _, s := range []string{fmt.Sprintf(`{"OntId":%q,"Owners":[{"PubKeyId":%q,"Type":"ECDSA","Curve":"P-256","Value":"00"}],"Attributes":[{"Key":"MQ==","ValueType":"Mw==","Value":"Mg=="}],"Recovery":"did:ont:recovery"}`, id, id+"#keys-1"), `{"OntId":null,"Owners":null,"Attributes":null,"Recovery":null}`, `{"Owners":[],"Attributes":[]}`, `{"Owners":[null,{}],"Attributes":[null,{}, {"Key":[],"ValueType":null,"Value":""}]}`, `{"ontid":"lower","ownerſ":[{"pubkeyid":"fold"}],"attributes":[{"Key":"MQ=="}],"recovery":"raw"}`, `{"Owners":[{"private":{"n":9007199254740993}}],"Attributes":[{"Key":"/w==","future":[true]}],"future":9007199254740993}`, `{"Owners":{}}`, `{"Owners":[1]}`, `{"Attributes":[{"Key":"bad"}]}`, `{"Attributes":"text"}`, `{"OntId":1}`, `{"Recovery":[]}`} {
		add("document", s, false)
	}
	for _, v := range []struct{ kind, input string }{{"owner", `{"PubKeyId":"a","pubkeyid":"b"}`}, {"attribute", `{"Key":"MQ==","Key":"Mg=="}`}, {"document", `{"Owners":[],"ownerſ":null}`}, {"document", `{"Owners":[{"PubKeyId":"a","pubkeyid":"b"}]}`}, {"attribute", `{"Key":"MQ==","Key":"Mg=="}`}} {
		add(v.kind, v.input, true)
	}
	for _, text := range []string{`{"Key":"AA-_"}`, `{"Key":"AA\u0000A"}`, `{"Key":"AAAA####"}`, `{"Key":"AAA=AAAA"}`} {
		add("attribute", text, false)
	}
	return f
}
func canonical(s string) string {
	var v interface{}
	check(json.Unmarshal([]byte(s), &v))
	b, e := json.Marshal(v)
	check(e)
	return string(b)
}
func main() {
	output := flag.String("output", "", "export")
	verify := flag.String("verify", "", "verify frozen")
	swift := flag.String("verify-swift", "", "verify Swift projections")
	flag.Parse()
	f := build()
	switch {
	case *output != "":
		b, e := json.MarshalIndent(f, "", "  ")
		check(e)
		check(os.WriteFile(*output, append(b, '\n'), 0644))
	case *verify != "":
		var old fixture
		b, e := os.ReadFile(*verify)
		check(e)
		check(json.Unmarshal(b, &old))
		if !reflect.DeepEqual(old, f) {
			panic("model fixture changed")
		}
	case *swift != "":
		var records []struct {
			ID         string `json:"id"`
			Accepted   bool   `json:"accepted"`
			Projection string `json:"protocolJSON"`
			Index      uint32 `json:"index"`
		}
		b, e := os.ReadFile(*swift)
		check(e)
		check(json.Unmarshal(b, &records))
		if len(records) != len(f.Records) {
			panic("incomplete outputs")
		}
		for i, o := range records {
			r := f.Records[i]
			if o.ID != r.ID || o.Accepted != r.SwiftAccepted || (o.Accepted && (canonical(o.Projection) != canonical(r.Projection) || o.Index != r.Index)) {
				panic("Swift DDO differs: " + r.ID)
			}
		}
	default:
		panic("specify output/verify/verify-swift")
	}
	fmt.Printf("Go checked %d legacy DDO model vectors\n", len(f.Records))
}
