// OEP4 protocol constructors and public query/event helpers, without signing or nodes.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"github.com/ontio/ontology-crypto/keypair"
	cryptoSig "github.com/ontio/ontology-crypto/signature"
	sdk "github.com/ontio/ontology-go-sdk"
	"github.com/ontio/ontology-go-sdk/oep4"
	"github.com/ontio/ontology/common"
	"github.com/ontio/ontology/core/types"
	"github.com/ontio/ontology/core/validation"
	"go/ast"
	"go/parser"
	"go/token"
	"math/big"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"
	"strconv"
)

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func raw(s string) []byte  { b, e := hex.DecodeString(s); check(e); return b }
func hx(b []byte) string   { return hex.EncodeToString(b) }
func js(v any) []byte      { b, e := json.Marshal(v); check(e); return b }
func read(p string, v any) { b, e := os.ReadFile(p); check(e); check(json.Unmarshal(b, v)) }
func unsigned(tx *types.MutableTransaction) string {
	v, e := tx.IntoImmutable()
	check(e)
	return hx(v.Raw[:len(v.Raw)-1])
}
func originalContract() string {
	f, e := parser.ParseFile(token.NewFileSet(), "../../../ontology-go-sdk/oep4/oep4_test.go", nil, 0)
	check(e)
	result := ""
	ast.Inspect(f, func(n ast.Node) bool {
		spec, ok := n.(*ast.ValueSpec)
		if !ok {
			return true
		}
		for i, name := range spec.Names {
			if name.Name == "scriptHash" && i < len(spec.Values) {
				literal, ok := spec.Values[i].(*ast.BasicLit)
				if ok {
					result, e = strconv.Unquote(literal.Value)
					check(e)
				}
			}
		}
		return true
	})
	if result == "" {
		panic("original scriptHash absent")
	}
	return result
}
func methodOf(name string) string {
	f, e := parser.ParseFile(token.NewFileSet(), "../../../ontology-go-sdk/oep4/oep4.go", nil, 0)
	check(e)
	result := ""
	for _, decl := range f.Decls {
		fn, ok := decl.(*ast.FuncDecl)
		if !ok || fn.Name.Name != name {
			continue
		}
		ast.Inspect(fn.Body, func(n ast.Node) bool {
			call, ok := n.(*ast.CallExpr)
			if !ok {
				return true
			}
			selector, ok := call.Fun.(*ast.SelectorExpr)
			if !ok {
				return true
			}
			switch selector.Sel.Name {
			case "NewNeoVMInvokeTransaction", "InvokeNeoVMContract", "PreExecInvokeNeoVMContract":
			default:
				return true
			}
			values, ok := call.Args[len(call.Args)-1].(*ast.CompositeLit)
			if !ok || len(values.Elts) == 0 {
				return true
			}
			s, ok := values.Elts[0].(*ast.BasicLit)
			if ok {
				result, e = strconv.Unquote(s.Value)
				check(e)
			}
			return true
		})
	}
	if result == "" {
		panic("method absent " + name)
	}
	return result
}

type transaction struct {
	ID             string `json:"id"`
	Operation      string `json:"operation"`
	Amount         string `json:"amount"`
	Payer          bool   `json:"payer"`
	Members        int    `json:"members"`
	Threshold      int    `json:"threshold"`
	Nonce          uint32 `json:"nonce"`
	Unsigned       string `json:"unsignedHex"`
	SignedUnsigned string `json:"signedUnsignedHex"`
	Hash           string `json:"hashHex"`
	GoOriginal     string `json:"goOriginalUnsignedHex,omitempty"`
}
type query struct {
	ID            string `json:"id"`
	Operation     string `json:"operation"`
	Response      string `json:"responseJSON"`
	Unsigned      string `json:"unsignedHex"`
	GoAccepted    bool   `json:"goAccepted"`
	GoPanics      bool   `json:"goPanics"`
	SwiftAccepted bool   `json:"swiftAccepted"`
	Value         string `json:"value"`
}
type eventSummary struct {
	Name        string `json:"nameHex"`
	From        string `json:"fromHex"`
	To          string `json:"toHex"`
	Amount      string `json:"amount"`
	Description string `json:"description"`
}

