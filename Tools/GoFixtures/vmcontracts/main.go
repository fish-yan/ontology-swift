// Deterministic public VM service calls; no signature generation or node access.
package main

import (
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	cryptoSig "github.com/ontio/ontology-crypto/signature"
	sdk "github.com/ontio/ontology-go-sdk"
	cmd "github.com/ontio/ontology/cmd/utils"
	"github.com/ontio/ontology/common"
	"github.com/ontio/ontology/core/payload"
	"github.com/ontio/ontology/core/types"
	"github.com/ontio/ontology/core/validation"
	"math/big"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"
	"strings"
)

type parameter struct {
	Kind     string      `json:"kind"`
	Value    string      `json:"value,omitempty"`
	GoType   string      `json:"goType,omitempty"`
	Elements []parameter `json:"elements,omitempty"`
}

func check(err error) {
	if err != nil {
		panic(err)
	}
}
func hx(b []byte) string  { return hex.EncodeToString(b) }
func raw(s string) []byte { b, e := hex.DecodeString(s); check(e); return b }
func number(s string) *big.Int {
	b, ok := new(big.Int).SetString(s, 10)
	if !ok {
		panic("bad integer")
	}
	return b
}
func scalar(k, v string) parameter       { return parameter{Kind: k, Value: v} }
func integer(v, t string) parameter      { return parameter{Kind: "integer", Value: v, GoType: t} }
func array(p ...parameter) parameter     { return parameter{Kind: "array", Elements: p} }
func structure(p ...parameter) parameter { return parameter{Kind: "structure", Elements: p} }
func args(p []parameter) []interface{} {
	a := make([]interface{}, 0, len(p))
	for _, v := range p {
		a = append(a, value(v))
	}
	return a
}
func value(p parameter) interface{} {
	switch p.Kind {
	case "integer":
		n := number(p.Value)
		switch p.GoType {
		case "byte":
			return byte(n.Uint64())
		case "int":
			return int(n.Int64())
		case "uint":
			return uint(n.Uint64())
		case "int32":
			return int32(n.Int64())
		case "uint16":
			return uint16(n.Uint64())
		case "uint32":
			return uint32(n.Uint64())
		case "int64":
			return n.Int64()
		case "uint64":
			return n.Uint64()
		case "fixed64":
			return common.Fixed64(n.Int64())
		default:
			return n
		}
	case "byte":
		return byte(number(p.Value).Uint64())
	case "boolean":
		return p.Value == "true"
	case "string":
		return p.Value
	case "bytes":
		return raw(p.Value)
	case "address":
		var v common.Address
		copy(v[:], raw(p.Value))
		return v
	case "hash":
		var v common.Uint256
		copy(v[:], raw(p.Value))
		return v
	case "array":
		return args(p.Elements)
	case "structure":
		fields := make([]reflect.StructField, len(p.Elements))
		for i := range fields {
			fields[i] = reflect.StructField{Name: fmt.Sprintf("Field%d", i), Type: reflect.TypeOf((*interface{})(nil)).Elem()}
		}
		v := reflect.New(reflect.StructOf(fields)).Elem()
		for i, p := range p.Elements {
			v.Field(i).Set(reflect.ValueOf(value(p)))
		}
		return v.Interface()
	default:
		panic("unsupported fixture parameter")
	}
}

type invocation struct {
	ID             string      `json:"id"`
	VM             string      `json:"vm"`
	Method         string      `json:"methodHex"`
	Nonce          uint32      `json:"nonce"`
	Parameters     []parameter `json:"parameters"`
	Unsigned       string      `json:"unsignedHex"`
	PreUnsigned    string      `json:"preUnsignedHex"`
	SignedUnsigned string      `json:"signedUnsignedHex"`
	SignedHash     string      `json:"signedHashHex"`
}
type deployment struct {
	ID             string   `json:"id"`
	VM             string   `json:"vm"`
	Code           string   `json:"codeHex"`
	Metadata       []string `json:"metadataHex"`
	Nonce          uint32   `json:"nonce"`
	Unsigned       string   `json:"unsignedHex"`
	SignedUnsigned string   `json:"signedUnsignedHex"`
	SignedHash     string   `json:"signedHashHex"`
}
type deploymentFailure struct {
	VM        string `json:"vm"`
	NameBytes int    `json:"nameBytes"`
	GoPanics  bool   `json:"goPanics"`
}
type fixture struct {
	Revision           string              `json:"goSDKRevision"`
	Source             string              `json:"source"`
	Address            string              `json:"addressWireHex"`
	Invocations        []invocation        `json:"invocations"`
	Deployments        []deployment        `json:"deployments"`
	DeploymentFailures []deploymentFailure `json:"deploymentFailures"`
}

