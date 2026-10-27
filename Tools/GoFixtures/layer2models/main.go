// Layer2 protocol vectors from actual pinned Go decoders and local RPC/REST
// calls. Reuses frozen transaction/crypto fixtures; never signs or uses a node.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"github.com/gorilla/websocket"
	"github.com/ontio/ontology-crypto/keypair"
	sdk "github.com/ontio/ontology-go-sdk"
	sc "github.com/ontio/ontology-go-sdk/common"
	"github.com/ontio/ontology-go-sdk/utils"
	"github.com/ontio/ontology/common"
	"github.com/ontio/ontology/core/types"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"
	"strings"
)

const revision = "7be3a87f67896f1f18a0c404107896d244d00f4a"

type wire struct {
	ID            string `json:"id"`
	Source        string `json:"source"`
	Hex           string `json:"hex"`
	GoAccepted    bool   `json:"goAccepted"`
	SwiftAccepted bool   `json:"swiftAccepted"`
	Projection    string `json:"projection"`
}
type storageKey struct {
	ID            string `json:"id"`
	Contract      string `json:"contract"`
	Key           string `json:"key"`
	Encoded       string `json:"encoded"`
	SwiftAccepted bool   `json:"swiftAccepted"`
}
type response struct {
	ID            string `json:"id"`
	Input         string `json:"input"`
	GoAccepted    bool   `json:"goAccepted"`
	SwiftAccepted bool   `json:"swiftAccepted"`
	Projection    string `json:"projection"`
}
type request struct {
	ID        string `json:"id"`
	Kind      string `json:"kind"`
	Operation string `json:"operation"`
	Wire      string `json:"wire"`
	Response  string `json:"response"`
}
type fixture struct {
	Revision    string       `json:"goSDKRevision"`
	Source      string       `json:"source"`
	SystemID    uint32       `json:"systemID"`
	Headers     []wire       `json:"headers"`
	Blocks      []wire       `json:"blocks"`
	StorageKeys []storageKey `json:"storageKeys"`
	Responses   []response   `json:"responses"`
	Requests    []request    `json:"requests"`
}

