// Public ONT/ONG SDK calls with local httptest; deterministic construction only.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	cryptoSig "github.com/ontio/ontology-crypto/signature"
	sdk "github.com/ontio/ontology-go-sdk"
	sc "github.com/ontio/ontology-go-sdk/common"
	"github.com/ontio/ontology/common"
	"github.com/ontio/ontology/core/types"
	"github.com/ontio/ontology/core/validation"
	"math/big"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"
	"strings"
)

type token interface {
	NewTransferTransaction(uint64, uint64, common.Address, common.Address, uint64) (*types.MutableTransaction, error)
	NewTransferTransactionV2(uint64, uint64, common.Address, common.Address, *big.Int) (*types.MutableTransaction, error)
	NewMultiTransferTransaction(uint64, uint64, []*sc.TransferState) (*types.MutableTransaction, error)
	NewMultiTransferTransactionV2(uint64, uint64, []*sc.TransferStateV2) (*types.MutableTransaction, error)
	NewApproveTransaction(uint64, uint64, common.Address, common.Address, uint64) (*types.MutableTransaction, error)
	NewApproveTransactionV2(uint64, uint64, common.Address, common.Address, *big.Int) (*types.MutableTransaction, error)
	NewTransferFromTransaction(uint64, uint64, common.Address, common.Address, common.Address, uint64) (*types.MutableTransaction, error)
	NewTransferFromTransactionV2(uint64, uint64, common.Address, common.Address, common.Address, *big.Int) (*types.MutableTransaction, error)
	BalanceOf(common.Address) (uint64, error)
	BalanceOfV2(common.Address) (*big.Int, error)
	Allowance(common.Address, common.Address) (uint64, error)
	AllowanceV2(common.Address, common.Address) (*big.Int, error)
	TotalSupply() (uint64, error)
	TotalSupplyV2() (*big.Int, error)
	Decimals() (byte, error)
	DecimalsV2() (byte, error)
	Name() (string, error)
	Symbol() (string, error)
}
type transaction struct {
	ID             string `json:"id"`
	Asset          string `json:"asset"`
	Format         string `json:"format"`
	Operation      string `json:"operation"`
	Amount         string `json:"amount"`
	Nonce          uint32 `json:"nonce"`
	SignerCount    int    `json:"signerCount"`
	Unsigned       string `json:"unsignedHex"`
	SignedUnsigned string `json:"signedUnsignedHex"`
	Hash           string `json:"hashHex"`
}
type query struct {
	ID            string `json:"id"`
	Asset         string `json:"asset"`
	Format        string `json:"format"`
	Operation     string `json:"operation"`
	Case          string `json:"case"`
	Response      string `json:"responseJSON"`
	Nonce         uint32 `json:"nonce"`
	Unsigned      string `json:"unsignedHex"`
	GoAccepted    bool   `json:"goAccepted"`
	GoPanics      bool   `json:"goPanics"`
	SwiftAccepted bool   `json:"swiftAccepted"`
	Value         string `json:"value,omitempty"`
}
type fixture struct {
	Revision     string        `json:"goSDKRevision"`
	Source       string        `json:"source"`
	TestKeys     []string      `json:"publishedTestKeys"`
	Transactions []transaction `json:"transactions"`
	Queries      []query       `json:"queries"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func raw(s string) []byte  { b, e := hex.DecodeString(s); check(e); return b }
func hx(b []byte) string   { return hex.EncodeToString(b) }
func js(v any) []byte      { b, e := json.Marshal(v); check(e); return b }
func read(p string, v any) { b, e := os.ReadFile(p); check(e); check(json.Unmarshal(b, v)) }
func num(s string) *big.Int {
	v, ok := new(big.Int).SetString(s, 10)
	if !ok {
		panic("bad number")
	}
	return v
}
func unsigned(tx *types.MutableTransaction) string {
	v, e := tx.IntoImmutable()
	check(e)
	return hx(v.Raw[:len(v.Raw)-1])
}
func makeTransaction(c *sdk.OntologySdk, t token, asset, format, operation string, amount *big.Int, a, b, d common.Address) (*types.MutableTransaction, error) {
	v2 := format == "v2"
	switch operation {
	case "transfer":
		if v2 {
			return t.NewTransferTransactionV2(500, 20000, b, d, amount)
		}
		return t.NewTransferTransaction(500, 20000, b, d, amount.Uint64())
	case "multi", "emptyMulti":
		states := []*sc.TransferState{}
		states2 := []*sc.TransferStateV2{}
		if operation == "multi" {
			states = []*sc.TransferState{{From: b, To: d, Value: amount.Uint64()}, {From: b, To: a, Value: 1}}
			states2 = []*sc.TransferStateV2{{From: b, To: d, Value: amount}, {From: b, To: a, Value: big.NewInt(1)}}
		}
		if v2 {
			return t.NewMultiTransferTransactionV2(500, 20000, states2)
		}
		return t.NewMultiTransferTransaction(500, 20000, states)
	case "approve":
		if v2 {
			return t.NewApproveTransactionV2(500, 20000, b, d, amount)
		}
		return t.NewApproveTransaction(500, 20000, b, d, amount.Uint64())
	case "transferFrom":
		if v2 {
			return t.NewTransferFromTransactionV2(500, 20000, b, d, a, amount)
		}
		return t.NewTransferFromTransaction(500, 20000, b, d, a, amount.Uint64())
	case "withdraw":
		if v2 {
			return c.Native.Ong.NewWithdrawONGTransactionV2(500, 20000, b, amount)
		}
		return c.Native.Ong.NewWithdrawONGTransaction(500, 20000, b, amount.Uint64())
	default:
		panic(operation)
	}
}
func queryToken(c *sdk.OntologySdk, t token, op, format string, b, d common.Address) (string, error) {
	v2 := format == "v2"
	switch op {
	case "balance":
		if v2 {
			v, e := t.BalanceOfV2(b)
			if e != nil {
				return "", e
			}
			return v.String(), nil
		}
		v, e := t.BalanceOf(b)
		return fmt.Sprint(v), e
	case "allowance":
		if v2 {
			v, e := t.AllowanceV2(b, d)
			if e != nil {
				return "", e
			}
			return v.String(), nil
		}
		v, e := t.Allowance(b, d)
		return fmt.Sprint(v), e
	case "totalSupply":
		if v2 {
			v, e := t.TotalSupplyV2()
			if e != nil {
				return "", e
			}
			return v.String(), nil
		}
		v, e := t.TotalSupply()
		return fmt.Sprint(v), e
	case "decimals":
		if v2 {
			v, e := t.DecimalsV2()
			return fmt.Sprint(v), e
		}
		v, e := t.Decimals()
		return fmt.Sprint(v), e
	case "name":
		v, e := t.Name()
		return hx([]byte(v)), e
	case "symbol":
		v, e := t.Symbol()
		return hx([]byte(v)), e
	case "unbound":
		if v2 {
			v, e := c.Native.Ong.UnboundONGV2(b)
			if e != nil {
				return "", e
			}
			return v.String(), nil
		}
		v, e := c.Native.Ong.UnboundONG(b)
		return fmt.Sprint(v), e
	default:
		panic(op)
	}
}
func evaluate(c *sdk.OntologySdk, t token, op, format string, b, d common.Address) (value string, accepted, panicked bool) {
	defer func() {
		if failure := recover(); failure != nil {
			if !strings.Contains(fmt.Sprint(failure), "invalid memory address") {
				panic(failure)
			}
			panicked = true
			accepted = false
		}
	}()
	v, e := queryToken(c, t, op, format, b, d)
	return v, e == nil, false
}
func export() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "actual public Ont/Ong constructors and queries against httptest; original ont_sdk_test.go published keys and frozen native-payload.json amounts, with added amount/result boundaries; nonces explicitly normalized; no signing, node access or asset use", TestKeys: []string{"75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb7cf", "75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb8cf", "75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb9cf"}}
	accounts := []*sdk.Account{}
	for _, key := range f.TestKeys {
		v, e := sdk.NewAccountFromPrivateKey(raw(key), cryptoSig.SHA256withECDSA)
		check(e)
		accounts = append(accounts, v)
	}
	a, b, d := accounts[0].Address, accounts[1].Address, accounts[2].Address
	var original struct {
		Records []struct {
			ID       string `json:"id"`
			Expected struct {
				Entries []struct {
					Amount string `json:"amount"`
				} `json:"entries"`
			} `json:"expected"`
		} `json:"records"`
	}
	// The existing payload fixture distinguishes source inputs from generated boundaries.
	read("../../Tests/OntMigrationTests/Fixtures/native-payload.json", &original)
	originalAmount := ""
	for _, r := range original.Records {
		if strings.HasPrefix(r.ID, "v2-original-amount-") && len(r.Expected.Entries) > 0 {
			originalAmount = r.Expected.Entries[0].Amount
			break
		}
	}
	if originalAmount == "" {
		panic("missing original V2 amount")
	}
	for _, asset := range []string{"ONT", "ONG"} {
		for _, format := range []string{"v1", "v2"} {
			c := sdk.NewOntologySdk()
			var t token = c.Native.Ont
			if asset == "ONG" {
				t = c.Native.Ong
			}
			amounts := []string{"0", "18446744073709551615", "100000000"}
			if format == "v2" {
				amounts = []string{"-1", new(big.Int).Lsh(big.NewInt(1), 200).String(), originalAmount}
			}
			operations := []string{"transfer", "multi", "approve", "transferFrom"}
			if asset == "ONG" {
				operations = append(operations, "withdraw")
			}
			add := func(op, amount string) {
				tx, e := makeTransaction(c, t, asset, format, op, num(amount), a, b, d)
				check(e)
				tx.Nonce = uint32(len(f.Transactions) + 1)
				r := transaction{ID: fmt.Sprintf("%s-%s-%s-%d", asset, format, op, len(f.Transactions)), Asset: asset, Format: format, Operation: op, Amount: amount, Nonce: tx.Nonce, Unsigned: unsigned(tx), SignerCount: 2}
				signers := []common.Address{a, b}
				if asset == "ONG" && (op == "multi" || op == "emptyMulti") {
					signers = []common.Address{b}
					r.SignerCount = 1
				}
				check(c.SetSignerAddresses(tx, signers...))
				r.SignedUnsigned = unsigned(tx)
				v, e := tx.IntoImmutable()
				check(e)
				r.Hash = v.Hash().ToHexString()
				f.Transactions = append(f.Transactions, r)
			}
			for _, op := range operations {
				for _, amount := range amounts {
					add(op, amount)
				}
			}
			add("emptyMulti", "0")
			queryOps := []string{"balance", "allowance", "totalSupply", "decimals", "name", "symbol"}
			if asset == "ONG" {
				queryOps = append(queryOps, "unbound")
			}
			for _, op := range queryOps {
				for _, spec := range []struct{ ID, Response string }{
					{"empty", `{"State":1,"Gas":0,"Result":""}`}, {"one", `{"State":1,"Gas":0,"Result":"01"}`},
					{"max64", `{"State":1,"Gas":0,"Result":"ffffffffffffffff00"}`}, {"overflow64", `{"State":1,"Gas":0,"Result":"000000000000000001"}`},
					{"overflow8", `{"State":1,"Gas":0,"Result":"0001"}`}, {"negative", `{"State":1,"Gas":0,"Result":"ff"}`},
					{"badHex", `{"State":1,"Gas":0,"Result":"zz"}`}, {"array", `{"State":1,"Gas":0,"Result":[]}`},
					{"missing", `{"State":1,"Gas":0}`}, {"null", `{"State":1,"Gas":0,"Result":null}`}, {"fault", `{"State":0,"Gas":0,"Result":"01"}`},
				} {
					r := query{ID: fmt.Sprintf("%s-%s-%s-%s", asset, format, op, spec.ID), Asset: asset, Format: format, Operation: op, Case: spec.ID, Response: spec.Response, Nonce: 77}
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
						var s string
						check(json.Unmarshal(body.Params[0], &s))
						v, e := types.TransactionFromRawBytes(raw(s))
						check(e)
						captured = v.IntoMutable()
						captured.Nonce = 77
						fmt.Fprintf(w, `{"id":%q,"error":0,"result":%s}`, body.ID, spec.Response)
					}))
					c.NewRpcClient().SetAddress(server.URL).SetHttpClient(server.Client())
					r.Value, r.GoAccepted, r.GoPanics = evaluate(c, t, op, format, b, d)
					server.Close()
					if captured == nil {
						panic("missing query")
					}
					r.Unsigned = unsigned(captured)
					r.SwiftAccepted = r.GoAccepted
					if spec.ID == "fault" {
						r.SwiftAccepted = false
					}
					numeric := op != "name" && op != "symbol"
					if numeric && ((op == "decimals" && (spec.ID == "max64" || spec.ID == "overflow64" || spec.ID == "overflow8" || spec.ID == "negative")) || (op != "decimals" && format == "v1" && (spec.ID == "overflow64" || spec.ID == "negative"))) {
						r.SwiftAccepted = false
					}
					f.Queries = append(f.Queries, r)
				}
			}
		}
	}
	return f
}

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
type output struct {
	Transactions []transactionOutput `json:"transactions"`
	Queries      []queryOutput       `json:"queries"`
}

func main() {
	out := flag.String("output", "", "export")
	verify := flag.String("verify", "", "verify frozen fixture")
	swift := flag.String("verify-swift", "", "verify Swift outputs")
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
			panic("native contract fixture changed")
		}
	case *swift != "":
		var a output
		read(*swift, &a)
		if len(a.Transactions) != len(f.Transactions) || len(a.Queries) != len(f.Queries) {
			panic("incomplete native coverage")
		}
		for i, r := range a.Transactions {
			w := f.Transactions[i]
			if r.ID != w.ID || r.Unsigned != w.Unsigned || r.Hash != w.Hash {
				panic("native transaction differs " + w.ID)
			}
			tx, e := types.TransactionFromRawBytes(raw(r.Signed))
			check(e)
			if validation.VerifyTransaction(tx, true) != 0 || !bytes.HasPrefix(tx.Raw, raw(w.SignedUnsigned)) || tx.Hash().ToHexString() != w.Hash {
				panic("Go rejected Swift native signature " + w.ID)
			}
		}
		for i, r := range a.Queries {
			w := f.Queries[i]
			if r.ID != w.ID || r.Unsigned != w.Unsigned || r.Accepted != w.SwiftAccepted || (r.Accepted && r.Value != w.Value) {
				panic("native query differs " + w.ID)
			}
		}
	default:
		panic("specify output/verify/verify-swift")
	}
	fmt.Printf("Go checked %d native transactions and %d queries\n", len(f.Transactions), len(f.Queries))
}