func read(path string, v any) { b, e := os.ReadFile(path); check(e); check(json.Unmarshal(b, v)) }
func unsigned(tx *types.MutableTransaction) string {
	v, e := tx.IntoImmutable()
	check(e)
	return hx(v.Raw[:len(v.Raw)-1])
}
func signed(tx *types.MutableTransaction, count int) (string, string) {
	addresses := []common.Address{}
	for i := 1; i <= count; i++ {
		key := make([]byte, 32)
		key[31] = byte(i)
		a, e := sdk.NewAccountFromPrivateKey(key, cryptoSig.SHA256withECDSA)
		check(e)
		addresses = append(addresses, a.Address)
	}
	check(sdk.NewOntologySdk().SetSignerAddresses(tx, addresses...))
	v, e := tx.IntoImmutable()
	check(e)
	return unsigned(tx), v.Hash().ToHexString()
}
func invalidDeploymentPanics(machine string) (panicked bool) {
	defer func() {
		if recover() != nil {
			panicked = true
		}
	}()
	key := make([]byte, 32)
	key[31] = 1
	account, e := sdk.NewAccountFromPrivateKey(key, cryptoSig.SHA256withECDSA)
	check(e)
	service := sdk.NewOntologySdk()
	name := strings.Repeat("a", 253)
	// Both wrappers discard the constructor error and dereference the nil transaction.
	if machine == "neo" {
		service.NeoVM.DeployNeoVMSmartContract(1, 2, account, false, "51", name, "", "", "", "")
	} else {
		service.WasmVM.DeployWasmVMSmartContract(1, 2, account, "00", name, "", "", "", "")
	}
	return false
}
func export() fixture {
	var source struct {
		Address string       `json:"addressWireHex"`
		Records []invocation `json:"records"`
	}
	read("../../Tests/OntMigrationTests/Fixtures/contract-parameters.json", &source)
	var addr common.Address
	copy(addr[:], raw(source.Address))
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "reuses contract-parameters.json (including original TestUnexportFields); actual public NeoVM/WasmVM invocation constructors and pre-execution against httptest; deployment uses public NeoVM constructor and pinned WASM protocol constructor; WASM deployment reuses pinned SDK OEP4.wasm; constructor/pre-execution nonces normalized explicitly; no signing or node/VM execution", Address: source.Address}
	for _, r := range source.Records {
		if r.VM == "native" {
			continue
		}
		service := sdk.NewOntologySdk()
		p := args(r.Parameters)
		var tx *types.MutableTransaction
		var e error
		if r.VM == "neo" {
			tx, e = service.NeoVM.NewNeoVMInvokeTransaction(500, 20000, addr, p)
		} else {
			tx, e = service.WasmVM.NewInvokeWasmVmTransaction(500, 20000, addr, string(raw(r.Method)), p)
		}
		check(e)
		tx.Nonce = r.Nonce
		r.Unsigned = unsigned(tx)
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
			var rawHex string
			check(json.Unmarshal(body.Params[0], &rawHex))
			parsed, e := types.TransactionFromRawBytes(raw(rawHex))
			check(e)
			captured = parsed.IntoMutable()
			captured.Nonce = r.Nonce
			fmt.Fprintf(w, `{"id":%q,"error":0,"result":{"State":1,"Gas":0,"Result":"01"}}`, body.ID)
		}))
		service.NewRpcClient().SetAddress(server.URL).SetHttpClient(server.Client())
		if r.VM == "neo" {
			_, e = service.NeoVM.PreExecInvokeNeoVMContract(addr, p)
		} else {
			_, e = service.WasmVM.PreExecInvokeWasmVMContract(addr, string(raw(r.Method)), p)
		}
		check(e)
		server.Close()
		if captured == nil {
			panic("missing request")
		}
		r.PreUnsigned = unsigned(captured)
		r.SignedUnsigned, r.SignedHash = signed(tx, 2)
		f.Invocations = append(f.Invocations, r)
	}
	for _, machine := range []string{"neo", "wasm"} {
		for i, metadata := range [][]string{{"", "", "", "", ""}, {"本体\x00😀", "1.0", "author", "a@example.org", "description"}, {string([]byte{0xff, 0, 0xfe}), "v", "", "", string([]byte{0xff, 0})}} {
			code := []byte{0x51, 0x66}
			vm := payload.NEOVM_TYPE
			if machine == "wasm" {
				vm = payload.WASMVM_TYPE
				var err error
				code, err = os.ReadFile("../../../ontology-go-sdk/OEP4.wasm")
				check(err)
			}
			var tx *types.MutableTransaction
			var e error
			if machine == "neo" {
				contract, e := payload.NewDeployCode(code, payload.WASMVM_TYPE, metadata[0], metadata[1], metadata[2], metadata[3], metadata[4])
				check(e)
				tx, e = sdk.NewOntologySdk().NeoVM.NewDeployNeoVMCodeTransaction(500, 20000, *contract)
				check(e)
			} else {
				tx, e = cmd.NewDeployCodeTransaction(500, 20000, code, vm, metadata[0], metadata[1], metadata[2], metadata[3], metadata[4])
				check(e)
			}
			tx.Nonce = uint32(100 + i)
			r := deployment{ID: fmt.Sprintf("%s-deploy-%d", machine, i), VM: machine, Code: hx(code), Nonce: tx.Nonce, Unsigned: unsigned(tx)}
			for _, s := range metadata {
				r.Metadata = append(r.Metadata, hx([]byte(s)))
			}
			r.SignedUnsigned, r.SignedHash = signed(tx, 1)
			f.Deployments = append(f.Deployments, r)
		}
	}
	for _, machine := range []string{"neo", "wasm"} {
		panicked := invalidDeploymentPanics(machine)
		if !panicked {
			panic("Go deployment error behavior changed")
		}
		f.DeploymentFailures = append(f.DeploymentFailures, deploymentFailure{machine, 253, panicked})
	}
	return f
}