func must(e error) {
	if e != nil {
		panic(e)
	}
}
func js(v interface{}) string         { b, e := json.Marshal(v); must(e); return string(b) }
func hx(v []byte) string              { return hex.EncodeToString(v) }
func raw(v string) []byte             { b, e := hex.DecodeString(v); must(e); return b }
func load(path string, v interface{}) { b, e := os.ReadFile(path); must(e); must(json.Unmarshal(b, v)) }
func headerWire(h *utils.Layer2Header) []byte {
	s := common.NewZeroCopySink(nil)
	s.WriteUint32(h.Version)
	s.WriteHash(h.PrevBlockHash)
	s.WriteHash(h.TransactionsRoot)
	s.WriteHash(h.BlockRoot)
	s.WriteHash(h.StateRoot)
	s.WriteUint32(h.Timestamp)
	s.WriteUint32(h.Height)
	s.WriteUint64(h.ConsensusData)
	s.WriteVarBytes(h.ConsensusPayload)
	s.WriteAddress(h.NextBookkeeper)
	s.WriteVarUint(uint64(len(h.Bookkeepers)))
	for _, key := range h.Bookkeepers {
		s.WriteVarBytes(keypair.SerializePublicKey(key))
	}
	s.WriteVarUint(uint64(len(h.SigData)))
	for _, sig := range h.SigData {
		s.WriteVarBytes(sig)
	}
	return s.Bytes()
}
func headerProjection(h *utils.Layer2Header) string {
	keys := []string{}
	for _, key := range h.Bookkeepers {
		keys = append(keys, hx(keypair.SerializePublicKey(key)))
	}
	sigs := []string{}
	for _, sig := range h.SigData {
		sigs = append(sigs, hx(sig))
	}
	return js(map[string]interface{}{"Version": h.Version, "PrevBlockHash": h.PrevBlockHash.ToHexString(), "TransactionsRoot": h.TransactionsRoot.ToHexString(), "BlockRoot": h.BlockRoot.ToHexString(), "StateRoot": h.StateRoot.ToHexString(), "Timestamp": h.Timestamp, "Height": h.Height, "ConsensusData": h.ConsensusData, "ConsensusPayload": hx(h.ConsensusPayload), "NextBookkeeper": h.NextBookkeeper.ToHexString(), "Bookkeepers": keys, "SigData": sigs})
}
func blockProjection(b *utils.Layer2Block) string {
	txs := []string{}
	for _, tx := range b.Transactions {
		txs = append(txs, tx.Hash().ToHexString())
	}
	return js(map[string]interface{}{"header": json.RawMessage(headerProjection(b.Header)), "transactionHashes": txs})
}
func build() fixture {
	f := fixture{Revision: revision, SystemID: sc.LAYER2_SYSTEM_ID, Source: "Exported-derived actual Layer2Header/Block/response parsers and local Layer2ClientMgr RPC/REST calls. Block/query vectors are new; the original TestOntologySdk_VerifyLayer2StoreProof data is extracted separately by layer2proof. Frozen transaction-documents.json, ethereum-transactions.json and cryptography.json reused; new deterministic fields, malformed inputs and storage-key validation boundaries explicitly labeled. Header encoder is a reference adapter using Go ZeroCopySink: SDK exposes only a decoder. No wallet, new signatures or real node."}
	var crypto struct {
		Keys []struct {
			ID     string `json:"id"`
			Native bool   `json:"native"`
			Public string `json:"serializedPublicHex"`
		}
	}
	load("../../Tests/OntMigrationTests/Fixtures/cryptography.json", &crypto)
	keys := []keypair.PublicKey{}
	for _, k := range crypto.Keys {
		if k.Native {
			p, e := keypair.DeserializePublicKey(raw(k.Public))
			must(e)
			keys = append(keys, p)
		}
	}
	addHeader := func(source string, b []byte, strict bool) {
		h := new(utils.Layer2Header)
		s := common.NewZeroCopySource(b)
		e := h.Deserialization(s)
		accepted := e == nil
		projection := ""
		if accepted {
			projection = headerProjection(h)
		}
		f.Headers = append(f.Headers, wire{fmt.Sprint(len(f.Headers)), source, hx(b), accepted, accepted && strict, projection})
	}
	header := utils.Layer2Header{Version: 7, PrevBlockHash: common.Uint256{1, 2, 3}, BlockRoot: common.Uint256{4, 5}, StateRoot: common.Uint256{6, 7, 8}, Timestamp: 4294967295, Height: 9001, ConsensusData: 18446744073709551615, ConsensusPayload: []byte{0, 255, 1}, NextBookkeeper: common.Address{9, 8}, Bookkeepers: keys, SigData: [][]byte{{1, 2, 3}, {}}}
	for _, size := range []int{0, 1, 252, 253, 256} {
		h := header
		h.ConsensusPayload = bytes.Repeat([]byte{0xa5}, size)
		addHeader(fmt.Sprintf("new fixed full-fields header payload=%d", size), headerWire(&h), true)
	}
	for i, key := range keys {
		h := header
		h.Bookkeepers = []keypair.PublicKey{key}
		addHeader(fmt.Sprintf("native bookkeeper %d from cryptography.json", i), headerWire(&h), true)
	}
	empty := utils.Layer2Header{Height: 321}
	emptyWire := headerWire(&empty)
	addHeader("new zero-field header", emptyWire, true)
	for i := 0; i < len(emptyWire); i++ {
		addHeader(fmt.Sprintf("new header truncation at %d", i), emptyWire[:i], false)
	}
	addHeader("new header trailing byte", append(append([]byte{}, emptyWire...), 0), false)
	badKey := append([]byte{}, emptyWire[:169]...)
	badKey = append(badKey, 1, 1, 0, 0)
	addHeader("new invalid bookkeeper", badKey, false)
	var doc struct {
		Transactions []struct {
			ID     string `json:"id"`
			Native bool   `json:"native"`
			Hex    string `json:"normalizedHex"`
		}
	}
	load("../../Tests/OntMigrationTests/Fixtures/transaction-documents.json", &doc)
	txs := []*types.Transaction{}
	seen := map[common.Uint256]bool{}
	for _, r := range doc.Transactions {
		if r.Native {
			tx, e := types.TransactionFromRawBytes(raw(r.Hex))
			must(e)
			if !seen[tx.Hash()] {
				seen[tx.Hash()] = true
				txs = append(txs, tx)
			}
			if len(txs) == 3 {
				break
			}
		}
	}
	blockBytes := func(h utils.Layer2Header, transactions []*types.Transaction, correct bool) []byte {
		hashes := []common.Uint256{}
		for _, tx := range transactions {
			hashes = append(hashes, tx.Hash())
		}
		if correct {
			h.TransactionsRoot = common.ComputeMerkleRoot(hashes)
		}
		s := common.NewZeroCopySink(headerWire(&h))
		s.WriteUint32(uint32(len(transactions)))
		for _, tx := range transactions {
			s.WriteBytes(tx.ToArray())
		}
		return s.Bytes()
	}
	addBlock := func(source string, b []byte, strict bool) {
		block, e := utils.Layer2BlockFromRawBytes(b)
		ok := e == nil
		projection := ""
		if ok {
			projection = blockProjection(block)
		}
		f.Blocks = append(f.Blocks, wire{fmt.Sprint(len(f.Blocks)), source, hx(b), ok, ok && strict, projection})
	}
	for i := 0; i <= len(txs); i++ {
		addBlock(fmt.Sprintf("new Layer2 envelope; %d reused frozen standard transactions", i), blockBytes(header, txs[:i], true), true)
	}
	addBlock("new duplicate transaction", blockBytes(header, []*types.Transaction{txs[0], txs[0]}, true), false)
	h := header
	h.TransactionsRoot = common.Uint256{255}
	addBlock("new mismatched transaction root", blockBytes(h, txs, false), false)
	zeroBlock := blockBytes(empty, nil, true)
	for i := 0; i < len(zeroBlock); i++ {
		addBlock(fmt.Sprintf("new block truncation at %d", i), zeroBlock[:i], false)
	}
	addBlock("new block trailing byte", append(zeroBlock, 0), false)
	// Frozen Ethereum record with real recovered sender is inserted into Layer2.
	var ethereum struct {
		Records []map[string]interface{} `json:"records"`
	}
	load("../../Tests/OntMigrationTests/Fixtures/ethereum-transactions.json", &ethereum)
	for _, r := range ethereum.Records {
		hexValue, ok := r["transactionHex"].(string)
		accepted, _ := r["goValid"].(bool)
		if ok && accepted {
			tx, e := types.TransactionFromRawBytes(raw(hexValue))
			must(e)
			addBlock("reused frozen valid Ethereum transaction", blockBytes(header, []*types.Transaction{tx}, true), true)
			break
		}
	}
	layer := sdk.NewLayer2Sdk()
	for _, contract := range []string{"", "0000000000000000000000000000000000000000", "11223344556677889900aabbccddeeff00112233", "11223344556677889900AABBCCDDEEFF00112233", "zz", "01", "123"} {
		for _, key := range [][]byte{nil, {0, 255}, []byte("中文\x00key")} {
			value, e := layer.GetLayer2StoreKey(contract, key)
			must(e)
			strict := contract == "" || len(contract) == 40
			if _, e := hex.DecodeString(contract); e != nil {
				strict = false
			}
			f.StorageKeys = append(f.StorageKeys, storageKey{fmt.Sprint(len(f.StorageKeys)), contract, hx(key), hx(value), strict})
		}
	}
	responseInputs := []string{`{}`, `null`, `{"Type":"iavl","Value":"00ff","Proof":"deadbeef","Height":4294967295,"extension":{"n":9007199254740993}}`, `{"type":"other","value":"zz","proof":"","height":12}`, `{"Type":null,"Value":null,"Proof":null,"Height":null}`, `{"Height":-1}`, `{"Height":4294967296}`, `{"Height":1.0}`, `{"Height":"1"}`, `{"Type":1}`, `[]`, `{"Height":1,"height":2}`}
	for _, input := range responseInputs {
		r, e := utils.GetLayer2StoreProof([]byte(input))
		ok := e == nil
		projection := ""
		if ok {
			projection = js(r)
		}
		strict := ok && !strings.Contains(input, `"Height":1,"height":2`)
		f.Responses = append(f.Responses, response{fmt.Sprint(len(f.Responses)), input, ok, strict, projection})
	}
	for _, kind := range []string{"rpc", "rest", "ws"} {
		for _, op := range []string{"height", "hash", "proof"} {
			captured := ""
			result := js(hx(blockBytes(header, txs[:1], true)))
			if op == "proof" {
				result = `{"Type":"iavl","Value":"00ff","Proof":"","Height":9001}`
			}
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				w.Header().Set("Content-Type", "application/json")
				if kind == "ws" {
					conn, e := (&websocket.Upgrader{}).Upgrade(w, r, nil)
					if e != nil {
						return
					}
					defer conn.Close()
					for {
						var body map[string]interface{}
						if conn.ReadJSON(&body) != nil {
							return
						}
						id := body["Id"]
						action := body["Action"]
						body["Id"] = "fixture-id"
						captured = js(body)
						must(conn.WriteJSON(map[string]interface{}{"Id": id, "Action": action, "Error": 0, "Version": "1.0.0", "Desc": "SUCCESS", "Result": json.RawMessage(result)}))
					}
				}
				if kind == "rpc" {
					var body map[string]interface{}
					must(json.NewDecoder(r.Body).Decode(&body))
					body["id"] = "fixture-id"
					captured = js(body)
					fmt.Fprintf(w, `{"jsonrpc":"2.0","id":"1","result":%s,"error":0}`, result)
				} else {
					captured = r.Method + " " + r.URL.RequestURI()
					fmt.Fprintf(w, `{"Action":"capture","Result":%s,"Error":0,"Desc":"SUCCESS","Version":"1.0.0"}`, result)
				}
			}))
			s := sdk.NewLayer2Sdk()
			if kind == "rpc" {
				s.NewRpcClient().SetAddress(server.URL)
			} else if kind == "rest" {
				s.NewRestClient().SetAddress(server.URL)
			} else {
				must(s.NewWebSocketClient().Connect("ws" + strings.TrimPrefix(server.URL, "http")))
			}
			switch op {
			case "height":
				_, e := s.GetLayer2BlockByHeight(9001)
				must(e)
			case "hash":
				_, e := s.GetLayer2BlockByHash(strings.Repeat("01", 32))
				must(e)
			case "proof":
				_, e := s.GetLayer2StoreProof([]byte{0, 255})
				must(e)
			}
			if kind == "ws" {
				must(s.GetWebSocketClient().Close())
			}
			server.Close()
			f.Requests = append(f.Requests, request{fmt.Sprint(len(f.Requests)), kind, op, captured, result})
		}
	}
	return f
}
func main() {
	ready := flag.String("serve-ready", "", "serve owned loopback peer; write ready JSON")
	models := flag.String("models", "", "model fixture for loopback mode")
	proofs := flag.String("proofs", "", "proof fixture for loopback mode")
	out := flag.String("output", "", "explicit fixture output")
	verify := flag.String("verify", "", "compare frozen fixture")
	swift := flag.String("swift", "", "fresh Swift output")
	flag.Parse()
	if *ready != "" {
		serveLoopback(*ready, *models, *proofs)
		return
	}
	f := build()
	if *out != "" {
		b, e := json.MarshalIndent(f, "", "  ")
		must(e)
		must(os.WriteFile(*out, append(b, '\n'), 0644))
	}
	if *verify != "" {
		var old fixture
		load(*verify, &old)
		if !reflect.DeepEqual(f, old) {
			panic("Layer2 model fixture changed")
		}
	}
	if *swift != "" {
		var fresh struct {
			Headers     []freshResult `json:"headers"`
			Blocks      []freshResult `json:"blocks"`
			StorageKeys []freshResult `json:"storageKeys"`
			Responses   []freshResult `json:"responses"`
			Requests    []freshResult `json:"requests"`
		}
		load(*swift, &fresh)
		for _, pair := range []struct {
			old   []wire
			fresh []freshResult
		}{{f.Headers, fresh.Headers}, {f.Blocks, fresh.Blocks}} {
			if len(pair.old) != len(pair.fresh) {
				panic("missing Swift header/block decisions")
			}
			for i, r := range pair.old {
				o := pair.fresh[i]
				if o.ID != r.ID || o.Accepted != r.SwiftAccepted {
					panic("Swift decision " + r.Source)
				}
				if o.Accepted {
					if o.Encoded != r.Hex || !equalJSON(o.Projection, r.Projection) {
						panic("Swift wire/projection " + r.Source)
					}
				} else if o.Encoded != "" || o.Projection != "" {
					panic("rejected Swift wire")
				}
			}
		}
		if len(fresh.StorageKeys) != len(f.StorageKeys) || len(fresh.Responses) != len(f.Responses) || len(fresh.Requests) != len(f.Requests) {
			panic("missing Swift model/key/request results")
		}
		for i, r := range f.StorageKeys {
			o := fresh.StorageKeys[i]
			if o.ID != r.ID || o.Accepted != r.SwiftAccepted || (o.Accepted && o.Encoded != r.Encoded) {
				panic("Swift storage key " + r.ID)
			}
		}
		for i, r := range f.Responses {
			o := fresh.Responses[i]
			if o.ID != r.ID || o.Accepted != r.SwiftAccepted {
				panic("Swift response decision " + r.ID)
			}
			if o.Accepted && (!equalJSON(o.Projection, r.Projection) || !equalJSON(o.Encoded, r.Input)) {
				panic("Swift response fields/raw " + r.ID)
			}
		}
		for i, r := range f.Requests {
			o := fresh.Requests[i]
			if o.ID != r.ID || !o.Accepted {
				panic("Swift request decision")
			}
			if r.Kind == "rest" {
				if o.Encoded != r.Wire {
					panic("Swift REST wire")
				}
			} else if !equalJSON(o.Encoded, r.Wire) {
				panic("Swift RPC/WS wire")
			}
			expected := ""
			if r.Operation == "proof" {
				p, e := utils.GetLayer2StoreProof([]byte(r.Response))
				must(e)
				expected = js(p)
			} else {
				p, e := utils.GetLayer2Block([]byte(r.Response))
				must(e)
				expected = blockProjection(p)
			}
			if !equalJSON(o.Projection, expected) {
				panic("Swift decoded query " + r.ID)
			}
		}
	}
	fmt.Printf("Layer2 actual Go vectors verified: %d headers, %d blocks, %d storage keys, %d response models, %d local RPC/REST requests\n", len(f.Headers), len(f.Blocks), len(f.StorageKeys), len(f.Responses), len(f.Requests))
}

type freshResult struct {
	ID         string `json:"id"`
	Accepted   bool   `json:"accepted"`
	Encoded    string `json:"encoded"`
	Projection string `json:"projection"`
}

func equalJSON(a, b string) bool {
	var x, y interface{}
	d := json.NewDecoder(strings.NewReader(a))
	d.UseNumber()
	if d.Decode(&x) != nil {
		return false
	}
	d = json.NewDecoder(strings.NewReader(b))
	d.UseNumber()
	if d.Decode(&y) != nil {
		return false
	}
	return reflect.DeepEqual(x, y)
}
