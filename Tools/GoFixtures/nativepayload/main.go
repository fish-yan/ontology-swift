// Finite native-transfer and event vectors. No node access, signing or resampling.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"go/ast"
	"go/parser"
	"go/token"
	"math/big"
	"os"
	"reflect"
	"strconv"
	"strings"

	"github.com/ontio/ontology-crypto/signature"
	sdk "github.com/ontio/ontology-go-sdk"
	sc "github.com/ontio/ontology-go-sdk/common"
	"github.com/ontio/ontology/common"
	"github.com/ontio/ontology/core/payload"
	"github.com/ontio/ontology/core/program"
	"github.com/ontio/ontology/smartcontract/event"
)

type entry struct {
	From   string `json:"from"`
	To     string `json:"to"`
	Amount string `json:"amount"`
	Sender string `json:"sender,omitempty"`
}
type parsed struct {
	Method   string  `json:"method"`
	Contract string  `json:"contractWireHex"`
	Entries  []entry `json:"entries"`
}
type payloadRecord struct {
	ID               string  `json:"id"`
	Source           string  `json:"source"`
	Format           string  `json:"format"`
	Script           string  `json:"scriptHex"`
	Transaction      string  `json:"transactionHex"`
	TransactionValid bool    `json:"swiftTransactionValid"`
	SwiftValid       bool    `json:"swiftValid"`
	Version          byte    `json:"version"`
	Expected         parsed  `json:"expected"`
	GoResult         *parsed `json:"goResult,omitempty"`
	GoError          string  `json:"goError,omitempty"`
}
type eventRecord struct {
	ID         string          `json:"id"`
	Source     string          `json:"source"`
	Format     string          `json:"format"`
	States     json.RawMessage `json:"states"`
	SwiftValid bool            `json:"swiftValid"`
	Expected   *entry          `json:"expected,omitempty"`
	GoResult   *entry          `json:"goResult,omitempty"`
	GoError    string          `json:"goError,omitempty"`
}
type fixture struct {
	Revision string          `json:"goSDKRevision"`
	Records  []payloadRecord `json:"records"`
	Events   []eventRecord   `json:"events"`
}
type output struct {
	Records []struct {
		ID      string `json:"id"`
		Parsed  parsed `json:"parsed"`
		Version byte   `json:"version"`
	} `json:"records"`
	Events []struct {
		ID           string `json:"id"`
		EventJSONHex string `json:"eventJSONHex"`
		Parsed       entry  `json:"parsed"`
	} `json:"events"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func hx(b []byte) string  { return hex.EncodeToString(b) }
func raw(s string) []byte { b, e := hex.DecodeString(s); check(e); return b }
func num(s string) *big.Int {
	v, ok := new(big.Int).SetString(s, 10)
	if !ok {
		panic(s)
	}
	return v
}
func parse(code []byte, v2 bool) (result *parsed, err error) {
	defer func() {
		if p := recover(); p != nil {
			err = fmt.Errorf("Go panic: %v", p)
		}
	}()
	var m map[string]interface{}
	if v2 {
		m, err = sdk.ParsePayloadV2(code)
	} else {
		m, err = sdk.ParsePayload(code)
	}
	if err != nil {
		return nil, err
	}
	addr := m["contractAddress"].(common.Address)
	p := &parsed{Method: m["functionName"].(string), Contract: hx(addr[:]), Entries: []entry{}}
	switch value := m["param"].(type) {
	case []sc.StateInfo:
		for _, e := range value {
			p.Entries = append(p.Entries, entry{From: e.From, To: e.To, Amount: fmt.Sprint(e.Value)})
		}
	case []sc.StateInfoV2:
		for _, e := range value {
			p.Entries = append(p.Entries, entry{From: e.From, To: e.To, Amount: e.Value.String()})
		}
	case sc.TransferFromInfo:
		p.Entries = append(p.Entries, entry{value.From, value.To, fmt.Sprint(value.Value), value.Sender})
	case sc.TransferFromInfoV2:
		p.Entries = append(p.Entries, entry{value.From, value.To, value.Value.String(), value.Sender})
	default:
		panic("unknown Go result")
	}
	return p, nil
}
func originalScript() []byte {
	f, e := parser.ParseFile(token.NewFileSet(), "../../../ontology-go-sdk/ont_sdk_test.go", nil, 0)
	check(e)
	var text string
	for _, d := range f.Decls {
		fn, ok := d.(*ast.FuncDecl)
		if !ok || fn.Name.Name != "TestParsePayload" {
			continue
		}
		ast.Inspect(fn, func(n ast.Node) bool {
			a, ok := n.(*ast.AssignStmt)
			if !ok || len(a.Lhs) != 1 || len(a.Rhs) != 1 {
				return true
			}
			id, ok := a.Lhs[0].(*ast.Ident)
			if !ok || id.Name != "payloadHex" {
				return true
			}
			lit, ok := a.Rhs[0].(*ast.BasicLit)
			if ok {
				text, e = strconv.Unquote(lit.Value)
				check(e)
			}
			return true
		})
	}
	if text == "" {
		panic("original Go test missing")
	}
	return raw(text)
}
func originalTransferScripts() [][]byte {
	f, e := parser.ParseFile(token.NewFileSet(), "../../../ontology-go-sdk/ont_sdk_test.go", nil, 0)
	check(e)
	var scripts [][]byte
	for _, decl := range f.Decls {
		fn, ok := decl.(*ast.FuncDecl)
		if !ok || fn.Name.Name != "TestOntologySdk_TrabsferFrom" {
			continue
		}
		ast.Inspect(fn.Body, func(n ast.Node) bool {
			a, ok := n.(*ast.AssignStmt)
			if !ok || len(a.Lhs) != 1 || len(a.Rhs) != 1 {
				return true
			}
			id, ok := a.Lhs[0].(*ast.Ident)
			if !ok || id.Name != "payloadHex" {
				return true
			}
			lit, ok := a.Rhs[0].(*ast.BasicLit)
			if !ok {
				return true
			}
			text, e := strconv.Unquote(lit.Value)
			check(e)
			scripts = append(scripts, raw(text))
			return true
		})
	}
	if len(scripts) != 6 {
		panic("original transfer script literal inventory changed")
	}
	return scripts
}
func export() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a"}
	client := sdk.NewOntologySdk()
	address := func(key string) common.Address {
		a, e := sdk.NewAccountFromPrivateKey(raw(key), signature.SHA256withECDSA)
		check(e)
		return a.Address
	}
	from := address("75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb7cf")
	to := address("75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb8cf")
	sender := address("75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb9cf")
	add := func(id, source, method string, contract common.Address, version byte, amounts []string, valid bool) {
		delegated := strings.Contains(method, "From")
		v2 := strings.HasSuffix(method, "V2")
		entries := []entry{}
		var args []interface{}
		if delegated {
			amount := num(amounts[0])
			entries = append(entries, entry{from.ToBase58(), to.ToBase58(), amount.String(), sender.ToBase58()})
			if v2 {
				args = []interface{}{&sc.TransferFromStateV2{Sender: sender, TransferStateV2: sc.TransferStateV2{From: from, To: to, Value: amount}}}
			} else {
				args = []interface{}{&sc.TransferFrom{Sender: sender, TransferState: sc.TransferState{From: from, To: to, Value: amount.Uint64()}}}
			}
		} else if v2 {
			states := []*sc.TransferStateV2{}
			for _, text := range amounts {
				states = append(states, &sc.TransferStateV2{From: from, To: to, Value: num(text)})
			}
			args = []interface{}{states}
		} else {
			states := []*sc.TransferState{}
			for _, text := range amounts {
				states = append(states, &sc.TransferState{From: from, To: to, Value: num(text).Uint64()})
			}
			args = []interface{}{states}
		}
		if !delegated {
			for i := len(amounts) - 1; i >= 0; i-- {
				entries = append(entries, entry{From: from.ToBase58(), To: to.ToBase58(), Amount: amounts[i]})
			}
		}
		tx, e := client.Native.NewNativeInvokeTransaction(2500, 20000, version, contract, method, args)
		check(e)
		tx.Nonce = uint32(len(f.Records) + 1)
		immutable, e := tx.IntoImmutable()
		check(e)
		code := tx.Payload.(*payload.InvokeCode).Code
		format := "v1"
		if v2 {
			format = "v2"
		}
		r := payloadRecord{ID: id, Source: source, Format: format, Script: hx(code), Transaction: hx(immutable.Raw), SwiftValid: valid, Version: version, Expected: parsed{method, hx(contract[:]), entries}}
		r.GoResult, e = parse(code, v2)
		if e != nil {
			r.GoError = e.Error()
		}
		if r.GoResult != nil && valid && !reflect.DeepEqual(*r.GoResult, r.Expected) {
			panic("Go result differs: " + id)
		}
		f.Records = append(f.Records, r)
	}
	for _, method := range []string{"transfer", "transferFrom", "transferV2", "transferFromV2"} {
		for _, amount := range []string{"0", "1", "15", "16", "17", "127", "128", "255", "256", "1000000000", "18446744073709551615"} {
			add(method+"-"+amount, "derived fixed boundary using original ont_sdk_test.go account keys", method, sdk.ONT_CONTRACT_ADDRESS, 0, []string{amount}, true)
		}
	}
	add("original-TestOntologySdk_ParseNativeTxPayload-ong", "ont_sdk_test.go TestOntologySdk_ParseNativeTxPayload (keys and amount)", "transfer", sdk.ONG_CONTRACT_ADDRESS, 0, []string{"100000000"}, true)
	for i, item := range []struct{ method, amount string }{{"transferV2", "1111111111125"}, {"transferV2", "889100112999999025"}, {"transferFromV2", "1111111111125"}, {"transferFromV2", "100000000000000008"}} {
		add(fmt.Sprintf("v2-original-amount-%d", i), "ont_sdk_v2_test.go original fixed amounts; wallet/network parties replaced with published fixed test keys", item.method, sdk.ONG_CONTRACT_ADDRESS, 0, []string{item.amount}, true)
	}
	for _, method := range []string{"transfer", "transferFrom", "transferV2", "transferFromV2"} {
		for _, version := range []byte{15, 16, 255} {
			add(fmt.Sprintf("%s-version-%d", method, version), "derived: Go fixed-tail-offset boundary", method, sdk.ONT_CONTRACT_ADDRESS, version, []string{"17"}, true)
		}
	}
	for _, count := range []int{0, 2, 15, 16, 17} {
		amounts := []string{}
		for i := 0; i < count; i++ {
			amounts = append(amounts, fmt.Sprint(i+1))
		}
		add(fmt.Sprintf("multi-%d", count), "derived: array ordering/count boundary", "transfer", sdk.ONG_CONTRACT_ADDRESS, 0, amounts, true)
	}
	add("large-v2", "derived: amount wider than UInt64", "transferV2", sdk.ONT_CONTRACT_ADDRESS, 0, []string{"340282366920938463463374607431768211455"}, true)
	add("negative-v2", "derived: signed V2 literal", "transferV2", sdk.ONG_CONTRACT_ADDRESS, 0, []string{"-129"}, true)
	add("negative-one-v2", "derived: PUSHM1 signed V2 literal", "transferFromV2", sdk.ONG_CONTRACT_ADDRESS, 0, []string{"-1"}, true)
	custom := common.Address{}
	for i := range custom {
		custom[i] = byte(i + 1)
	}
	add("unknown-asset", "derived: recognized pattern for a non-ONT/ONG address", "transfer", custom, 0, []string{"20"}, true)
	code := originalScript()
	p, e := parse(code, false)
	check(e)
	tx := client.NewInvokeTransaction(2500, 20000, code)
	tx.Nonce = 999
	im, e := tx.IntoImmutable()
	check(e)
	f.Records = append(f.Records, payloadRecord{ID: "original-TestParsePayload", Source: "ont_sdk_test.go TestParsePayload original literal extracted by Go AST", Format: "v1", Script: hx(code), Transaction: hx(im.Raw), SwiftValid: true, Expected: *p, GoResult: p})
	// Raw original literals include intermediate Java SDK assignments that the
	// original function overwrites before its final assertion. Exercise each
	// independently here; do not call the original package init/wallet access.
	for index, script := range originalTransferScripts() {
		p, e := parse(script, false)
		r := payloadRecord{ID: fmt.Sprintf("original-TestOntologySdk_TrabsferFrom-%d", index), Source: "ont_sdk_test.go TestOntologySdk_TrabsferFrom raw payloadHex literal from AST; each literal independently exercised", Format: "v1", Script: hx(script), SwiftValid: e == nil, GoResult: p, Expected: parsed{Entries: []entry{}}}
		if e != nil {
			r.GoError = e.Error()
		} else {
			r.Expected = *p
		}
		f.Records = append(f.Records, r)
	}
	// Keep exact malformed scripts and actual Go behavior, not just synthetic rejection expectations.
	base := f.Records[9]
	mutate := func(id string, script []byte, swiftValid bool) {
		r := base
		r.ID = id
		r.Source = "derived malformed script; no VM evaluation"
		r.Script = hx(script)
		r.Transaction = ""
		r.SwiftValid = swiftValid
		r.GoError = ""
		var e error
		r.GoResult, e = parse(script, false)
		if e != nil {
			r.GoError = e.Error()
		}
		f.Records = append(f.Records, r)
	}
	b := raw(base.Script)
	changed := append([]byte{}, b...)
	changed[1] = 0x61
	mutate("wrong-struct-opcode", changed, false)
	changed = append([]byte{}, b...)
	changed[24] = 0x61
	mutate("wrong-append-opcode", changed, false)
	changed = append([]byte{}, b...)
	changed[len(changed)-24] = 0x61
	mutate("wrong-syscall", changed, false)
	changed = append([]byte{}, b...)
	index := bytes.Index(changed, []byte{0x6c, 0x51, 0xc1})
	if index < 0 {
		panic("array marker not found")
	}
	changed[index+1] = 0x52
	mutate("wrong-array-count", changed, false)
	// A valid NeoVM PUSHDATA1 alias, which Go confuses with a VarBytes length.
	changed = append([]byte{}, b[:3]...)
	changed = append(changed, 0x4c, 20)
	changed = append(changed, b[4:]...)
	mutate("nonminimal-address-push", changed, true)
	// A large V2 amount encoded under a V1 method gets silently truncated by Go.
	var bigCode []byte
	for _, r := range f.Records {
		if r.ID == "large-v2" {
			bigCode = raw(r.Script)
		}
	}
	if len(bigCode) == 0 {
		panic("large V2 fixture missing")
	}
	old := append([]byte{10}, []byte("transferV2")...)
	replacement := append([]byte{8}, []byte("transfer")...)
	mutate("v1-overflow-truncation", bytes.Replace(bigCode, old, replacement, 1), false)
	account, err := sdk.NewAccountFromPrivateKey(raw("75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb7cf"), signature.SHA256withECDSA)
	check(err)
	verifyProgram := program.ProgramFromPubKey(account.GetPublicKey())
	for _, item := range []struct {
		id             string
		invoke, verify []byte
		valid          bool
	}{
		{"witness-unverified-signature", []byte{1, 255}, verifyProgram, true},
		{"witness-empty-partial", nil, verifyProgram, true},
		{"witness-invalid-verification", []byte{1, 255}, []byte{1, 255, 0xac}, false},
		{"witness-invalid-invocation", []byte{0}, verifyProgram, false},
	} {
		r := base
		r.ID = item.id
		r.Source = "derived: Go parses witness layout without validating signature bytes"
		r.GoError = ""
		sink := common.NewZeroCopySink(raw(base.Transaction)[:len(raw(base.Transaction))-1])
		sink.WriteVarUint(1)
		sink.WriteVarBytes(item.invoke)
		sink.WriteVarBytes(item.verify)
		r.Transaction = hx(sink.Bytes())
		r.TransactionValid = item.valid
		_, err := sdk.ParseNativeTxPayload(sink.Bytes())
		if (err == nil) != item.valid {
			panic("Go witness layout expectation mismatch")
		}
		f.Records = append(f.Records, r)
	}
	for i := range f.Records {
		r := &f.Records[i]
		if !strings.HasPrefix(r.ID, "witness-") {
			r.TransactionValid = r.SwiftValid && r.Transaction != ""
		}
	}
	addEvent := func(id, format, source, states string, valid bool, amount string) {
		r := eventRecord{ID: id, Source: source, Format: format, States: json.RawMessage(states), SwiftValid: valid}
		dec := json.NewDecoder(strings.NewReader(states))
		dec.UseNumber()
		var fields interface{}
		check(dec.Decode(&fields))
		if valid {
			items := fields.([]interface{})
			r.Expected = &entry{From: items[1].(string), To: items[2].(string), Amount: amount}
		}
		if format == "v1" {
			// Go's V1 entry consumes a typed uint64 event rather than a JSON float.
			items, ok := fields.([]interface{})
			if ok && len(items) == 4 {
				if n, ok := items[3].(json.Number); ok {
					if v, e := strconv.ParseUint(string(n), 10, 64); e == nil {
						items[3] = v
					}
				}
			}
			result, e := client.ParseNativeTransferEvent(&event.NotifyEventInfo{States: fields})
			if e != nil {
				r.GoError = e.Error()
			} else {
				r.GoResult = &entry{From: result.From, To: result.To, Amount: fmt.Sprint(result.Amount)}
			}
		} else {
			result, e := client.ParseNativeTransferEventV2(&sc.NotifyEventInfo{States: fields})
			if e != nil {
				r.GoError = e.Error()
			} else {
				r.GoResult = &entry{From: result.From, To: result.To, Amount: result.Amount.String()}
			}
		}
		if r.GoResult != nil && valid && !reflect.DeepEqual(r.GoResult, r.Expected) {
			panic("Go event mismatch " + id)
		}
		f.Events = append(f.Events, r)
	}
	addEvent("original-TestNewOntologySdk", "v1", "ont_sdk_test.go TestNewOntologySdk original event", `["transfer","Abc3UVbyL1kxd9sK6N9hzAT2u91ftbpoXT","AFmseVrdL9f9oyCzZefL9tG6UbviEH9ugK",10000000]`, true, "10000000")
	for _, item := range []struct {
		id, format, states, amount string
		valid                      bool
	}{
		{"v1-max", "v1", `["transfer","from","to",18446744073709551615]`, "18446744073709551615", true},
		{"v1-overflow", "v1", `["transfer","from","to",18446744073709551616]`, "", false},
		{"v1-negative", "v1", `["transfer","from","to",-1]`, "", false},
		{"v2-four", "v2", `["transfer","from","to",1111111111125]`, "1111111111125", true},
		{"v2-fraction", "v2", `["transfer","from","to",10000000,8887776]`, "10000000008887776", true},
		{"v2-precision", "v2", `["transfer","from","to",9007199254740993,999999999]`, "9007199254740993999999999", true},
		{"v2-beyond-int64", "v2", `["transfer","from","to",18446744073709551615]`, "18446744073709551615", true},
		{"v2-negative", "v2", `["transfer","from","to",-2,-3]`, "-2000000003", true},
		{"v2-exponent", "v2", `["transfer","from","to",1e3]`, "", false},
		{"v2-fractional-token", "v2", `["transfer","from","to",1.2]`, "", false},
		{"string-amount", "v2", `["transfer","from","to","1"]`, "", false},
		{"wrong-function", "v2", `["transferV2","from","to",1]`, "", false},
		{"wrong-length", "v2", `["transfer","from","to"]`, "", false},
		{"wrong-party", "v2", `["transfer",1,"to",1]`, "", false},
		{"wrong-fraction", "v2", `["transfer","from","to",1,"2"]`, "", false},
		{"null", "v2", `null`, "", false},
	} {
		addEvent(item.id, item.format, "derived fixed notification boundary", item.states, item.valid, item.amount)
	}
	return f
}
func canonical(v interface{}) []byte { b, e := json.Marshal(v); check(e); return b }
func main() {
	destination := flag.String("output", "", "export deterministic fixture")
	verify := flag.String("verify", "", "verify fixture")
	swift := flag.String("verify-swift", "", "verify actual Swift parsed results")
	flag.Parse()
	modes := 0
	for _, mode := range []string{*destination, *verify, *swift} {
		if mode != "" {
			modes++
		}
	}
	if modes != 1 {
		panic("exactly one of -output, -verify or -verify-swift is required")
	}
	expected := export()
	if *destination != "" {
		b, e := json.MarshalIndent(expected, "", "  ")
		check(e)
		check(os.WriteFile(*destination, append(b, '\n'), 0644))
		return
	}
	if *verify != "" {
		b, e := os.ReadFile(*verify)
		check(e)
		var actual fixture
		check(json.Unmarshal(b, &actual))
		if !bytes.Equal(canonical(actual), canonical(expected)) {
			panic("Go fixture changed")
		}
		fmt.Printf("Go verified %d payload / %d event cases\n", len(expected.Records), len(expected.Events))
		return
	}
	if *swift != "" {
		b, e := os.ReadFile(*swift)
		check(e)
		var actual output
		check(json.Unmarshal(b, &actual))
		want := map[string]payloadRecord{}
		events := map[string]eventRecord{}
		for _, r := range expected.Records {
			if r.SwiftValid {
				want[r.ID] = r
			}
		}
		for _, r := range expected.Events {
			if r.SwiftValid {
				events[r.ID] = r
			}
		}
		if len(actual.Records) != len(want) || len(actual.Events) != len(events) {
			panic("incomplete Swift output")
		}
		for _, r := range actual.Records {
			v, ok := want[r.ID]
			if !ok || r.Version != v.Version || !reflect.DeepEqual(r.Parsed, v.Expected) {
				panic("Swift payload mismatch " + r.ID)
			}
			delete(want, r.ID)
		}
		for _, r := range actual.Events {
			v, ok := events[r.ID]
			if !ok || !reflect.DeepEqual(&r.Parsed, v.Expected) {
				panic("Swift event mismatch " + r.ID)
			}
			var decoded entry
			if v.Format == "v1" {
				var model sdk.TransferEvent
				check(json.Unmarshal(raw(r.EventJSONHex), &model))
				if model.FuncName != "transfer" {
					panic("event function mismatch")
				}
				decoded = entry{From: model.From, To: model.To, Amount: fmt.Sprint(model.Amount)}
			} else {
				var model sdk.TransferEventV2
				check(json.Unmarshal(raw(r.EventJSONHex), &model))
				if model.FuncName != "transfer" || model.Amount == nil {
					panic("event function/amount mismatch")
				}
				decoded = entry{From: model.From, To: model.To, Amount: model.Amount.String()}
			}
			if !reflect.DeepEqual(decoded, r.Parsed) {
				panic("Go event model roundtrip mismatch")
			}
			delete(events, r.ID)
		}
		fmt.Printf("Go checked actual Swift output: %d payloads / %d events\n", len(actual.Records), len(actual.Events))
		return
	}
	panic("specify -output, -verify or -verify-swift")
}
