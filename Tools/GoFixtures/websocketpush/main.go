// Reuses frozen Go core tests and executes the same parsers as WSClient.onAction.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"reflect"

	client "github.com/ontio/ontology-go-sdk/client"
	sdkcom "github.com/ontio/ontology-go-sdk/common"
	"github.com/ontio/ontology-go-sdk/utils"
	"github.com/ontio/ontology/common"
)

type record struct {
	ID            string `json:"id"`
	Action        string `json:"action"`
	Payload       string `json:"payloadJSON"`
	Category      string `json:"category"`
	GoAccepted    bool   `json:"goAccepted"`
	SwiftAccepted bool   `json:"swiftAccepted"`
	Summary       string `json:"summaryJSON,omitempty"`
}
type fixture struct {
	Revision string   `json:"goSDKRevision"`
	Source   string   `json:"source"`
	Records  []record `json:"records"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func js(v interface{}) []byte { b, e := json.Marshal(v); check(e); return b }
func parse(action string, data []byte) (interface{}, error) {
	switch action {
	case client.WS_SUB_ACTION_NOTIFY:
		v, e := utils.GetSmartContractEvent(data)
		if e != nil {
			return nil, e
		}
		if v == nil {
			return nil, nil
		}
		notifications := []interface{}{}
		for _, n := range v.Notify {
			if n == nil {
				notifications = append(notifications, nil)
			} else {
				notifications = append(notifications, map[string]interface{}{"contract": n.ContractAddress, "states": n.States})
			}
		}
		return map[string]interface{}{"hash": v.TxHash, "state": v.State, "gas": v.GasConsumed, "notifications": notifications}, nil
	case client.WS_SUB_ACTION_LOG:
		v, e := utils.GetSmartContractEventLog(data)
		if e != nil {
			return nil, e
		}
		if v == nil {
			return nil, nil
		}
		return map[string]interface{}{"hash": v.TxHash, "contract": v.ContractAddress, "message": v.Message}, nil
	case client.WS_SUB_ACTION_BLOCK_TX_HASH:
		v, e := utils.GetBlockTxHashes(data)
		if e != nil {
			return nil, e
		}
		hashes := []string{}
		for _, h := range v.Transactions {
			hashes = append(hashes, h.ToHexString())
		}
		return map[string]interface{}{"hash": v.Hash.ToHexString(), "height": v.Height, "transactions": hashes}, nil
	case client.WS_SUB_ACTION_RAW_BLOCK:
		v, e := utils.GetBlock(data)
		if e != nil {
			return nil, e
		}
		return map[string]interface{}{"hash": v.Hash().ToHexString(), "height": v.Header.Height, "transactionCount": len(v.Transactions), "wireHex": hex.EncodeToString(common.SerializeToBytes(v))}, nil
	}
	return nil, fmt.Errorf("Go WSClient does not dispatch this action")
}
func build() fixture {
	var core struct {
		ChainResults []struct {
			Family string
			JSON   string
		}
		RawBlocks []struct{ WireHex string }
	}
	data, e := os.ReadFile("../../Tests/OntMigrationTests/Fixtures/core.json")
	check(e)
	check(json.Unmarshal(data, &core))
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "core.json frozen Go test data reused; same actual utils.GetBlock/GetBlockTxHashes/GetSmartContractEvent/GetSmartContractEventLog parsers called by WSClient.onAction. Explicit json-block extension fixes Go missing dispatch. Typed field summaries use lossless json.Number; no node or signatures."}
	add := func(action, category, payload string) {
		r := record{ID: fmt.Sprint(len(f.Records)), Action: action, Category: category, Payload: payload}
		summary, e := parse(action, []byte(payload))
		if e == nil {
			r.GoAccepted = true
			r.SwiftAccepted = true
			r.Summary = string(js(summary))
		}
		f.Records = append(f.Records, r)
	}
	for _, v := range core.ChainResults {
		switch v.Family {
		case "event":
			add(client.WS_SUB_ACTION_NOTIFY, sdkcom.WS_SUBSCRIBE_ACTION_EVENT_NOTIFY, v.JSON)
		case "log":
			add(client.WS_SUB_ACTION_LOG, sdkcom.WS_SUBSCRIBE_ACTION_EVENT_LOG, v.JSON)
		case "blockHashes":
			add(client.WS_SUB_ACTION_BLOCK_TX_HASH, sdkcom.WS_SUBSCRIBE_ACTION_BLOCK_TX_HASH, v.JSON)
		}
	}
	add(client.WS_SUB_ACTION_RAW_BLOCK, sdkcom.WS_SUBSCRIBE_ACTION_BLOCK, string(js(core.RawBlocks[0].WireHex)))
	for _, payload := range []string{`null`, `"ff"`, `"00"`, `{}`, `"zz"`} {
		add(client.WS_SUB_ACTION_RAW_BLOCK, sdkcom.WS_SUBSCRIBE_ACTION_BLOCK, payload)
	}
	add(client.WS_SUB_ACTION_JSON_BLOCK, sdkcom.WS_SUBSCRIBE_ACTION_BLOCK, `{"Hash":"metadata","Height":7,"future":9007199254740993}`)
	last := &f.Records[len(f.Records)-1]
	last.SwiftAccepted = true
	last.Summary = last.Payload
	return f
}
func sameJSON(a, b string) bool {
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
	swift := flag.String("swift", "", "fresh Swift records")
	flag.Parse()
	f := build()
	if *out != "" {
		check(os.WriteFile(*out, append(js(f), '\n'), 0644))
		fmt.Printf("Exported %d Go push vectors\n", len(f.Records))
		return
	}
	data, e := os.ReadFile(*verify)
	check(e)
	var old fixture
	check(json.Unmarshal(data, &old))
	if !reflect.DeepEqual(old, f) {
		panic("push fixture changed")
	}
	if *swift != "" {
		var records []struct {
			ID            string
			Accepted      bool
			SummaryJSON   string
			RoundTripJSON string
		}
		data, e = os.ReadFile(*swift)
		check(e)
		check(json.Unmarshal(data, &records))
		if len(records) != len(f.Records) {
			panic("missing Swift push records")
		}
		for i, r := range records {
			want := f.Records[i]
			if r.ID != want.ID || r.Accepted != want.SwiftAccepted {
				panic("Swift push acceptance: " + want.ID)
			}
			if !r.Accepted {
				continue
			}
			if !sameJSON(r.SummaryJSON, want.Summary) || !sameJSON(r.RoundTripJSON, want.Payload) {
				panic("Swift push summary: " + want.ID)
			}
			if want.GoAccepted {
				summary, e := parse(want.Action, []byte(r.RoundTripJSON))
				check(e)
				if !sameJSON(string(js(summary)), r.SummaryJSON) {
					panic("Swift push reverse parse: " + want.ID)
				}
			}
		}
		fmt.Printf("Go reverse-verified %d fresh Swift push results\n", len(records))
	}
	fmt.Printf("Go checked %d frozen push vectors\n", len(f.Records))
}
