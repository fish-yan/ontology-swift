// Frozen public ONT ID query oracle. No keys, signatures, chain access or assets.
package main

import (
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	sdk "github.com/ontio/ontology-go-sdk"
	"github.com/ontio/ontology/core/types"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"
)

type record struct {
	ID            string `json:"id"`
	Operation     string `json:"operation"`
	Identity      string `json:"identityHex"`
	Selector      string `json:"selectorHex"`
	Index         int64  `json:"index"`
	Response      string `json:"responseJSON"`
	Unsigned      string `json:"unsignedHex"`
	GoAccepted    bool   `json:"goAccepted"`
	GoPanics      bool   `json:"goPanics"`
	SwiftAccepted bool   `json:"swiftAccepted"`
	Value         string `json:"valueHex"`
}
type fixture struct {
	Revision string   `json:"goSDKRevision"`
	Source   string   `json:"source"`
	Nonce    uint32   `json:"nonce"`
	Records  []record `json:"records"`
}

func check(err error) {
	if err != nil {
		panic(err)
	}
}
func raw(s string) []byte { b, e := hex.DecodeString(s); check(e); return b }
func evaluate(c *sdk.OntologySdk, op, id, selector string, index int) (value []byte, accepted, panics bool) {
	defer func() {
		if recover() != nil {
			panics = true
		}
	}()
	var err error
	switch op {
	case "publicKeys":
		value, err = c.Native.OntId.GetPublicKeysJson(id)
	case "attributesJSON":
		value, err = c.Native.OntId.GetAttributesJson(id)
	case "attributes":
		value, err = c.Native.OntId.GetAttributes(id)
	case "attribute":
		value, err = c.Native.OntId.GetAttributeByKey(id, selector)
	case "service":
		value, err = c.Native.OntId.GetServiceJson(id, selector)
	case "keyState":
		var s string
		s, err = c.Native.OntId.GetKeyState(id, index)
		value = []byte(s)
	case "controller":
		value, err = c.Native.OntId.GetControllerJson(id)
	case "document":
		value, err = c.Native.OntId.GetDocumentJson(id)
	case "ddo":
		value, err = c.Native.OntId.GetDDO(id)
	default:
		panic(op)
	}
	accepted = err == nil
	return
}
func export() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "actual public OntId queries against local httptest; native_contract_test.go TestOntId selector 1 reused; random identity replaced by CreateID fixed nonce; added binary inputs, int64 extrema and response boundaries; normalized nonce 77; Go nil-result panics and ignored VM faults recorded", Nonce: 77}
	id, e := sdk.CreateID([]byte("ont-sdk-stage6-query"))
	check(e)
	responses := []string{`{"State":1,"Gas":0,"Result":""}`, `{"State":1,"Gas":0,"Result":"31"}`, `{"State":1,"Gas":0,"Result":"7b226e223a393030373139393235343734303939337d"}`, `{"State":1,"Gas":0,"Result":"ff00"}`, `{"State":1,"Gas":0,"Result":"0"}`, `{"State":1,"Gas":0,"Result":[]}`, `{"State":1,"Gas":0}`, `{"State":0,"Gas":0,"Result":"31"}`, `{"State":1,"Gas":0,"Result":null}`}
	for _, input := range []struct {
		id, selector string
		index        int64
	}{{id, "1", 1}, {string([]byte{0xff, 0, 1}), "服务\x00😀", -9223372036854775808}, {"", "", 9223372036854775807}} {
		for _, op := range []string{"publicKeys", "attributesJSON", "attributes", "attribute", "service", "keyState", "controller", "document", "ddo"} {
			for ri, response := range responses {
				r := record{ID: fmt.Sprintf("%d-%s-%d", len(f.Records)/81, op, ri), Operation: op, Identity: hex.EncodeToString([]byte(input.id)), Selector: hex.EncodeToString([]byte(input.selector)), Index: input.index, Response: response}
				var captured *types.MutableTransaction
				server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, request *http.Request) {
					var body struct {
						ID     string
						Method string
						Params []json.RawMessage
					}
					check(json.NewDecoder(request.Body).Decode(&body))
					if body.Method != "sendrawtransaction" || len(body.Params) != 2 || string(body.Params[1]) != "1" {
						panic("not pre-execution")
					}
					var encoded string
					check(json.Unmarshal(body.Params[0], &encoded))
					tx, e := types.TransactionFromRawBytes(raw(encoded))
					check(e)
					captured = tx.IntoMutable()
					captured.Nonce = 77
					fmt.Fprintf(w, `{"id":%q,"error":0,"result":%s}`, body.ID, response)
				}))
				c := sdk.NewOntologySdk()
				c.NewRpcClient().SetAddress(server.URL).SetHttpClient(server.Client())
				value, accepted, panics := evaluate(c, op, input.id, input.selector, int(input.index))
				server.Close()
				if captured == nil {
					panic("missing request")
				}
				tx, e := captured.IntoImmutable()
				check(e)
				r.Unsigned = hex.EncodeToString(tx.Raw[:len(tx.Raw)-1])
				r.GoAccepted = accepted
				r.GoPanics = panics
				r.Value = hex.EncodeToString(value)
				r.SwiftAccepted = accepted && ri != 7
				f.Records = append(f.Records, r)
			}
		}
	}
	return f
}
func main() {
	output := flag.String("output", "", "export fixture")
	verify := flag.String("verify", "", "verify fixture")
	swift := flag.String("verify-swift", "", "check fresh Swift results")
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
			panic("ONT ID oracle changed")
		}
	case *swift != "":
		var outputs []struct {
			ID       string `json:"id"`
			Unsigned string `json:"unsignedHex"`
			Accepted bool   `json:"accepted"`
			Value    string `json:"valueHex"`
		}
		b, e := os.ReadFile(*swift)
		check(e)
		check(json.Unmarshal(b, &outputs))
		if len(outputs) != len(f.Records) {
			panic("incomplete outputs")
		}
		for i, o := range outputs {
			r := f.Records[i]
			if o.ID != r.ID || o.Unsigned != r.Unsigned || o.Accepted != r.SwiftAccepted || (o.Accepted && o.Value != r.Value) {
				panic("Swift differs: " + r.ID)
			}
		}
	default:
		panic("specify output/verify/verify-swift")
	}
	fmt.Printf("Go checked %d ONT ID queries\n", len(f.Records))
}
