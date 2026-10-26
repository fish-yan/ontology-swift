// Public Go HTTP protocol values and envelope JSON semantics; no network or signing.
package main

import (
	"bytes"
	"encoding/json"
	"flag"
	"fmt"
	"github.com/ontio/ontology-go-sdk/client"
	"os"
	"reflect"
)

type constant struct {
	Name  string `json:"goName"`
	Kind  string `json:"kind"`
	Swift string `json:"swiftCase"`
	Value string `json:"value"`
}
type record struct {
	ID            string `json:"id"`
	Kind          string `json:"kind"`
	Input         string `json:"inputJSON"`
	GoAccepted    bool   `json:"goAccepted"`
	SwiftAccepted bool   `json:"swiftAccepted"`
	Projection    string `json:"projectionJSON,omitempty"`
	DefaultGo     string `json:"defaultGoJSON,omitempty"`
}
type fixture struct {
	Revision  string     `json:"goSDKRevision"`
	Source    string     `json:"source"`
	Constants []constant `json:"constants"`
	Records   []record   `json:"records"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func js(v any) []byte      { b, e := json.Marshal(v); check(e); return b }
func read(p string, v any) { b, e := os.ReadFile(p); check(e); check(json.Unmarshal(b, v)) }
func model(kind string) any {
	switch kind {
	case "rpcRequest":
		return &client.JsonRpcRequest{}
	case "rpcResponse":
		return &client.JsonRpcResponse{}
	case "restRequest":
		return &client.RestfulReq{}
	case "restResponse":
		return &client.RestfulResp{}
	default:
		panic(kind)
	}
}
func export() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "actual client/define.go exported constants and standard encoding/json decoding/marshalling of public envelope structs; UseNumber projection explicitly avoids default Go interface{} float loss, defaultGoJSON retains original behavior; deterministic additional boundaries, no node or signing"}
	f.Constants = append(f.Constants, constant{"RPC_GET_VERSION", "rpc", "version", client.RPC_GET_VERSION})
	f.Constants = append(f.Constants, constant{"RPC_GET_TRANSACTION", "rpc", "transaction", client.RPC_GET_TRANSACTION})
	f.Constants = append(f.Constants, constant{"RPC_SEND_TRANSACTION", "rpc", "sendTransaction", client.RPC_SEND_TRANSACTION})
	f.Constants = append(f.Constants, constant{"RPC_GET_BLOCK", "rpc", "block", client.RPC_GET_BLOCK})
	f.Constants = append(f.Constants, constant{"RPC_GET_BLOCK_COUNT", "rpc", "blockCount", client.RPC_GET_BLOCK_COUNT})
	f.Constants = append(f.Constants, constant{"RPC_GET_BLOCK_HASH", "rpc", "blockHash", client.RPC_GET_BLOCK_HASH})
	f.Constants = append(f.Constants, constant{"RPC_GET_CURRENT_BLOCK_HASH", "rpc", "currentBlockHash", client.RPC_GET_CURRENT_BLOCK_HASH})
	f.Constants = append(f.Constants, constant{"RPC_GET_ONT_BALANCE", "rpc", "balance", client.RPC_GET_ONT_BALANCE})
	f.Constants = append(f.Constants, constant{"RPC_GET_SMART_CONTRACT_EVENT", "rpc", "smartContractEvent", client.RPC_GET_SMART_CONTRACT_EVENT})
	f.Constants = append(f.Constants, constant{"RPC_GET_STORAGE", "rpc", "storage", client.RPC_GET_STORAGE})
	f.Constants = append(f.Constants, constant{"RPC_GET_SMART_CONTRACT", "rpc", "smartContract", client.RPC_GET_SMART_CONTRACT})
	f.Constants = append(f.Constants, constant{"RPC_GET_GENERATE_BLOCK_TIME", "rpc", "generateBlockTime", client.RPC_GET_GENERATE_BLOCK_TIME})
	f.Constants = append(f.Constants, constant{"RPC_GET_MERKLE_PROOF", "rpc", "merkleProof", client.RPC_GET_MERKLE_PROOF})
	f.Constants = append(f.Constants, constant{"RPC_GET_CROSS_STATES_PROOF", "rpc", "crossStatesProof", client.RPC_GET_CROSS_STATES_PROOF})
	f.Constants = append(f.Constants, constant{"RPC_GET_CROSS_CHAIN_MSG", "rpc", "crossChainMessage", client.RPC_GET_CROSS_CHAIN_MSG})
	f.Constants = append(f.Constants, constant{"RPC_GET_NETWORK_ID", "rpc", "networkID", client.RPC_GET_NETWORK_ID})
	f.Constants = append(f.Constants, constant{"RPC_GET_MEM_POOL_TX_COUNT", "rpc", "mempoolTransactionCount", client.RPC_GET_MEM_POOL_TX_COUNT})
	f.Constants = append(f.Constants, constant{"RPC_GET_MEM_POOL_TX_STATE", "rpc", "mempoolTransactionState", client.RPC_GET_MEM_POOL_TX_STATE})
	f.Constants = append(f.Constants, constant{"RPC_GET_BLOCK_TX_HASH_BY_HEIGHT", "rpc", "blockTransactionsByHeight", client.RPC_GET_BLOCK_TX_HASH_BY_HEIGHT})
	f.Constants = append(f.Constants, constant{"RPC_GET_BLOCK_HEIGHT_BY_TX_HASH", "rpc", "blockHeightByTransaction", client.RPC_GET_BLOCK_HEIGHT_BY_TX_HASH})
	f.Constants = append(f.Constants, constant{"SEND_EMERGENCY_GOV_REQ", "rpc", "emergencyGovernance", client.SEND_EMERGENCY_GOV_REQ})
	f.Constants = append(f.Constants, constant{"GET_BLOCK_ROOT_WITH_NEW_TX_ROOT", "rpc", "blockRootWithNewTransactionRoot", client.GET_BLOCK_ROOT_WITH_NEW_TX_ROOT})
	f.Constants = append(f.Constants, constant{"RPC_STORE_PROOF", "rpc", "storeProof", client.RPC_STORE_PROOF})
	f.Constants = append(f.Constants, constant{"RPC_GET_CROSS_STATES_LEAF_HASHES", "rpc", "crossStatesLeafHashes", client.RPC_GET_CROSS_STATES_LEAF_HASHES})
	f.Constants = append(f.Constants, constant{"GET_GEN_BLK_TIME", "rest", "generateBlockTime", client.GET_GEN_BLK_TIME})
	f.Constants = append(f.Constants, constant{"GET_CONN_COUNT", "rest", "connectionCount", client.GET_CONN_COUNT})
	f.Constants = append(f.Constants, constant{"GET_BLK_TXS_BY_HEIGHT", "rest", "blockTransactionsByHeight", client.GET_BLK_TXS_BY_HEIGHT})
	f.Constants = append(f.Constants, constant{"GET_BLK_BY_HEIGHT", "rest", "blockByHeight", client.GET_BLK_BY_HEIGHT})
	f.Constants = append(f.Constants, constant{"GET_BLK_BY_HASH", "rest", "blockByHash", client.GET_BLK_BY_HASH})
	f.Constants = append(f.Constants, constant{"GET_BLK_HEIGHT", "rest", "blockHeight", client.GET_BLK_HEIGHT})
	f.Constants = append(f.Constants, constant{"GET_BLK_HASH", "rest", "blockHash", client.GET_BLK_HASH})
	f.Constants = append(f.Constants, constant{"GET_TX", "rest", "transaction", client.GET_TX})
	f.Constants = append(f.Constants, constant{"GET_STORAGE", "rest", "storage", client.GET_STORAGE})
	f.Constants = append(f.Constants, constant{"GET_BALANCE", "rest", "balance", client.GET_BALANCE})
	f.Constants = append(f.Constants, constant{"GET_CONTRACT_STATE", "rest", "contractState", client.GET_CONTRACT_STATE})
	f.Constants = append(f.Constants, constant{"GET_SMTCOCE_EVT_TXS", "rest", "eventsByBlockHeight", client.GET_SMTCOCE_EVT_TXS})
	f.Constants = append(f.Constants, constant{"GET_SMTCOCE_EVTS", "rest", "eventsByTransaction", client.GET_SMTCOCE_EVTS})
	f.Constants = append(f.Constants, constant{"GET_BLK_HGT_BY_TXHASH", "rest", "blockHeightByTransaction", client.GET_BLK_HGT_BY_TXHASH})
	f.Constants = append(f.Constants, constant{"GET_MERKLE_PROOF", "rest", "merkleProof", client.GET_MERKLE_PROOF})
	f.Constants = append(f.Constants, constant{"GET_GAS_PRICE", "rest", "gasPrice", client.GET_GAS_PRICE})
	f.Constants = append(f.Constants, constant{"GET_ALLOWANCE", "rest", "allowance", client.GET_ALLOWANCE})
	f.Constants = append(f.Constants, constant{"GET_UNBOUNDONG", "rest", "unboundONG", client.GET_UNBOUNDONG})
	f.Constants = append(f.Constants, constant{"GET_MEMPOOL_TXCOUNT", "rest", "mempoolTransactionCount", client.GET_MEMPOOL_TXCOUNT})
	f.Constants = append(f.Constants, constant{"GET_MEMPOOL_TXSTATE", "rest", "mempoolTransactionState", client.GET_MEMPOOL_TXSTATE})
	f.Constants = append(f.Constants, constant{"GET_VERSION", "rest", "version", client.GET_VERSION})
	f.Constants = append(f.Constants, constant{"GET_NETWORK_ID", "rest", "networkID", client.GET_NETWORK_ID})
	f.Constants = append(f.Constants, constant{"POST_RAW_TX", "rest", "submitTransaction", client.POST_RAW_TX})
	f.Constants = append(f.Constants, constant{"GET_STORE_PROOF", "rest", "storeProof", client.GET_STORE_PROOF})
	f.Constants = append(f.Constants, constant{"JSON_RPC_VERSION", "version", "rpcVersion", client.JSON_RPC_VERSION})
	f.Constants = append(f.Constants, constant{"REST_VERSION", "version", "restVersion", client.REST_VERSION})
	f.Constants = append(f.Constants, constant{"ACTION_SEND_RAW_TRANSACTION", "action", "sendTransaction", client.ACTION_SEND_RAW_TRANSACTION})
	add := func(kind, input string, strict bool) {
		r := record{ID: fmt.Sprintf("%s-%d", kind, len(f.Records)), Kind: kind, Input: input}
		value := model(kind)
		decoder := json.NewDecoder(bytes.NewBufferString(input))
		decoder.UseNumber()
		e := decoder.Decode(value)
		r.GoAccepted = e == nil
		r.SwiftAccepted = r.GoAccepted && !strict
		if r.GoAccepted {
			r.Projection = string(js(value))
			plain := model(kind)
			check(json.Unmarshal([]byte(input), plain))
			r.DefaultGo = string(js(plain))
		}
		f.Records = append(f.Records, r)
	}
	for _, kind := range []string{"rpcRequest", "rpcResponse", "restRequest", "restResponse"} {
		for _, input := range []string{`null`, `{}`, `[]`, `1`, `true`, `"x"`,
			`{"future":{"n":18446744073709551615},"Future":null}`,
			`{"id":null,"jsonrpc":null,"method":null,"params":null,"Action":null,"Version":null,"Type":null,"Data":null,"Error":null,"Desc":null,"Result":null}`,
			`{"id":"x","jsonrpc":"2.0","method":"custom","params":[],"Action":"custom","Version":"v","Type":-9223372036854775808,"Data":"ff","Error":-9223372036854775808,"Desc":"msg","Result":{"large":18446744073709551615,"fraction":1.234567890123456789}}`,
			`{"ID":"x","JSONRPC":"2.0","METHOD":"custom","PARAMſ":[1],"ACTION":"custom","VERSION":"v","TYPE":1,"DATA":"ff","ERROR":1,"DEſC":"fold","RESULT":true}`,
		} {
			add(kind, input, false)
		}
	}
	for _, input := range []string{`{"params":[]}`, `{"params":[null,true,"a",18446744073709551615,1.234567890123456789,{"future":123456789012345678901234567890}]}`, `{"params":{}}`, `{"id":3}`, `{"method":[]}`, `{"jsonrpc":true}`} {
		add("rpcRequest", input, false)
	}
	for _, kind := range []string{"rpcResponse", "restResponse"} {
		for _, input := range []string{`{"result":null}`, `{"result":[null,18446744073709551615]}`, `{"error":9223372036854775807}`, `{"error":9223372036854775808}`, `{"error":1.0}`, `{"desc":4}`, `{"error":{},"result":1}`, `{"desc":"fold","deſc":"ambiguous"}`} {
			add(kind, input, input == `{"desc":"fold","deſc":"ambiguous"}`)
		}
	}
	for _, input := range []string{`{"Type":9223372036854775807}`, `{"type":9223372036854775808}`, `{"Type":1e0}`, `{"Action":3}`, `{"Data":[]}`, `{"action":"a","Action":"b"}`} {
		add("restRequest", input, input == `{"action":"a","Action":"b"}`)
	}
	add("rpcRequest", `{"params":[],"PARAMſ":[1]}`, true)
	return f
}
func decode(s string) any {
	var v any
	d := json.NewDecoder(bytes.NewBufferString(s))
	d.UseNumber()
	check(d.Decode(&v))
	return v
}

type result struct {
	ID         string `json:"id"`
	Accepted   bool   `json:"accepted"`
	Projection string `json:"projectionJSON,omitempty"`
	RoundTrip  string `json:"roundTripJSON,omitempty"`
}
type output struct {
	Constants []constant `json:"constants"`
	Records   []result   `json:"records"`
}

func main() {
	out := flag.String("output", "", "export")
	verify := flag.String("verify", "", "verify frozen")
	swift := flag.String("verify-swift", "", "compare actual Swift outputs")
	flag.Parse()
	f := export()
	switch {
	case *out != "":
		b, e := json.MarshalIndent(f, "", "  ")
		check(e)
		check(os.WriteFile(*out, append(b, '\n'), 0644))
	case *verify != "":
		var a fixture
		read(*verify, &a)
		if !reflect.DeepEqual(a, f) {
			panic("HTTP protocol fixture changed")
		}
	case *swift != "":
		var a output
		read(*swift, &a)
		if !reflect.DeepEqual(a.Constants, f.Constants) || len(a.Records) != len(f.Records) {
			panic("incomplete HTTP protocol coverage")
		}
		for i, r := range a.Records {
			w := f.Records[i]
			if r.ID != w.ID || r.Accepted != w.SwiftAccepted {
				panic("envelope acceptance differs " + w.ID)
			}
			if r.Accepted && (!reflect.DeepEqual(decode(r.Projection), decode(w.Projection)) || !reflect.DeepEqual(decode(r.RoundTrip), decode(w.Input))) {
				panic("envelope values differ " + w.ID)
			}
		}
	default:
		panic("specify output/verify/verify-swift")
	}
	fmt.Printf("Go checked %d HTTP protocol constants and %d envelope records\n", len(f.Constants), len(f.Records))
}
