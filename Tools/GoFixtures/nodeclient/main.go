// Exercises the pinned public ClientMgr against local httptest responses.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"

	sdk "github.com/ontio/ontology-go-sdk"
	"github.com/ontio/ontology-go-sdk/client"
	sdkcom "github.com/ontio/ontology-go-sdk/common"
	"github.com/ontio/ontology/core/payload"
	"github.com/ontio/ontology/core/types"
)

type record struct {
	ID         string `json:"id"`
	Family     string `json:"family"`
	Input      string `json:"inputJSON"`
	Valid      bool   `json:"valid"`
	SwiftValid bool   `json:"swiftValid"`
	Difference string `json:"difference,omitempty"`
	Summary    string `json:"summaryJSON,omitempty"`
}
type fixture struct {
	Revision    string   `json:"goSDKRevision"`
	Source      string   `json:"source"`
	Transaction string   `json:"transactionHex"`
	Records     []record `json:"records"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func js(v any) []byte         { b, e := json.Marshal(v); check(e); return b }
func read(path string, v any) { b, e := os.ReadFile(path); check(e); check(json.Unmarshal(b, v)) }
func evaluate(c *client.ClientMgr, family string, tx *types.Transaction) (any, error) {
	const hash = "0101010101010101010101010101010101010101010101010101010101010101"
	const address = "0101010101010101010101010101010101010101"
	switch family {
	case "version":
		return c.GetVersion()
	case "network":
		return c.GetNetworkId()
	case "height":
		return c.GetCurrentBlockHeight()
	case "best":
		v, e := c.GetCurrentBlockHash()
		return v.ToHexString(), e
	case "hash":
		v, e := c.GetBlockHash(7)
		return v.ToHexString(), e
	case "transactionHeight":
		return c.GetBlockHeightByTxHash(hash)
	case "blockInfo":
		v, e := c.GetBlockInfoByHeight(7)
		return json.RawMessage(v), e
	case "block", "blockByHash":
		var v *types.Block
		var e error
		if family == "block" {
			v, e = c.GetBlockByHeight(7)
		} else {
			v, e = c.GetBlockByHash(hash)
		}
		if e != nil {
			return nil, e
		}
		return v.Hash().ToHexString(), nil
	case "transaction":
		v, e := c.GetTransaction(hash)
		if e != nil {
			return nil, e
		}
		return v.Hash().ToHexString(), nil
	case "storage":
		v, e := c.GetStorage(address, []byte{1})
		return hex.EncodeToString(v), e
	case "contract":
		v, e := c.GetSmartContract(address)
		if e != nil || v == nil {
			return nil, e
		}
		return hex.EncodeToString(v.ToArray()), nil
	case "event":
		v, e := c.GetSmartContractEvent(hash)
		return v, e
	case "eventList":
		v, e := c.GetSmartContractEventByBlock(7)
		return v, e
	case "blockHashes":
		v, e := c.GetBlockTxHashesByHeight(7)
		if e != nil {
			return nil, e
		}
		hashes := []string{}
		for _, h := range v.Transactions {
			hashes = append(hashes, h.ToHexString())
		}
		return map[string]any{"Hash": v.Hash.ToHexString(), "Height": v.Height, "Transactions": hashes}, nil
	case "mempoolState":
		return c.GetMemPoolTxState(hash)
	case "mempoolCount":
		return c.GetMemPoolTxCount()
	case "merkleProof":
		return c.GetMerkleProof(hash)
	case "crossStatesProof":
		return c.GetCrossStatesProof(7, []byte{1})
	case "leaves":
		return c.GetCrossStatesLeafHashes(7)
	case "message":
		return c.GetCrossChainMsg(7)
	case "preExecute":
		v, e := c.PreExecTransaction(tx.IntoMutable())
		if e != nil {
			return nil, e
		}
		return map[string]any{"State": v.State, "Gas": v.Gas, "Result": resultSummary(v.Result)}, nil
	case "broadcast":
		wrapper := sdk.NewOntologySdk()
		wrapper.SetDefaultClient(c.GetRpcClient())
		v, e := wrapper.SendTransaction(tx.IntoMutable())
		return v.ToHexString(), e
	default:
		panic(family)
	}
}
func resultSummary(v *sdkcom.ResultItem) any {
	if v == nil {
		return nil
	}
	if values, e := v.ToArray(); e == nil {
		a := []any{}
		for _, item := range values {
			a = append(a, resultSummary(item))
		}
		return a
	}
	b, e := v.ToByteArray()
	var h any
	if e == nil {
		h = hex.EncodeToString(b)
	}
	boolean, e := v.ToBool()
	check(e)
	return map[string]any{"boolean": boolean, "bytes": h}
}
func normalize(v any) any {
	switch x := v.(type) {
	case map[string]any:
		for k, item := range x {
			if item == nil && (k == "Notify" || k == "TargetHashes" || k == "Hashes" || k == "State") {
				x[k] = []any{}
			} else {
				x[k] = normalize(item)
			}
		}
	case []any:
		for i, item := range x {
			x[i] = normalize(item)
		}
	}
	return v
}
func export() fixture {
	var core struct {
		ChainResults    []struct{ Family, JSON, Classification string }
		RawBlocks       []struct{ WireHex string }
		RawTransactions []struct{ WireHex string }
		PreExecutions   []struct{ JSON string }
	}
	read("../../Tests/OntMigrationTests/Fixtures/core.json", &core)
	var draft struct {
		Records []struct {
			Raw string `json:"transactionHex"`
		}
	}
	read("../../Tests/OntMigrationTests/Fixtures/transaction-draft.json", &draft)
	b, e := hex.DecodeString(draft.Records[0].Raw)
	check(e)
	tx, e := types.TransactionFromRawBytes(b)
	check(e)
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "derived public ClientMgr RPC calls against httptest; reuses frozen core.json and transaction-draft.json; added deterministic scalar/null/invalid boundaries; eventList float precision case remains covered by core fixture and is excluded here; no node/assets/signature sampling", Transaction: draft.Records[0].Raw}
	add := func(family, input string) {
		r := record{ID: fmt.Sprintf("%s/%d", family, len(f.Records)), Family: family, Input: input}
		server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
			var body struct{ ID string }
			check(json.NewDecoder(req.Body).Decode(&body))
			w.Header().Set("Content-Type", "application/json")
			w.Write(js(map[string]any{"id": body.ID, "error": 0, "result": json.RawMessage(input)}))
		}))
		c := &client.ClientMgr{}
		c.NewRpcClient().SetAddress(server.URL).SetHttpClient(server.Client())
		v, e := evaluate(c, family, tx)
		server.Close()
		r.Valid = e == nil
		r.SwiftValid = r.Valid
		if family == "height" && input == "null" {
			r.SwiftValid = false
			r.Difference = "Go block count null underflows to UInt32.max; Swift rejects missing count"
		}
		if r.Valid {
			r.Summary = string(js(normalize(decode(string(js(v))))))
			if family == "contract" && v != nil {
				var original string
				check(json.Unmarshal([]byte(input), &original))
				if original != v.(string) {
					r.SwiftValid = false
					r.Difference = "Go DeployCode ignores trailing data; Swift rejects noncanonical complete payload"
				}
			}
		}
		f.Records = append(f.Records, r)
	}
	for _, r := range core.ChainResults {
		if r.Family != "log" && r.Classification == "" {
			add(r.Family, r.JSON)
		}
	}
	for _, r := range core.RawBlocks {
		add("block", string(js(r.WireHex)))
		add("blockByHash", string(js(r.WireHex)))
	}
	for _, r := range core.RawTransactions {
		add("transaction", string(js(r.WireHex)))
		bytes, e := hex.DecodeString(r.WireHex)
		check(e)
		parsed, e := types.TransactionFromRawBytes(bytes)
		check(e)
		if deployment, ok := parsed.Payload.(*payload.DeployCode); ok {
			add("contract", string(js(hex.EncodeToString(deployment.ToArray()))))
		}
	}
	for _, r := range core.PreExecutions {
		add("preExecute", r.JSON)
	}
	for _, family := range []string{"version", "network", "height", "best", "hash", "transactionHeight", "storage", "contract", "leaves", "message"} {
		for _, input := range []string{"null", `true`, `-1`, `4294967295`, `4294967296`, `""`, `"00ff"`, `"0101010101010101010101010101010101010101010101010101010101010101"`} {
			add(family, input)
		}
	}
	add("blockInfo", `{"amount":18446744073709551615,"future":123456789012345678901234567890}`)
	add("leaves", `{"Height":4294967295,"Hashes":["arbitrary",null],"future":true}`)
	add("leaves", `{"height":7,"HASHES":[]}`)
	add("leaves", `{"Height":4294967296}`)
	add("leaves", `{"Height":7,"Haſheſ":["x"]}`)
	add("broadcast", string(js(tx.Hash().ToHexString())))
	return f
}
func decode(s string) any {
	var v any
	d := json.NewDecoder(bytes.NewBufferString(s))
	d.UseNumber()
	check(d.Decode(&v))
	return v
}
func main() {
	out := flag.String("output", "", "export fixture")
	verify := flag.String("verify", "", "verify frozen fixture")
	swift := flag.String("verify-swift", "", "compare actual Swift normalized results")
	flag.Parse()
	expected := export()
	switch {
	case *out != "":
		b, e := json.MarshalIndent(expected, "", "  ")
		check(e)
		check(os.WriteFile(*out, append(b, '\n'), 0644))
	case *verify != "":
		var actual fixture
		read(*verify, &actual)
		if !reflect.DeepEqual(actual, expected) {
			panic("node fixture changed")
		}
	case *swift != "":
		var actual []record
		read(*swift, &actual)
		if len(actual) != len(expected.Records) {
			panic("incomplete node coverage")
		}
		for i, r := range actual {
			w := expected.Records[i]
			if r.ID != w.ID || r.Valid != w.SwiftValid {
				panic("acceptance differs " + w.ID)
			}
			if r.Valid && !reflect.DeepEqual(decode(r.Summary), decode(w.Summary)) {
				panic("typed value differs " + w.ID + " got " + r.Summary + " want " + w.Summary)
			}
		}
	default:
		panic("specify output/verify/verify-swift")
	}
	fmt.Printf("Go checked %d typed node results\n", len(expected.Records))
}
