// Captures actual pinned SDK HTTP requests against an in-process local server.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"
	"sync"

	"github.com/ontio/ontology-go-sdk/client"
	"github.com/ontio/ontology/common"
	"github.com/ontio/ontology/core/types"
)

type request struct {
	Method  string          `json:"method"`
	Path    string          `json:"path"`
	Query   string          `json:"query"`
	Content string          `json:"contentType"`
	Body    json.RawMessage `json:"body"`
}
type wire struct {
	ID         string    `json:"id"`
	Backend    string    `json:"backend"`
	BaseSuffix string    `json:"baseSuffix"`
	Requests   []request `json:"requests"`
}
type responseCase struct {
	ID         string `json:"id"`
	Backend    string `json:"backend"`
	Status     int    `json:"status"`
	Body       string `json:"body"`
	GoValid    bool   `json:"goValid"`
	SwiftValid bool   `json:"swiftValid"`
	Result     string `json:"resultJSON,omitempty"`
}
type fixture struct {
	Source      string         `json:"source"`
	Revision    string         `json:"goSDKRevision"`
	Hash        string         `json:"hashHex"`
	Address     string         `json:"addressHex"`
	Transaction string         `json:"transactionHex"`
	Wires       []wire         `json:"wires"`
	Responses   []responseCase `json:"responses"`
}
type output struct {
	Wires     []wire `json:"wires"`
	Responses []struct {
		ID     string `json:"id"`
		Result string `json:"resultJSON"`
	} `json:"responses"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func raw(s string) []byte     { b, e := hex.DecodeString(s); check(e); return b }
func js(v interface{}) []byte { b, e := json.Marshal(v); check(e); return b }
func export() fixture {
	var original struct {
		Records []struct {
			Raw string `json:"transactionHex"`
		}
	}
	b, e := os.ReadFile("../../Tests/OntMigrationTests/Fixtures/transaction-draft.json")
	check(e)
	check(json.Unmarshal(b, &original))
	tx, e := types.TransactionFromRawBytes(raw(original.Records[0].Raw))
	check(e)
	hash := common.Uint256{}
	for i := range hash {
		hash[i] = byte(i + 1)
	}
	address := common.Address{}
	for i := range address {
		address[i] = byte(i + 1)
	}
	f := fixture{Source: "derived local httptest captures of pinned SDK ClientMgr RPC/REST methods and public transaction-draft.json; not original network-test outputs; envelope error/status/id/alias boundaries are added cases; no node, signing or asset use", Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Hash: hash.ToHexString(), Address: address.ToHexString(), Transaction: original.Records[0].Raw}
	call := func(c *client.ClientMgr, id string) {
		switch id {
		case "version":
			c.GetVersion()
		case "network":
			c.GetNetworkId()
		case "height":
			c.GetCurrentBlockHeight()
		case "best":
			c.GetCurrentBlockHash()
		case "block-height":
			c.GetBlockByHeight(4294967295)
		case "block-hash":
			c.GetBlockByHash(f.Hash)
		case "block-info":
			c.GetBlockInfoByHeight(7)
		case "block-hash-height":
			c.GetBlockHash(7)
		case "transaction":
			c.GetTransaction(f.Hash)
		case "transaction-height":
			c.GetBlockHeightByTxHash(f.Hash)
		case "block-transactions":
			c.GetBlockTxHashesByHeight(7)
		case "contract":
			c.GetSmartContract(f.Address)
		case "storage":
			c.GetStorage(f.Address, []byte{0, 255, 1})
		case "storage-empty":
			c.GetStorage(f.Address, nil)
		case "events":
			c.GetSmartContractEvent(f.Hash)
		case "events-block":
			c.GetSmartContractEventByBlock(7)
		case "merkle":
			c.GetMerkleProof(f.Hash)
		case "cross-proof":
			c.GetCrossStatesProof(7, []byte{0, 255, 1})
		case "cross-leaves":
			c.GetCrossStatesLeafHashes(42.5)
		case "cross-message":
			c.GetCrossChainMsg(7)
		case "mempool-state":
			c.GetMemPoolTxState(f.Hash)
		case "mempool-count":
			c.GetMemPoolTxCount()
		case "store-proof":
			client.NewLayer2ClientMgr(c).GetLayer2StoreProof([]byte{0, 255, 1})
		case "pre-execute":
			c.PreExecTransaction(tx.IntoMutable())
		case "submit":
			c.SendTransaction(tx.IntoMutable())
		default:
			panic(id)
		}
	}
	capture := func(backend, id, suffix string) {
		w := wire{ID: id, Backend: backend, BaseSuffix: suffix, Requests: []request{}}
		var captureLock sync.Mutex
		server := httptest.NewServer(http.HandlerFunc(func(out http.ResponseWriter, r *http.Request) {
			b, e := io.ReadAll(r.Body)
			check(e)
			if len(b) == 0 {
				b = []byte("null")
			}
			captureLock.Lock()
			w.Requests = append(w.Requests, request{r.Method, r.URL.EscapedPath(), r.URL.RawQuery, r.Header.Get("Content-Type"), b})
			captureLock.Unlock()
			var result interface{} = f.Hash
			var envelope map[string]interface{}
			if backend == "rpc" {
				var req map[string]interface{}
				check(json.Unmarshal(b, &req))
				if req["method"] == "getblockcount" {
					result = 8
				}
				envelope = map[string]interface{}{"id": req["id"], "error": 0, "desc": "SUCCESS", "result": result}
			} else {
				if r.URL.Path == "/api/v1/block/height" {
					result = 7
				}
				envelope = map[string]interface{}{"Error": 0, "Desc": "SUCCESS", "Result": result, "Action": "test", "Version": "1.0.0"}
			}
			out.Header().Set("Content-Type", "application/json")
			out.Write(js(envelope))
		}))
		defer server.Close()
		c := &client.ClientMgr{}
		if backend == "rpc" {
			c.NewRpcClient().SetAddress(server.URL + suffix).SetHttpClient(server.Client())
		} else {
			c.NewRestClient().SetAddress(server.URL + suffix).SetHttpClient(server.Client())
		}
		call(c, id)
		captureLock.Lock()
		f.Wires = append(f.Wires, w)
		captureLock.Unlock()
	}
	for _, backend := range []string{"rpc", "rest"} {
		for _, id := range []string{"version", "network", "height", "best", "block-height", "block-hash", "block-info", "block-hash-height", "transaction", "transaction-height", "block-transactions", "contract", "storage", "storage-empty", "events", "events-block", "merkle", "cross-proof", "cross-leaves", "cross-message", "mempool-state", "mempool-count", "store-proof", "pre-execute", "submit"} {
			capture(backend, id, "")
		}
	}
	capture("rpc", "version", "/prefix?token=a+b")
	capture("rest", "version", "/prefix?token=a+b")
	capture("rest", "block-height", "/prefix?token=a+b")
	for _, backend := range []string{"rpc", "rest"} {
		for _, spec := range []struct {
			id     string
			status int
			body   string
			swift  bool
		}{
			{"success", 200, `{"id":"1","error":0,"desc":"SUCCESS","result":{"amount":18446744073709551615}}`, true},
			{"uppercase", 200, `{"Id":"1","Error":0,"Desc":"SUCCESS","Result":[null,1,"x"]}`, true},
			{"null-result", 200, `{"id":"1","error":null,"desc":null,"result":null}`, true},
			{"remote", 200, `{"id":"1","error":44004,"desc":"missing","result":{"detail":"x"}}`, false},
			{"remote-no-result", 200, `{"id":"1","error":44004,"desc":"missing"}`, false},
			{"http-failure", 503, `{"id":"1","error":0,"result":"wrong-success"}`, false},
			{"missing-result", 200, `{"id":"1","error":0}`, false},
			{"null-envelope", 200, `null`, false},
			{"duplicate-alias", 200, `{"id":"1","error":0,"Error":0,"result":1}`, false},
			{"wrong-id", 200, `{"id":"wrong","error":0,"result":1}`, backend == "rest"},
			{"missing-id", 200, `{"error":0,"result":1}`, backend == "rest"},
			{"invalid-action", 200, `{"id":"1","error":0,"result":1,"action":3}`, backend == "rpc"},
			{"invalid-version", 200, `{"id":"1","error":0,"result":1,"version":3}`, backend == "rpc"},
			{"invalid-json", 200, `{`, false},
			{"error-overflow", 200, `{"id":"1","error":9223372036854775808,"result":1}`, false},
		} {
			r := responseCase{ID: backend + "/" + spec.id, Backend: backend, Status: spec.status, Body: spec.body, SwiftValid: spec.swift}
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(spec.status); io.WriteString(w, spec.body) }))
			c := &client.ClientMgr{}
			if backend == "rpc" {
				c.NewRpcClient().SetAddress(server.URL).SetHttpClient(server.Client())
			} else {
				c.NewRestClient().SetAddress(server.URL).SetHttpClient(server.Client())
			}
			b, e := c.GetBlockInfoByHeight(7)
			server.Close()
			r.GoValid = e == nil
			if len(b) > 0 {
				r.Result = string(b)
			}
			f.Responses = append(f.Responses, r)
		}
	}
	return f
}
func canonical(v interface{}) []byte { return js(v) }
func main() {
	out := flag.String("output", "", "export deterministic HTTP captures")
	verify := flag.String("verify", "", "verify capture fixture")
	swift := flag.String("verify-swift", "", "verify actual Swift request/results")
	flag.Parse()
	expected := export()
	if *out != "" {
		b, e := json.MarshalIndent(expected, "", "  ")
		check(e)
		check(os.WriteFile(*out, append(b, '\n'), 0644))
		fmt.Printf("exported %d HTTP operations / %d response cases\n", len(expected.Wires), len(expected.Responses))
		return
	}
	if *verify != "" {
		b, e := os.ReadFile(*verify)
		check(e)
		var actual fixture
		check(json.Unmarshal(b, &actual))
		if !bytes.Equal(canonical(actual), canonical(expected)) {
			panic("Go HTTP captures changed")
		}
		fmt.Printf("Go verified %d HTTP operations / %d responses\n", len(expected.Wires), len(expected.Responses))
		return
	}
	if *swift != "" {
		b, e := os.ReadFile(*swift)
		check(e)
		var actual output
		check(json.Unmarshal(b, &actual))
		if len(actual.Wires) != len(expected.Wires) {
			panic("incomplete request coverage")
		}
		for i, w := range actual.Wires {
			want := expected.Wires[i]
			if w.ID != want.ID || w.Backend != want.Backend || w.BaseSuffix != want.BaseSuffix || len(w.Requests) != len(want.Requests) {
				panic("Swift HTTP operation mismatch")
			}
			for j, r := range w.Requests {
				v := want.Requests[j]
				if r.Method != v.Method || r.Path != v.Path || r.Query != v.Query || r.Content != v.Content {
					panic("Swift HTTP URL/method mismatch " + w.Backend + "/" + w.ID)
				}
				var got, want interface{}
				check(json.Unmarshal(r.Body, &got))
				check(json.Unmarshal(v.Body, &want))
				if !reflect.DeepEqual(got, want) {
					panic("Swift HTTP body mismatch " + w.ID)
				}
			}
		}
		want := map[string]responseCase{}
		for _, r := range expected.Responses {
			if r.SwiftValid {
				want[r.ID] = r
			}
		}
		if len(actual.Responses) != len(want) {
			panic("incomplete response coverage")
		}
		for _, r := range actual.Responses {
			v, ok := want[r.ID]
			if !ok {
				panic("duplicate/unknown response")
			}
			var a, b interface{}
			d := json.NewDecoder(bytes.NewBufferString(r.Result))
			d.UseNumber()
			check(d.Decode(&a))
			d = json.NewDecoder(bytes.NewBufferString(v.Result))
			d.UseNumber()
			check(d.Decode(&b))
			if !reflect.DeepEqual(a, b) {
				panic("Swift HTTP response mismatch")
			}
			delete(want, r.ID)
		}
		fmt.Printf("Go checked %d actual Swift HTTP operations and %d results\n", len(actual.Wires), len(actual.Responses))
		return
	}
	panic("specify -output, -verify or -verify-swift")
}