func summary(values []*oep4.Oep4TransferEvent) []eventSummary {
	r := []eventSummary{}
	for _, v := range values {
		// JSON descriptions are display strings; retain the original name separately as hex.
		// Round-trip here so invalid UTF-8 normalization also applies during frozen comparison.
		var description string
		check(json.Unmarshal(js(v.String()), &description))
		r = append(r, eventSummary{hx([]byte(v.Name)), v.From.ToHexString(), v.To.ToHexString(), v.Amount.String(), description})
	}
	return r
}

type events struct {
	ID         string         `json:"id"`
	Block      bool           `json:"block"`
	Response   string         `json:"responseJSON"`
	GoAccepted bool           `json:"goAccepted"`
	GoPanics   bool           `json:"goPanics"`
	GoValues   []eventSummary `json:"goValues"`
	Expected   []eventSummary `json:"expected"`
}
type fixture struct {
	Revision     string        `json:"goSDKRevision"`
	Source       string        `json:"source"`
	Contract     string        `json:"contractHex"`
	Keys         []string      `json:"publishedTestKeys"`
	Transactions []transaction `json:"transactions"`
	Queries      []query       `json:"queries"`
	Events       []events      `json:"events"`
}

func queryValue(c *oep4.Oep4, op string, owner common.Address) (value string, accepted, panics bool) {
	defer func() {
		if recover() != nil {
			panics = true
			accepted = false
		}
	}()
	var err error
	switch op {
	case "name":
		v, e := c.Name()
		value = hx([]byte(v))
		err = e
	case "symbol":
		v, e := c.Symbol()
		value = hx([]byte(v))
		err = e
	case "decimals":
		v, e := c.Decimals()
		err = e
		if e == nil {
			value = v.String()
		}
	case "totalSupply":
		v, e := c.TotalSupply()
		err = e
		if e == nil {
			value = v.String()
		}
	case "balanceOf":
		v, e := c.BalanceOf(owner)
		err = e
		if e == nil {
			value = v.String()
		}
	}
	return value, err == nil, false
}
func eventValue(c *oep4.Oep4, block bool) (values []eventSummary, accepted, panics bool) {
	values = []eventSummary{}
	defer func() {
		if recover() != nil {
			panics = true
			accepted = false
		}
	}()
	var v []*oep4.Oep4TransferEvent
	var e error
	if block {
		v, e = c.FetchBlockTransferEvent(7)
	} else {
		v, e = c.FetchTxTransferEvent(common.UINT256_EMPTY.ToHexString())
	}
	if e != nil {
		return values, false, false
	}
	return summary(v), true, false
}
func serverFor(c *sdk.OntologySdk, response string, capture func(*types.MutableTransaction)) *httptest.Server {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			ID     string
			Method string
			Params []json.RawMessage
		}
		check(json.NewDecoder(r.Body).Decode(&body))
		if capture != nil {
			if body.Method != "sendrawtransaction" || len(body.Params) != 2 || string(body.Params[1]) != "1" {
				panic("wrong pre-execution")
			}
			var text string
			check(json.Unmarshal(body.Params[0], &text))
			v, e := types.TransactionFromRawBytes(raw(text))
			check(e)
			tx := v.IntoMutable()
			tx.Nonce = 77
			capture(tx)
		}
		fmt.Fprintf(w, `{"id":%q,"error":0,"result":%s}`, body.ID, response)
	}))
	c.NewRpcClient().SetAddress(server.URL).SetHttpClient(server.Client())
	return server
}
func export() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "TestOep4 original contract, amount 1000 and fees 2500/500000; published test keys and response boundaries reused from native-contracts.json; AST extracts actual OEP4 wrapper method names, underlying public NeoVM constructors provide unsigned oracle; public query/event calls use httptest; no successful signing convenience call, signature resampling or node access", Contract: originalContract()}
	contract, e := common.AddressFromHexString(f.Contract)
	check(e)
	var native struct {
		Keys    []string `json:"publishedTestKeys"`
		Queries []struct {
			Case     string `json:"case"`
			Response string `json:"responseJSON"`
		} `json:"queries"`
	}
	read("../../Tests/OntMigrationTests/Fixtures/native-contracts.json", &native)
	f.Keys = native.Keys
	accounts := []*sdk.Account{}
	for _, key := range f.Keys {
		a, e := sdk.NewAccountFromPrivateKey(raw(key), cryptoSig.SHA256withECDSA)
		check(e)
		accounts = append(accounts, a)
	}
	payer, owner, to := accounts[0].Address, accounts[1].Address, accounts[2].Address
	c := sdk.NewOntologySdk()
	for _, op := range []string{"Transfer", "Approve", "TransferFrom", "TransferMulti", "MultiSignTransfer", "MultiSignApprove", "MultiSignTransferFrom"} {
		for _, text := range []string{"1000", "-1", new(big.Int).Lsh(big.NewInt(1), 200).String()} {
			amount, ok := new(big.Int).SetString(text, 10)
			if !ok {
				panic("amount")
			}
			variants := 2
			if op == "TransferMulti" {
				variants = 1
			}
			for variant := 0; variant < variants; variant++ {
				r := transaction{ID: fmt.Sprintf("%s-%d-%d", op, len(f.Transactions), variant), Operation: op, Amount: text, Payer: variant == 1, Nonce: uint32(len(f.Transactions) + 1)}
				name := methodOf(op)
				var params []any
				signers := []common.Address{owner}
				if r.Payer {
					signers = []common.Address{payer, owner}
				}
				switch op {
				case "Transfer":
					params = []any{owner, to, amount}
				case "Approve":
					params = []any{owner, to, amount}
				case "TransferFrom":
					params = []any{owner, payer, to, amount}
				case "TransferMulti":
					params = []any{[]*oep4.State{{From: payer, To: to, Amount: amount}, {From: owner, To: payer, Amount: big.NewInt(1)}}}
					signers = []common.Address{payer, owner}
				default:
					r.Payer = false
					r.Members = 2 + variant
					r.Threshold = 2
					if variant == 1 {
						r.Threshold = 1
					}
					keys := []keypair.PublicKey{accounts[1].PublicKey, accounts[0].PublicKey}
					if r.Members == 3 {
						keys = append(keys, accounts[2].PublicKey)
					}
					group, e := types.AddressFromMultiPubKeys(keys, r.Threshold)
					check(e)
					signers = []common.Address{group}
					if op == "MultiSignTransferFrom" {
						params = []any{group, payer, to, amount}
					} else {
						params = []any{group, to, amount}
					}
				}
				if op == "MultiSignTransferFrom" {
					tx, e := c.NeoVM.NewNeoVMInvokeTransaction(2500, 500000, contract, []any{name, params})
					check(e)
					tx.Nonce = r.Nonce
					r.GoOriginal = unsigned(tx)
					if name != "approve" {
						panic("Go bug changed")
					}
					name = "transferFrom"
				}
				tx, e := c.NeoVM.NewNeoVMInvokeTransaction(2500, 500000, contract, []any{name, params})
				check(e)
				tx.Nonce = r.Nonce
				r.Unsigned = unsigned(tx)
				check(c.SetSignerAddresses(tx, signers...))
				r.SignedUnsigned = unsigned(tx)
				v, e := tx.IntoImmutable()
				check(e)
				r.Hash = v.Hash().ToHexString()
				f.Transactions = append(f.Transactions, r)
			}
		}
	}
	for _, op := range []string{"name", "symbol", "decimals", "totalSupply", "balanceOf"} {
		for _, spec := range native.Queries[:11] {
			r := query{ID: op + "-" + spec.Case, Operation: op, Response: spec.Response}
			var captured *types.MutableTransaction
			server := serverFor(c, r.Response, func(v *types.MutableTransaction) { captured = v })
			r.Value, r.GoAccepted, r.GoPanics = queryValue(oep4.NewOep4(contract, c), op, owner)
			server.Close()
			if captured == nil {
				panic("missing query")
			}
			r.Unsigned = unsigned(captured)
			r.SwiftAccepted = r.GoAccepted && spec.Case != "fault"
			f.Queries = append(f.Queries, r)
		}
	}
	addEvent := func(id string, block bool, response any, wanted []eventSummary) {
		r := events{ID: id, Block: block, Response: string(js(response)), Expected: wanted}
		server := serverFor(c, r.Response, nil)
		r.GoValues, r.GoAccepted, r.GoPanics = eventValue(oep4.NewOep4(contract, c), block)
		server.Close()
		f.Events = append(f.Events, r)
	}
	notify := func(contractHex, name, from, to, amount string) map[string]any {
		return map[string]any{"ContractAddress": contractHex, "States": []any{name, from, to, amount}}
	}
	fromWire := "83c12e967885ba0a1285a0c628acbfb1185af8bc" // original TestOep4_FetchTxTransferEvent
	normal := notify(f.Contract, hx([]byte("transfer")), fromWire, hx(to[:]), "e803")
	expected := summary([]*oep4.Oep4TransferEvent{{Name: "transfer", From: common.Address(rawAddress(fromWire)), To: to, Amount: big.NewInt(1000)}})
	event := func(notifications []any) map[string]any {
		return map[string]any{"TxHash": "test", "State": 1, "GasConsumed": 0, "Notify": notifications}
	}
	empty := []eventSummary{}
	addEvent("tx-transfer", false, event([]any{normal}), expected)
	addEvent("tx-null", false, nil, empty)
	addEvent("block-null", true, nil, empty)
	addEvent("block-empty-string", true, "", empty)
	addEvent("tx-null-notification", false, event([]any{nil, normal}), expected)
	addEvent("block-null-member", true, []any{nil, event([]any{normal})}, expected)
	addEvent("tx-other-name", false, event([]any{notify(f.Contract, hx([]byte("approve")), fromWire, hx(to[:]), "01")}), empty)
	addEvent("tx-binary-name", false, event([]any{notify(f.Contract, "ff", fromWire, hx(to[:]), "01")}), empty)
	addEvent("tx-wrong-contract", false, event([]any{notify(common.ADDRESS_EMPTY.ToHexString(), hx([]byte("transfer")), fromWire, hx(to[:]), "01")}), empty)
	for _, bad := range []any{[]any{}, []any{"7472616e73666572", fromWire, hx(to[:]), 1}, []any{"7472616e73666572", "00", hx(to[:]), "01"}, []any{"zz", fromWire, hx(to[:]), "01"}, map[string]any{"x": 1}} {
		addEvent(fmt.Sprintf("tx-malformed-%d", len(f.Events)), false, event([]any{map[string]any{"ContractAddress": f.Contract, "States": bad}}), empty)
	}
	addEvent("block-two", true, []any{event([]any{normal}), event([]any{normal})}, append(append([]eventSummary{}, expected...), expected...))
	return f
}
func rawAddress(s string) [20]byte { var a [20]byte; copy(a[:], raw(s)); return a }

