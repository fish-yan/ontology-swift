// Pinned SDK wire capture through a real local Gorilla WebSocket peer.
package main

import (
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"github.com/gorilla/websocket"
	client "github.com/ontio/ontology-go-sdk/client"
	sc "github.com/ontio/ontology-go-sdk/common"
	"github.com/ontio/ontology/core/types"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"
	"strings"
	"time"
)

type response struct {
	ID            string `json:"id"`
	Input         string `json:"inputJSON"`
	Accepted      bool   `json:"goAccepted"`
	SwiftAccepted bool   `json:"swiftAccepted"`
	Projection    string `json:"protocolJSON,omitempty"`
}
type wire struct {
	ID        string   `json:"id"`
	Operation string   `json:"operation"`
	Requests  []string `json:"requests"`
}
type status struct {
	ID         string   `json:"id"`
	Operation  string   `json:"operation"`
	Address    string   `json:"address"`
	Projection string   `json:"protocolJSON"`
	Filters    []string `json:"filters"`
	Has        bool     `json:"has"`
}
type fixture struct {
	Revision         string            `json:"goSDKRevision"`
	Source           string            `json:"source"`
	Constants        map[string]string `json:"constants"`
	Responses        []response        `json:"responses"`
	Wires            []wire            `json:"wires"`
	Statuses         []status          `json:"statuses"`
	Transaction      string            `json:"transactionHex"`
	RequestJSONError string            `json:"requestJSONError"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func js(v interface{}) []byte { b, e := json.Marshal(v); check(e); return b }
func build() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "actual SDK ClientMgr/WSClient requests against local httptest + Gorilla WebSocket, error sentinel prevents typed payload parsing. getCurrentBlockHash uses two actual frames. Transaction copied from frozen transaction-signing.json; no new signatures. WSResponse uses actual encoding/json and RawMessage; subscription value methods use actual WSSubscribeStatus, including byte-distinct Unicode strings. Added malformed/alias envelopes; no blockchain node. WSRequest channel is not JSON serializable: flat wire data is the Params map, not Go's internal struct.", Constants: map[string]string{}}
	// Keep exported constant names, including legacy typos, as source identifiers.
	values := map[string]interface{}{
		"WS_VERSION": client.WS_VERSION, "WS_ERROR_SUCCESS": client.WS_ERROR_SUCCESS, "WS_RECV_CHAN_SIZE": client.WS_RECV_CHAN_SIZE, "DEFAULT_REQ_TIMEOUT": int64(client.DEFAULT_REQ_TIMEOUT / time.Second), "DEFAULT_WS_HEARTBEAT_INTERVAL": client.DEFAULT_WS_HEARTBEAT_INTERVAL, "DEFAULT_WS_HEARTBEAT_TIMEOUT": client.DEFAULT_WS_HEARTBEAT_TIMEOUT,
		"WS_ACTION_HEARBEAT": client.WS_ACTION_HEARBEAT, "WS_ACTION_SUBSCRIBE": client.WS_ACTION_SUBSCRIBE, "WS_ACTION_GET_BLOCK_TX_HASH_BY_HEIGHT": client.WS_ACTION_GET_BLOCK_TX_HASH_BY_HEIGHT, "WS_ACTION_GET_BLOCK_BY_HEIGHT": client.WS_ACTION_GET_BLOCK_BY_HEIGHT, "WS_ACTION_GET_BLOCK_BY_HASH": client.WS_ACTION_GET_BLOCK_BY_HASH, "WS_ACTION_GET_BLOCK_HEIGHT": client.WS_ACTION_GET_BLOCK_HEIGHT, "WS_ACTION_GET_BLOCK_HASH": client.WS_ACTION_GET_BLOCK_HASH, "WS_ACTION_GET_TRANSACTION": client.WS_ACTION_GET_TRANSACTION, "WS_ACTION_SEND_TRANSACTION": client.WS_ACTION_SEND_TRANSACTION, "WS_ACTION_GET_STORAGE": client.WS_ACTION_GET_STORAGE, "WS_ACTION_GET_CONTRACT": client.WS_ACTION_GET_CONTRACT, "WS_ACTION_GET_SMARTCONTRACT_BY_HEIGHT": client.WS_ACTION_GET_SMARTCONTRACT_BY_HEIGHT, "WS_ACTION_GET_SMARTCONTRACT_BY_HASH": client.WS_ACTION_GET_SMARTCONTRACT_BY_HASH, "WS_ACTION_GET_BLOCK_HEIGHT_BY_TX_HASH": client.WS_ACTION_GET_BLOCK_HEIGHT_BY_TX_HASH, "WS_ACTION_GET_MERKLE_PROOF": client.WS_ACTION_GET_MERKLE_PROOF, "WS_ACTION_GET_GENERATE_BLOCK_TIME": client.WS_ACTION_GET_GENERATE_BLOCK_TIME, "WS_ACTION_GET_GAS_PRICE": client.WS_ACTION_GET_GAS_PRICE, "WS_ACTION_GET_MEM_POOL_TX_STATE": client.WS_ACTION_GET_MEM_POOL_TX_STATE, "WS_ACTION_GET_MEM_POOL_TX_COUNT": client.WS_ACTION_GET_MEM_POOL_TX_COUNT, "WS_ACTION_GET_VERSION": client.WS_ACTION_GET_VERSION, "WS_ACTION_GET_NETWORK_ID": client.WS_ACTION_GET_NETWORK_ID, "WS_ACTION_GET_STORE_PROOF": client.WS_ACTION_GET_STORE_PROOF,
		"WS_SUB_ACTION_RAW_BLOCK": client.WS_SUB_ACTION_RAW_BLOCK, "WS_SUB_ACTION_JSON_BLOCK": client.WS_SUB_ACTION_JSON_BLOCK, "WS_SUB_ACTION_BLOCK_TX_HASH": client.WS_SUB_ACTION_BLOCK_TX_HASH, "WS_SUB_ACTION_NOTIFY": client.WS_SUB_ACTION_NOTIFY, "WS_SUB_ACTION_LOG": client.WS_SUB_ACTION_LOG, "WS_SUB_CONTRACT_FILTER": client.WS_SUB_CONTRACT_FILTER, "WS_SUB_EVENT": client.WS_SUB_EVENT, "WS_SUB_JSON_BLOCK": client.WS_SUB_JSON_BLOCK, "WS_SUB_RAW_BLOCK": client.WS_SUB_RAW_BLOCK, "WS_SUB_BLOCK_TX_HASH": client.WS_SUB_BLOCK_TX_HASH,
		"WS_SUBSCRIBE_ACTION_BLOCK": sc.WS_SUBSCRIBE_ACTION_BLOCK, "WS_SUBSCRIBE_ACTION_EVENT_NOTIFY": sc.WS_SUBSCRIBE_ACTION_EVENT_NOTIFY, "WS_SUBSCRIBE_ACTION_EVENT_LOG": sc.WS_SUBSCRIBE_ACTION_EVENT_LOG, "WS_SUBSCRIBE_ACTION_BLOCK_TX_HASH": sc.WS_SUBSCRIBE_ACTION_BLOCK_TX_HASH}
	for k, v := range values {
		f.Constants[k] = fmt.Sprint(v)
	}
	_, e := json.Marshal(&client.WSRequest{})
	if e == nil {
		panic("Go internal request unexpectedly JSON encodable")
	}
	f.RequestJSONError = e.Error()
	inputs := []string{`null`, `{}`, `[]`, `1`, `"x"`, `{"Id":"7","Action":"getversion","Result":9007199254740993,"Error":0,"Desc":"SUCCESS","Version":"1.0.0","Future":[1,true]}`, `{"Id":null,"Action":null,"Result":null,"Error":null,"Desc":null,"Version":null}`, `{"id":"lower","action":"a","result":[null,{"n":1e100}],"error":-9223372036854775808,"desc":"你好\u0000","version":"future"}`, `{"Error":9223372036854775808}`, `{"Error":1.0}`, `{"Id":1}`, `{"Action":[]}`, `{"Desc":false}`, `{"Version":{}}`, `{"Result":{"n":123456789012345678901234567890,"s":"<>&"}}`, `{"Action":"Notify","Result":{"State":1,"Notify":[null]}}`, `{"Id":"7","Error":9,"Desc":"failure","Result":{"reason":"raw"}}`, `{"Id":"a","id":"b"}`, `{"Version":"a","Verſion":"b"}`}
	for i, s := range inputs {
		r := response{ID: fmt.Sprint(i), Input: s}
		var v client.WSResponse
		if json.Unmarshal([]byte(s), &v) == nil {
			r.Accepted = true
			r.Projection = string(js(v))
		}
		r.SwiftAccepted = r.Accepted && i < 17
		f.Responses = append(f.Responses, r)
	}
	st := &client.WSSubscribeStatus{}
	for i, step := range []struct{ op, address string }{{"none", ""}, {"add", "A"}, {"add", "A"}, {"add", "e\u0301"}, {"add", "é"}, {"remove", "A"}, {"remove", "missing"}, {"remove", "e\u0301"}, {"remove", "é"}, {"add", ""}} {
		switch step.op {
		case "add":
			st.AddContractFilter(step.address)
		case "remove":
			st.DelContractFilter(step.address)
		}
		filters := append([]string{}, st.GetContractFilter()...)
		f.Statuses = append(f.Statuses, status{fmt.Sprint(i), step.op, step.address, string(js(st)), filters, st.HasContractFilter(step.address)})
	}
	var txFixture struct {
		Records []struct {
			Hex string `json:"transactionHex"`
		}
	}
	b, e := os.ReadFile("../../Tests/OntMigrationTests/Fixtures/transaction-signing.json")
	check(e)
	check(json.Unmarshal(b, &txFixture))
	if len(txFixture.Records) == 0 {
		panic("no frozen transaction")
	}
	f.Transaction = txFixture.Records[0].Hex
	data, e := hex.DecodeString(f.Transaction)
	check(e)
	tx, e := types.TransactionFromRawBytes(data)
	check(e)
	for _, op := range []string{"version", "networkID", "height", "currentHash", "blockHeight", "blockHash", "blockInfo", "hash", "transaction", "transactionHeight", "blockTransactions", "storage", "contract", "events", "eventsInBlock", "proof", "mempoolState", "mempoolCount", "storeProof", "crossStates", "crossLeaves", "crossMessage", "broadcast", "preExecute", "subscribeBlock", "subscribeEvent", "subscribeHashes", "heartbeat"} {
		requests := make(chan json.RawMessage, 8)
		observed := make(chan struct{}, 1)
		upgrader := websocket.Upgrader{}
		server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			conn, e := upgrader.Upgrade(w, r, nil)
			if e != nil {
				return
			}
			defer conn.Close()
			for {
				_, data, e := conn.ReadMessage()
				if e != nil {
					return
				}
				requests <- append(json.RawMessage{}, data...)
				select {
				case observed <- struct{}{}:
				default:
				}
				var req struct {
					ID     string `json:"Id"`
					Action string
				}
				check(json.Unmarshal(data, &req))
				result := interface{}(nil)
				code := 9
				if op == "currentHash" && req.Action == client.WS_ACTION_GET_BLOCK_HEIGHT {
					result = 7
					code = 0
				}
				time.Sleep(time.Millisecond)
				_ = conn.WriteJSON(map[string]interface{}{"Id": req.ID, "Action": req.Action, "Result": result, "Error": code, "Desc": "capture", "Version": client.WS_VERSION})
				if op == "heartbeat" {
					return
				}
			}
		}))
		c := &client.ClientMgr{}
		ws := c.NewWebSocketClient()
		check(ws.Connect("ws" + strings.TrimPrefix(server.URL, "http")))
		c.SetDefaultClient(ws)
		switch op {
		case "heartbeat":
			ws.SetHeartbeatInterval(1)
			select {
			case <-observed:
			case <-time.After(5 * time.Second):
				panic("Go heartbeat was not sent")
			}
		case "version":
			c.GetVersion()
		case "networkID":
			c.GetNetworkId()
		case "height":
			c.GetCurrentBlockHeight()
		case "currentHash":
			c.GetCurrentBlockHash()
		case "blockHeight":
			c.GetBlockByHeight(7)
		case "blockHash":
			c.GetBlockByHash(strings.Repeat("00", 32))
		case "blockInfo":
			c.GetBlockInfoByHeight(7)
		case "hash":
			c.GetBlockHash(7)
		case "transaction":
			c.GetTransaction(strings.Repeat("00", 32))
		case "transactionHeight":
			c.GetBlockHeightByTxHash(strings.Repeat("00", 32))
		case "blockTransactions":
			c.GetBlockTxHashesByHeight(7)
		case "storage":
			c.GetStorage(strings.Repeat("00", 20), []byte{0, 255})
		case "contract":
			c.GetSmartContract(strings.Repeat("00", 20))
		case "events":
			c.GetSmartContractEvent(strings.Repeat("00", 32))
		case "eventsInBlock":
			c.GetSmartContractEventByBlock(7)
		case "proof":
			c.GetMerkleProof(strings.Repeat("00", 32))
		case "mempoolState":
			c.GetMemPoolTxState(strings.Repeat("00", 32))
		case "mempoolCount":
			c.GetMemPoolTxCount()
		case "storeProof":
			client.NewLayer2ClientMgr(c).GetLayer2StoreProof([]byte{0, 255})
		case "crossStates":
			c.GetCrossStatesProof(7, []byte{0, 255})
		case "crossLeaves":
			c.GetCrossStatesLeafHashes(7)
		case "crossMessage":
			c.GetCrossChainMsg(7)
		case "broadcast":
			c.SendTransaction(tx.IntoMutable())
		case "preExecute":
			c.PreExecTransaction(tx.IntoMutable())
		case "subscribeBlock":
			ws.SubscribeBlock()
		case "subscribeEvent":
			ws.SubscribeEvent()
		case "subscribeHashes":
			ws.SubscribeTxHash()
		}
		check(ws.Close())
		server.Close()
		close(requests)
		r := wire{ID: op, Operation: op, Requests: []string{}}
		for data := range requests {
			// The SDK generates random subscription IDs. Only correlation identifiers
			// are normalized; parameter values and their JSON types remain unchanged.
			var fields map[string]json.RawMessage
			check(json.Unmarshal(data, &fields))
			fields["Id"] = json.RawMessage(`"fixture-id"`)
			r.Requests = append(r.Requests, string(js(fields)))
		}
		f.Wires = append(f.Wires, r)
	}
	return f
}
func equal(a, b interface{}) bool { return reflect.DeepEqual(a, b) }

func sameJSON(a, b string) bool {
	parse := func(s string) interface{} {
		decoder := json.NewDecoder(strings.NewReader(s))
		decoder.UseNumber()
		var value interface{}
		check(decoder.Decode(&value))
		return value
	}
	return equal(parse(a), parse(b))
}

func verifySwift(modelsPath, wiresPath, fixturePath string) {
	var expected fixture
	data, e := os.ReadFile(fixturePath)
	check(e)
	check(json.Unmarshal(data, &expected))
	var models struct {
		Responses []struct {
			ID            string
			Accepted      bool
			ProtocolJSON  string
			RoundTripJSON string
		}
		Statuses []struct {
			ID           string
			ProtocolJSON string
			Filters      []string
			Has          bool
		}
	}
	data, e = os.ReadFile(modelsPath)
	check(e)
	check(json.Unmarshal(data, &models))
	if len(models.Responses) != len(expected.Responses) || len(models.Statuses) != len(expected.Statuses) {
		panic("missing Swift model records")
	}
	for i, got := range models.Responses {
		want := expected.Responses[i]
		if got.ID != want.ID || got.Accepted != want.SwiftAccepted {
			panic("Swift response classification: " + want.ID)
		}
		if !got.Accepted {
			continue
		}
		var roundTrip client.WSResponse
		check(json.Unmarshal([]byte(got.RoundTripJSON), &roundTrip))
		if !sameJSON(got.ProtocolJSON, want.Projection) || !sameJSON(string(js(roundTrip)), want.Projection) || !sameJSON(got.RoundTripJSON, want.Input) {
			panic("Swift response mismatch: " + want.ID)
		}
	}
	for i, got := range models.Statuses {
		want := expected.Statuses[i]
		var roundTrip client.WSSubscribeStatus
		check(json.Unmarshal([]byte(got.ProtocolJSON), &roundTrip))
		if got.ID != want.ID || !sameJSON(got.ProtocolJSON, want.Projection) || !equal(got.Filters, want.Filters) || got.Has != want.Has || !equal(roundTrip.GetContractFilter(), want.Filters) || roundTrip.HasContractFilter(want.Address) != want.Has {
			panic("Swift subscription state mismatch: " + want.ID)
		}
	}
	var wires []wire
	data, e = os.ReadFile(wiresPath)
	check(e)
	check(json.Unmarshal(data, &wires))
	if len(wires) != len(expected.Wires) {
		panic("missing Swift wire records")
	}
	for i, got := range wires {
		want := expected.Wires[i]
		if got.Operation != want.Operation || len(got.Requests) != len(want.Requests) {
			panic("Swift operation mismatch: " + want.Operation)
		}
		for j, request := range got.Requests {
			if !sameJSON(request, want.Requests[j]) {
				panic("Swift request mismatch: " + want.Operation)
			}
		}
	}
	fmt.Printf("Go reverse-verified %d Swift responses, %d subscription states and %d wire operations\n", len(models.Responses), len(models.Statuses), len(wires))
}

// This peer only listens on loopback and never submits anything to a node.
func serve(ready string) {
	listener, e := net.Listen("tcp", "127.0.0.1:0")
	check(e)
	defer listener.Close()
	mux := http.NewServeMux()
	mux.HandleFunc("/reject", func(w http.ResponseWriter, r *http.Request) { http.Error(w, "denied", http.StatusForbidden) })
	mux.HandleFunc("/redirect", func(w http.ResponseWriter, r *http.Request) { http.Redirect(w, r, "/ws", http.StatusFound) })
	mux.HandleFunc("/ws", func(w http.ResponseWriter, r *http.Request) {
		upgrader := websocket.Upgrader{}
		conn, e := upgrader.Upgrade(w, r, nil)
		if e != nil {
			return
		}
		defer conn.Close()
		conn.SetReadLimit(4 * 1024 * 1024)
		subscriptionCount := 0
		heartbeatCount := 0
		silent := false
		var subscription map[string]json.RawMessage
		for {
			_, data, e := conn.ReadMessage()
			if e != nil {
				return
			}
			var req map[string]json.RawMessage
			if json.Unmarshal(data, &req) != nil {
				return
			}
			var action string
			if json.Unmarshal(req["Action"], &action) != nil {
				return
			}
			if silent {
				continue
			}
			switch action {
			case "testMalformed":
				e = conn.WriteMessage(websocket.TextMessage, []byte("[]"))
			case "testClose":
				_ = conn.WriteMessage(websocket.CloseMessage, websocket.FormatCloseMessage(websocket.CloseNormalClosure, "test"))
				return
			default:
				result := json.RawMessage(`{"integer":9007199254740993}`)
				if action == client.WS_ACTION_HEARBEAT {
					heartbeatCount++
					result = json.RawMessage(`null`)
				}
				if action == "testMaintenanceState" {
					result = js(map[string]interface{}{"heartbeats": heartbeatCount, "subscriptionCount": subscriptionCount, "snapshot": subscription})
				}
				if action == client.WS_ACTION_SUBSCRIBE {
					subscriptionCount++
					subscription = make(map[string]json.RawMessage)
					for _, key := range []string{client.WS_SUB_CONTRACT_FILTER, client.WS_SUB_EVENT, client.WS_SUB_JSON_BLOCK, client.WS_SUB_RAW_BLOCK, client.WS_SUB_BLOCK_TX_HASH} {
						subscription[key] = req[key]
					}
					result = json.RawMessage(`null`)
				}
				if action == "testSubscriptionState" {
					result = js(map[string]interface{}{"count": subscriptionCount, "snapshot": subscription})
				}
				if action == "testLarge" {
					result = js(strings.Repeat("x", 8192))
				}
				e = conn.WriteJSON(map[string]interface{}{"Id": req["Id"], "Action": action, "Error": 0, "Result": result, "Version": client.WS_VERSION})
				if action == "testSilence" {
					silent = true
				}
				if e == nil && action == "testEmit" {
					e = conn.WriteMessage(websocket.TextMessage, req["Push"])
				}
			}
			if e != nil {
				return
			}
		}
	})
	check(os.WriteFile(ready, []byte("ws://"+listener.Addr().String()+"/ws"), 0600))
	check(http.Serve(listener, mux))
}

func main() {
	out := flag.String("output", "", "export")
	verify := flag.String("verify", "", "verify frozen")
	ready := flag.String("serve-ready", "", "serve a loopback test peer; write its URL here")
	models := flag.String("swift-models", "", "fresh Swift envelope/filter records")
	wires := flag.String("swift-wires", "", "fresh Swift request records")
	flag.Parse()
	if *ready != "" {
		serve(*ready)
		return
	}
	if *models != "" {
		verifySwift(*models, *wires, *verify)
		return
	}
	f := build()
	switch {
	case *out != "":
		b, e := json.MarshalIndent(f, "", "  ")
		check(e)
		check(os.WriteFile(*out, append(b, '\n'), 0644))
	case *verify != "":
		var old fixture
		b, e := os.ReadFile(*verify)
		check(e)
		check(json.Unmarshal(b, &old))
		if !equal(old, f) {
			panic("WebSocket fixture changed")
		}
	default:
		panic("specify output/verify")
	}
	fmt.Printf("Go checked %d constants, %d responses, %d filter states and %d wire operations\n", len(f.Constants), len(f.Responses), len(f.Statuses), len(f.Wires))
}