type output struct {
	ID          string `json:"id"`
	Unsigned    string `json:"unsignedHex"`
	PreUnsigned string `json:"preUnsignedHex"`
	Signed      string `json:"signedHex"`
	Hash        string `json:"hashHex"`
}

func main() {
	out := flag.String("output", "", "export fixed VM services")
	verify := flag.String("verify", "", "verify frozen fixture")
	swift := flag.String("verify-swift", "", "check actual Swift transactions")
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
			panic("VM service fixture changed")
		}
	case *swift != "":
		var a []output
		read(*swift, &a)
		if len(a) != len(f.Invocations)+len(f.Deployments) {
			panic("incomplete VM results")
		}
		expected := map[string]output{}
		for _, r := range f.Invocations {
			expected[r.ID] = output{ID: r.ID, Unsigned: r.Unsigned, PreUnsigned: r.PreUnsigned, Signed: r.SignedUnsigned, Hash: r.SignedHash}
		}
		for _, r := range f.Deployments {
			expected[r.ID] = output{ID: r.ID, Unsigned: r.Unsigned, Signed: r.SignedUnsigned, Hash: r.SignedHash}
		}
		for _, r := range a {
			want, ok := expected[r.ID]
			if !ok || r.Unsigned != want.Unsigned || r.PreUnsigned != want.PreUnsigned || r.Hash != want.Hash {
				panic("VM result differs " + r.ID)
			}
			tx, e := types.TransactionFromRawBytes(raw(r.Signed))
			check(e)
			if validation.VerifyTransaction(tx, true) != 0 || hx(tx.Raw[:len(raw(want.Signed))]) != want.Signed || tx.Hash().ToHexString() != want.Hash {
				panic("Go rejected Swift VM transaction " + r.ID)
			}
			delete(expected, r.ID)
		}
	default:
		panic("specify output/verify/verify-swift")
	}
	fmt.Printf("Go checked %d VM invocations and %d deployments\n", len(f.Invocations), len(f.Deployments))
}
