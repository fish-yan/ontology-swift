// Frozen transaction fields, script boundary vectors and signing hash domains.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"math"
	"math/big"
	"os"
	"reflect"

	sdk "github.com/ontio/ontology-go-sdk"
	"github.com/ontio/ontology/common"
	"github.com/ontio/ontology/core/payload"
	"github.com/ontio/ontology/core/program"
	"github.com/ontio/ontology/core/types"
	"github.com/ontio/ontology/vm/neovm"
)

type scriptRecord struct {
	Style     string `json:"style"`
	Kind      string `json:"kind"`
	Input     string `json:"input"`
	Size      int    `json:"size"`
	ScriptHex string `json:"scriptHex"`
}
type hashRecord struct {
	ChainID uint32 `json:"chainID"`
	WireHex string `json:"wireHex"`
}
type record struct {
	ID              string       `json:"id"`
	Kind            byte         `json:"kind"`
	Nonce           uint32       `json:"nonce"`
	GasPrice        uint64       `json:"gasPrice"`
	GasLimit        uint64       `json:"gasLimit"`
	PayerHex        string       `json:"payerHex"`
	ExtraHex        []string     `json:"extraHex"`
	InputSignersHex []string     `json:"inputSignersHex"`
	PayloadHex      string       `json:"payloadHex"`
	UnsignedHex     string       `json:"unsignedHex"`
	TransactionHex  string       `json:"transactionHex"`
	HashHex         string       `json:"hashHex"`
	HashWireHex     string       `json:"hashWireHex"`
	Signing         []hashRecord `json:"signing"`
}
type fixture struct {
	Revision string         `json:"goSDKRevision"`
	Source   string         `json:"source"`
	Scripts  []scriptRecord `json:"scripts"`
	Records  []record       `json:"records"`
}

