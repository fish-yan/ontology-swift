// Deterministic wire vectors; no signing, ledger access or network calls.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"math/big"
	"os"
	"reflect"

	sdk "github.com/ontio/ontology-go-sdk"
	"github.com/ontio/ontology/common"
	"github.com/ontio/ontology/core/payload"
	"github.com/ontio/ontology/core/types"
	core "github.com/ontio/ontology/core/utils"
	vm "github.com/ontio/ontology/vm/neovm"
)

type parameter struct {
	Kind     string      `json:"kind"`
	Value    string      `json:"value,omitempty"`
	GoType   string      `json:"goType,omitempty"`
	Elements []parameter `json:"elements,omitempty"`
}
type record struct {
	ID           string      `json:"id"`
	VM           string      `json:"vm"`
	MethodHex    string      `json:"methodHex"`
	Version      byte        `json:"version"`
	Nonce        uint32      `json:"nonce"`
	Parameters   []parameter `json:"parameters"`
	ParameterHex string      `json:"parameterHex"`
	CodeHex      string      `json:"codeHex"`
	UnsignedHex  string      `json:"unsignedHex"`
	HashHex      string      `json:"hashHex"`
}
type fixture struct {
	Revision        string   `json:"goSDKRevision"`
	Source          string   `json:"source"`
	AddressHex      string   `json:"addressWireHex"`
	Records         []record `json:"records"`
	InvalidIntegers []string `json:"invalidInt128"`
}
type result struct {
	ID           string `json:"id"`
	ParameterHex string `json:"parameterHex"`
	CodeHex      string `json:"codeHex"`
	UnsignedHex  string `json:"unsignedHex"`
	HashHex      string `json:"hashHex"`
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
func export() fixture {
	addr := common.Address{}
	for i := range addr {
		addr[i] = byte(i + 1)
	}
	hash := common.Uint256{}
	for i := range hash {
		hash[i] = byte(i + 64)
	}
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "derived deterministic cases for Go SDK NewNeoVMInvokeTransaction / NewNativeInvokeTransaction / NewInvokeWasmVmTransaction; includes original core/utils/transactoin_builder_test.go TestUnexportFields (aaa,123), plus all accepted scalar encodings, arrays, structures, ABI and boundary inputs", AddressHex: hx(addr[:])}
	add := func(id, kind string, p []parameter, version byte) {
		f.Records = append(f.Records, record{ID: id, VM: kind, Parameters: p, MethodHex: hx([]byte("transfer")), Version: version, Nonce: uint32(len(f.Records) + 1)})
	}
	scalars := []parameter{scalar("boolean", "true"), scalar("boolean", "false"), integer("254", "byte"), integer("-1", "int"), integer("65535", "uint"), integer("-2147483648", "int32"), integer("4294967295", "uint32"), integer("-9223372036854775808", "int64"), integer("-1234567", "fixed64"), integer("18446744073709551615", "uint64"), integer("115792089237316195423570985008687907853269984665640564039457584007913129639937", ""), scalar("string", "你好\x00😀"), scalar("bytes", "000102ff"), scalar("address", hx(addr[:])), scalar("hash", hx(hash[:]))}
	add("neo-empty", "neo", nil, 0)
	add("neo-scalars", "neo", scalars, 0)
	add("native-scalars", "native", scalars, 255)
	add("native-empty", "native", nil, 0)
	add("native-version16", "native", []parameter{integer("16", "")}, 16)
	add("neo-nested", "neo", []parameter{scalar("string", "transfer"), array(structure(scalar("address", hx(addr[:])), integer("16", ""), array()), structure(scalar("string", "s"), array(integer("-129", ""), integer("128", "")))), structure()}, 0)
	add("original-TestUnexportFields", "neo", []parameter{structure(scalar("string", "aaa"), integer("123", "int"))}, 0)
	for _, count := range []int{0, 15, 16, 17} {
		p := make([]parameter, count)
		for i := range p {
			p[i] = integer(fmt.Sprint(i), "int")
		}
		add(fmt.Sprintf("neo-array-%d", count), "neo", []parameter{array(p...)}, 0)
	}
	wasm := []parameter{scalar("string", "你好\x00😀"), scalar("byte", "255"), scalar("boolean", "true"), scalar("boolean", "false"), integer("-9223372036854775808", "int64"), integer("65535", "uint16"), integer("4294967295", "uint32"), integer("18446744073709551615", "uint64"), integer("-170141183460469231731687303715884105728", ""), integer("170141183460469231731687303715884105727", ""), scalar("bytes", "000102ff"), scalar("address", hx(addr[:])), scalar("hash", hx(hash[:])), array(scalar("byte", "1"), array(scalar("string", "nested"), integer("-1", "")), array())}
	add("wasm-empty", "wasm", nil, 0)
	add("wasm-scalars-nested", "wasm", wasm, 0)
	for _, count := range []int{0, 74, 75, 252, 253, 65535, 65536} {
		p := []parameter{scalar("bytes", hx(bytes.Repeat([]byte{0xab}, count)))}
		add(fmt.Sprintf("wasm-varbytes-%d", count), "wasm", p, 0)
	}
	// Go strings may contain non-UTF8 bytes. Method is bytes in the Swift API.
	add("native-raw-method", "native", []parameter{scalar("bytes", "")}, 1)
	f.Records[len(f.Records)-1].MethodHex = "ff0061"
	add("wasm-raw-method", "wasm", []parameter{scalar("bytes", "")}, 0)
	f.Records[len(f.Records)-1].MethodHex = "ff0061"
	// Reproduce the original Go test independently, including its omitted private field.
	original := struct {
		Name string
		num  uint
		Age  int
	}{"aaa", 100, 123}
	buf := vm.NewParamsBuilder(new(bytes.Buffer))
	check(core.BuildNeoVMParam(buf, []interface{}{original}))
	for i := range f.Records {
		r := &f.Records[i]
		p := args(r.Parameters)
		method := string(raw(r.MethodHex))
		sdk := sdk.NewOntologySdk()
		var tx *types.MutableTransaction
		var err error
		var params, code []byte
		if r.VM == "wasm" {
			params, err = core.BuildWasmContractParam(p)
			check(err)
			tx, err = sdk.WasmVM.NewInvokeWasmVmTransaction(500, 20000, addr, method, p)
			check(err)
			code, err = core.BuildWasmVMInvokeCode(addr, append([]interface{}{method}, p...))
			check(err)
		} else {
			builder := vm.NewParamsBuilder(new(bytes.Buffer))
			check(core.BuildNeoVMParam(builder, p))
			params = builder.ToArray()
			if r.ID == "original-TestUnexportFields" && !bytes.Equal(params, buf.ToArray()) {
				panic("original Go test diverged")
			}
			if r.VM == "native" {
				tx, err = sdk.Native.NewNativeInvokeTransaction(500, 20000, r.Version, addr, method, p)
				check(err)
				effective := p
				if len(effective) == 0 {
					effective = []interface{}{""}
				}
				code, err = core.BuildNativeInvokeCode(addr, r.Version, method, effective)
			} else {
				tx, err = sdk.NeoVM.NewNeoVMInvokeTransaction(500, 20000, addr, p)
				check(err)
				code, err = core.BuildNeoVMInvokeCode(addr, p)
			}
		}
		check(err)
		tx.Nonce = r.Nonce
		if !bytes.Equal(tx.Payload.(*payload.InvokeCode).Code, code) {
			panic("SDK and protocol builders diverged")
		}
		immutable, err := tx.IntoImmutable()
		check(err)
		unsigned := immutable.Raw[:len(immutable.Raw)-1] // no witnesses
		r.ParameterHex = hx(params)
		r.CodeHex = hx(code)
		r.UnsignedHex = hx(unsigned)
		r.HashHex = immutable.Hash().ToHexString()
	}
	f.InvalidIntegers = []string{"-170141183460469231731687303715884105729", "170141183460469231731687303715884105728"}
	for _, text := range f.InvalidIntegers {
		if _, err := core.BuildWasmContractParam([]interface{}{number(text)}); err == nil {
			panic("expected I128 failure")
		}
	}
	return f
}
func main() {
	destination := flag.String("output", "", "export deterministic fixtures")
	verify := flag.String("verify", "", "verify deterministic fixture")
	swift := flag.String("verify-swift", "", "verify actual Swift results")
	flag.Parse()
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
		want, err := json.Marshal(expected)
		check(err)
		got, err := json.Marshal(actual)
		check(err)
		if !bytes.Equal(want, got) {
			panic("Go fixture mismatch")
		}
		fmt.Printf("Go verified %d contract parameter cases and 2 I128 failures\n", len(expected.Records))
		return
	}
	if *swift != "" {
		b, e := os.ReadFile(*swift)
		check(e)
		var actual []result
		check(json.Unmarshal(b, &actual))
		if len(actual) != len(expected.Records) {
			panic("incomplete Swift output")
		}
		for i, r := range expected.Records {
			want := result{r.ID, r.ParameterHex, r.CodeHex, r.UnsignedHex, r.HashHex}
			if !reflect.DeepEqual(actual[i], want) {
				panic("Swift parameter/code/transaction mismatch: " + r.ID)
			}
		}
		fmt.Printf("Go accepted all %d actual Swift parameter scripts and transactions\n", len(actual))
		return
	}
	panic("specify -output, -verify or -verify-swift")
}