type transactionOutput struct {
	ID       string `json:"id"`
	Unsigned string `json:"unsignedHex"`
	Signed   string `json:"signedHex"`
	Hash     string `json:"hashHex"`
}
type queryOutput struct {
	ID       string `json:"id"`
	Unsigned string `json:"unsignedHex"`
	Accepted bool   `json:"accepted"`
	Value    string `json:"value"`
}
type eventOutput struct {
	ID     string         `json:"id"`
	Values []eventSummary `json:"values"`
}
type output struct {
	Transactions []transactionOutput `json:"transactions"`
	Queries      []queryOutput       `json:"queries"`
	Events       []eventOutput       `json:"events"`
}

func main() {
	out := flag.String("output", "", "export")
	verify := flag.String("verify", "", "verify frozen fixture")
	swift := flag.String("verify-swift", "", "verify actual Swift outputs")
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
			panic("OEP4 fixture changed")
		}
	case *swift != "":
		var a output
		read(*swift, &a)
		if len(a.Transactions) != len(f.Transactions) || len(a.Queries) != len(f.Queries) || len(a.Events) != len(f.Events) {
			panic("incomplete OEP4 output")
		}
		for i, r := range a.Transactions {
			w := f.Transactions[i]
			if r.ID != w.ID || r.Unsigned != w.Unsigned || r.Hash != w.Hash {
				panic("OEP4 transaction differs " + w.ID)
			}
			tx, e := types.TransactionFromRawBytes(raw(r.Signed))
			check(e)
			if validation.VerifyTransaction(tx, true) != 0 || !bytes.HasPrefix(tx.Raw, raw(w.SignedUnsigned)) || tx.Hash().ToHexString() != w.Hash {
				panic("Go rejected OEP4 signature " + w.ID)
			}
		}
		for i, r := range a.Queries {
			w := f.Queries[i]
			if r.ID != w.ID || r.Unsigned != w.Unsigned || r.Accepted != w.SwiftAccepted || (r.Accepted && r.Value != w.Value) {
				panic("OEP4 query differs " + w.ID)
			}
		}
		for i, r := range a.Events {
			w := f.Events[i]
			if r.ID != w.ID || !reflect.DeepEqual(r.Values, w.Expected) {
				panic("OEP4 events differ " + w.ID)
			}
		}
	default:
		panic("specify output/verify/verify-swift")
	}
	fmt.Printf("Go checked %d OEP4 transactions, %d queries and %d event cases\n", len(f.Transactions), len(f.Queries), len(f.Events))
}