func check(err error) {
	if err != nil {
		panic(err)
	}
}
func address(value byte) common.Address {
	var result common.Address
	for i := range result {
		result[i] = value + byte(i)
	}
	return result
}
func hashBytes(hash common.Uint256) []byte { return hash.ToArray() }
func export() fixture {
	result := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "derived fixed SDK NewInvokeTransaction / SetSignerAddresses, core MutableTransaction, payload.CreateDeployCode, and SigHashForChain test inputs; program.PushNum range test reused for 0..19999; added byte-size/negative/metadata boundaries; no random fixture signatures"}
	for _, style := range []string{"parameters", "program"} {
		for _, size := range []int{0, 1, 74, 75, 76, 255, 256, 65535, 65536} {
			if style == "program" && size == 0 {
				continue
			}
			input := bytes.Repeat([]byte{0xa5}, size)
			var script []byte
			if style == "parameters" {
				b := neovm.NewParamsBuilder(new(bytes.Buffer))
				b.EmitPushByteArray(input)
				script = b.ToArray()
			} else {
				b := program.NewProgramBuilder()
				b.PushBytes(input)
				script = b.Finish()
			}
			result.Scripts = append(result.Scripts, scriptRecord{style, "bytes", "a5", size, hex.EncodeToString(script)})
		}
		numbers := []string{"-129", "-128", "-1", "0", "1", "15", "16", "17", "127", "128", "255", "256", "65535", "18446744073709551616"}
		for _, text := range numbers {
			value, ok := new(big.Int).SetString(text, 10)
			if !ok {
				panic("bad integer")
			}
			if style == "program" && (!value.IsUint64() || value.Uint64() > 65535) {
				continue
			}
			var script []byte
			if style == "parameters" {
				b := neovm.NewParamsBuilder(new(bytes.Buffer))
				b.EmitPushInteger(value)
				script = b.ToArray()
			} else {
				b := program.NewProgramBuilder()
				b.PushNum(uint16(value.Uint64()))
				script = b.Finish()
			}
			result.Scripts = append(result.Scripts, scriptRecord{style, "integer", text, 0, hex.EncodeToString(script)})
		}
	}
	// Original program_test.go TestProgramBuilder_PushBytes range, not a random sample.
	b := program.NewProgramBuilder()
	for i := 0; i < 20000; i++ {
		b.PushNum(uint16(i))
	}
	result.Scripts = append(result.Scripts, scriptRecord{"program", "range", "0", 20000, hex.EncodeToString(b.Finish())})
	sdkClient := sdk.NewOntologySdk()
	inputSigners := map[string][]common.Address{}
	add := func(id string, tx *types.MutableTransaction) {
		immutable, err := tx.IntoImmutable()
		check(err)
		unsigned := immutable.Raw[:len(immutable.Raw)-1] // no witnesses in these fixtures
		data := common.NewZeroCopySink(nil)
		tx.Payload.Serialization(data)
		item := record{ID: id, Kind: byte(tx.TxType), Nonce: tx.Nonce, GasPrice: tx.GasPrice, GasLimit: tx.GasLimit, PayerHex: tx.Payer.ToHexString(), ExtraHex: []string{}, InputSignersHex: []string{}, PayloadHex: hex.EncodeToString(data.Bytes()), UnsignedHex: hex.EncodeToString(unsigned), TransactionHex: hex.EncodeToString(immutable.Raw), HashHex: immutable.Hash().ToHexString(), HashWireHex: hex.EncodeToString(hashBytes(immutable.Hash()))}
		for _, signer := range inputSigners[id] {
			item.InputSignersHex = append(item.InputSignersHex, signer.ToHexString())
		}
		for _, signer := range tx.ExtraSigners {
			item.ExtraHex = append(item.ExtraHex, signer.ToHexString())
		}
		for _, chainID := range []uint32{0, 1, math.MaxUint32} {
			item.Signing = append(item.Signing, hashRecord{chainID, hex.EncodeToString(hashBytes(immutable.SigHashForChain(chainID)))})
		}
		result.Records = append(result.Records, item)
	}
	invoke := sdkClient.NewInvokeTransaction(0, 0, nil)
	invoke.Nonce = 0
	add("neo-empty", invoke)
	invoke = sdkClient.NewInvokeTransaction(1, 2, []byte{0x51})
	invoke.Nonce = 9
	sdkClient.SetPayer(invoke, address(6))
	add("neo-payer-only", invoke)
	invoke = sdkClient.NewInvokeTransaction(math.MaxUint64, math.MaxUint64, []byte{0, 0x51, 0x68})
	invoke.Nonce = math.MaxUint32
	inputSigners["neo-extra-deduplicated"] = []common.Address{address(1), address(2), address(1), address(3), address(2)}
	check(sdkClient.SetSignerAddresses(invoke, inputSigners["neo-extra-deduplicated"]...))
	add("neo-extra-deduplicated", invoke)
	invoke = sdkClient.NewInvokeTransaction(500, 20000, bytes.Repeat([]byte{0x51}, 253))
	invoke.Nonce = 0x01020304
	signers := []common.Address{}
	for i := byte(1); i <= 16; i++ {
		signers = append(signers, address(i))
	}
	inputSigners["neo-maximum-signers"] = signers
	check(sdkClient.SetSignerAddresses(invoke, signers...))
	add("neo-maximum-signers", invoke)
	add("wasm", &types.MutableTransaction{TxType: types.InvokeWasm, Nonce: 7, GasPrice: 500, GasLimit: 100000, Payer: address(4), Payload: &payload.InvokeCode{Code: []byte{0, 0x61, 0x73, 0x6d, 1, 0, 0, 0}}})
	for _, flags := range []uint32{0, 1, 3} {
		deployment, err := payload.CreateDeployCode([]byte{0, 0x51, 0xff}, flags, []byte("合约"), []byte("1.0"), []byte{0xff, 0, 0xc0}, []byte("mail"), []byte("description"))
		check(err)
		add(fmt.Sprintf("deploy-%d", flags), &types.MutableTransaction{TxType: types.Deploy, Nonce: flags, GasPrice: 500, GasLimit: 20000, Payer: address(5), Payload: deployment})
	}
	return result
}
func main() {
	output := flag.String("output", "", "export deterministic fixture")
	verify := flag.String("verify", "", "verify fixture or actual Swift byte results")
	flag.Parse()
	expected := export()
	if *verify != "" {
		raw, err := os.ReadFile(*verify)
		check(err)
		var actual fixture
		check(json.Unmarshal(raw, &actual))
		if !reflect.DeepEqual(expected, actual) {
			panic("transaction/script fields or complete coverage differ from Go")
		}
		for _, item := range actual.Records {
			raw, err := hex.DecodeString(item.TransactionHex)
			check(err)
			parsed, err := types.TransactionFromRawBytes(raw)
			check(err)
			if parsed.Hash().ToHexString() != item.HashHex {
				panic("actual Swift transaction hash rejected")
			}
		}
		fmt.Printf("Go accepted all %d complete transaction drafts and %d script records\n", len(actual.Records), len(actual.Scripts))
		return
	}
	if *output == "" {
		panic("specify -output or -verify")
	}
	raw, err := json.MarshalIndent(expected, "", "  ")
	check(err)
	check(os.WriteFile(*output, append(raw, '\n'), 0644))
}
