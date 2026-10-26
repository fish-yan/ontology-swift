// Package main exports OntCore protocol vectors; it never contacts a node.
package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"math/big"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"unicode/utf8"

	ethcommon "github.com/ethereum/go-ethereum/common"
	ethtypes "github.com/ethereum/go-ethereum/core/types"
	ethcrypto "github.com/ethereum/go-ethereum/crypto"
	"github.com/ontio/ontology-crypto/keypair"
	sdkcommon "github.com/ontio/ontology-go-sdk/common"
	"github.com/ontio/ontology/common"
	"github.com/ontio/ontology/core/payload"
	"github.com/ontio/ontology/core/types"
)

func check(err error) {
	if err != nil {
		panic(err)
	}
}
func decode(value string) []byte { data, err := hex.DecodeString(value); check(err); return data }

func resultVector(item *sdkcommon.ResultItem) map[string]any {
	if items, err := item.ToArray(); err == nil {
		array := []map[string]any{}
		for _, child := range items {
			array = append(array, resultVector(child))
		}
		return map[string]any{"array": array}
	}
	boolean, err := item.ToBool()
	check(err)
	result := map[string]any{"boolean": boolean}
	if bytes, err := item.ToByteArray(); err == nil {
		result["bytesHex"] = hex.EncodeToString(bytes)
	}
	if integer, err := item.ToInteger(); err == nil {
		result["integerDecimal"] = integer.String()
	}
	if text, err := item.ToString(); err == nil && utf8.ValidString(text) {
		result["text"] = text
	}
	return result
}

func main() {
	output := flag.String("output", "../../Tests/OntMigrationTests/Fixtures/core.json", "fixture output")
	flag.Parse()
	data := map[string]any{
		"schemaVersion":   1,
		"goSDKRevision":   "7be3a87f67896f1f18a0c404107896d244d00f4a",
		"protocolVersion": "v1.18.0-go-sdk",
		"source":          "ontology common/address_test.go, bigint_test.go, zero_copy_source_test.go, uint256_test.go, merkle_tree.go and core/types/header_test.go",
		"classification":  "original TestBigInt pairs plus fixed boundary cases derived from upstream protocol scenarios",
	}
	addresses := []map[string]any{}
	invalid := []map[string]any{}
	for _, raw := range []string{
		strings.Repeat("00", 20),
		"0100000000000000000000000000000000000000",
		"0200000000000000000000000000000000000000",
		"000102030405060708090a0b0c0d0e0f10111213",
		strings.Repeat("ff", 20),
	} {
		address, err := common.AddressParseFromBytes(decode(raw))
		check(err)
		addresses = append(addresses, map[string]any{"wireHex": raw, "displayHex": address.ToHexString(), "base58": address.ToBase58(), "source": "fixed input derived from TestAddress_Serialize and TestAddressFromBase58"})
		encoded := address.ToBase58()
		replacement := "A"
		if strings.HasSuffix(encoded, "A") {
			replacement = "B"
		}
		for _, candidate := range []string{"X" + encoded, encoded[1:10], encoded[:len(encoded)-1] + replacement} {
			_, err := common.AddressFromBase58(candidate)
			if err == nil {
				panic("invalid address fixture accepted")
			}
			invalid = append(invalid, map[string]any{"base58": candidate, "accepted": false})
		}
	}
	data["addresses"] = addresses
	data["invalidAddresses"] = invalid
	integers := []map[string]any{}
	originals := [][2]string{{"-1", "ff"}, {"1", "01"}, {"120", "78"}, {"128", "8000"}, {"255", "ff00"}, {"1024", "0004"}, {"-9223372036854775808", "0000000000000080"}, {"9223372036854775807", "ffffffffffffff7f"}, {"90123123981293054321", "71e975a9c4a7b5e204"}}
	for _, pair := range originals {
		number, ok := new(big.Int).SetString(pair[0], 10)
		if !ok {
			panic("invalid test integer")
		}
		encoded := hex.EncodeToString(common.BigIntToNeoBytes(number))
		if encoded != pair[1] {
			panic("upstream TestBigInt expectation differs")
		}
		integers = append(integers, map[string]any{"decimal": pair[0], "neoHex": encoded, "source": "original common/bigint_test.go::TestBigInt"})
	}
	for _, value := range []string{"0", "-128", "-129", "-255", "-256", "256", "32767", "32768", "-32768", "-32769", "18446744073709551615", "340282366920938463463374607431768211455"} {
		number, ok := new(big.Int).SetString(value, 10)
		if !ok {
			panic("invalid integer")
		}
		integers = append(integers, map[string]any{"decimal": value, "neoHex": hex.EncodeToString(common.BigIntToNeoBytes(number)), "source": "additional boundary input, output computed by pinned Go implementation"})
	}
	data["neoIntegers"] = integers
	decodes := []map[string]any{}
	for _, raw := range []string{"", "00", "0000", "ff", "ffff", "80", "8000", "0080", "0000000000000080", "7491324e0ed37bcf702ad3540b7a1dc724d31d5cdd9ff0803a2172d5da5c00ff"} {
		value := common.BigIntFromNeoBytes(decode(raw))
		decodes = append(decodes, map[string]any{"inputHex": raw, "decimal": value.String(), "canonicalHex": hex.EncodeToString(common.BigIntToNeoBytes(value)), "source": "TestBigIntFromBytes plus explicit sign extension boundaries"})
	}
	data["neoDecodings"] = decodes
	variable := []map[string]any{}
	for _, value := range []uint64{0, 1, 16, 252, 253, 254, 255, 65535, 65536, 4294967295, 4294967296, ^uint64(0)} {
		sink := common.NewZeroCopySink(nil)
		sink.WriteVarUint(value)
		decoded, _, irregular, eof := common.NewZeroCopySource(sink.Bytes()).NextVarUint()
		if decoded != value || irregular || eof {
			panic("varuint roundtrip failed")
		}
		variable = append(variable, map[string]any{"decimal": strconv.FormatUint(value, 10), "wireHex": hex.EncodeToString(sink.Bytes())})
	}
	data["varUInts"] = variable
	malformed := []map[string]any{}
	for _, raw := range []string{"", "fd", "fd01", "fd0100", "fefeff0000", "fe010203", "ff0100000000000000", "ff01020304050607"} {
		_, _, irregular, eof := common.NewZeroCopySource(decode(raw)).NextVarUint()
		malformed = append(malformed, map[string]any{"wireHex": raw, "irregular": irregular, "eof": eof})
	}
	data["malformedVarUInts"] = malformed
	hashes := []map[string]any{}
	for _, raw := range []string{"", "616263", "00010203", strings.Repeat("ff", 32)} {
		digest := sha256.Sum256(decode(raw))
		double := sha256.Sum256(digest[:])
		hash, err := common.Uint256ParseFromBytes(double[:])
		check(err)
		hashes = append(hashes, map[string]any{"inputHex": raw, "sha256Hex": hex.EncodeToString(digest[:]), "doubleSHA256Hex": hex.EncodeToString(double[:]), "hashDisplayHex": hash.ToHexString(), "keccakWireHex": hex.EncodeToString(ethcrypto.Keccak256(decode(raw)))})
	}
	data["hashes"] = hashes
	merkle := []map[string]any{}
	for _, count := range []int{0, 1, 2, 3, 5, 8} {
		leaves := make([]common.Uint256, count)
		leafHex := make([]string, count)
		for index := range leaves {
			leaves[index] = sha256.Sum256([]byte{byte(index)})
			leafHex[index] = hex.EncodeToString(leaves[index][:])
		}
		root := common.ComputeMerkleRoot(leaves)
		merkle = append(merkle, map[string]any{"leafWireHex": leafHex, "rootHex": root.ToHexString(), "source": "fixed leaves processed by pinned common.ComputeMerkleRoot"})
	}
	data["merkleRoots"] = merkle
	publicKey, err := keypair.DeserializePublicKey(decode("035384561673e76c7e3003e705e4aa7aee67714c8b68d62dd1fb3221f48c5d3da0"))
	check(err)
	// Height 321 and otherwise empty is the original TestHeader_Serialize input.
	// Additional cases exercise hashes, VarBytes lengths and preserved signatures.
	headers := []*types.Header{{Height: 321}}
	for _, size := range []int{1, 253, 65536} {
		headers = append(headers, &types.Header{
			Version: 1, Height: uint32(size), Timestamp: 1700000000,
			PrevBlockHash:    sha256.Sum256([]byte("previous")),
			TransactionsRoot: sha256.Sum256([]byte("transactions")),
			BlockRoot:        sha256.Sum256([]byte("block")), ConsensusData: ^uint64(0),
			ConsensusPayload: []byte(strings.Repeat("x", size)),
			NextBookkeeper:   common.Address{1}, Bookkeepers: []keypair.PublicKey{publicKey},
			SigData: [][]byte{{1, 2, 3}, {4, 5}},
		})
	}
	headerVectors := []map[string]any{}
	for index, header := range headers {
		if _, err := types.HeaderFromRawBytes(header.ToArray()); err != nil {
			panic(err)
		}
		keys := []string{}
		for _, key := range header.Bookkeepers {
			keys = append(keys, hex.EncodeToString(keypair.SerializePublicKey(key)))
		}
		signatures := []string{}
		for _, signature := range header.SigData {
			signatures = append(signatures, hex.EncodeToString(signature))
		}
		headerVectors = append(headerVectors, map[string]any{
			"wireHex": hex.EncodeToString(header.ToArray()), "unsignedHex": hex.EncodeToString(header.ToArrayUnsigned()),
			"hashHex": header.Hash().ToHexString(), "height": header.Height, "version": header.Version,
			"timestamp": header.Timestamp, "consensusData": strconv.FormatUint(header.ConsensusData, 10),
			"previousHashHex": header.PrevBlockHash.ToHexString(), "transactionsRootHex": header.TransactionsRoot.ToHexString(),
			"blockRootHex": header.BlockRoot.ToHexString(), "nextBookkeeperHex": header.NextBookkeeper.ToHexString(),
			"consensusPayloadHex": hex.EncodeToString(header.ConsensusPayload), "bookkeeperHex": keys,
			"signatureHex": signatures, "source": "core/types/header_test.go::TestHeader_Serialize (index 0); additional deterministic cases (index > 0)", "index": index,
		})
	}
	data["headers"] = headerVectors
	transactions := []*types.Transaction{}
	transactionVectors := []map[string]any{}
	for index, kind := range []types.TransactionType{types.InvokeNeo, types.InvokeWasm, types.Deploy} {
		var code types.Payload = &payload.InvokeCode{Code: []byte{0x51}}
		if kind == types.Deploy {
			code, err = payload.NewDeployCode([]byte{0x51}, payload.NEOVM_TYPE, "本体", "1", "author", "email", "description")
			check(err)
		}
		mutable := &types.MutableTransaction{TxType: kind, Nonce: uint32(index + 1), GasPrice: 2500, GasLimit: 20000, Payer: common.Address{1}, Payload: code, ExtraSigners: []common.Address{{2}}}
		tx, err := mutable.IntoImmutable()
		check(err)
		transactions = append(transactions, tx)
		raw := tx.ToArray()
		transactionVectors = append(transactionVectors, map[string]any{"wireHex": hex.EncodeToString(raw), "hashHex": tx.Hash().ToHexString(), "kind": byte(kind), "unsignedHex": hex.EncodeToString(raw[:len(raw)-1]), "source": "fixed fields serialized and parsed by Go MutableTransaction/Transaction"})
	}
	privateKey, err := ethcrypto.HexToECDSA("75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb7cf")
	check(err)
	to := ethcommon.Address{3}
	eip := ethtypes.NewTx(&ethtypes.LegacyTx{Nonce: 1, GasPrice: big.NewInt(2500000000000), Gas: 21000, To: &to, Value: big.NewInt(4)})
	eip, err = ethtypes.SignTx(eip, ethtypes.NewEIP155Signer(big.NewInt(58)), privateKey)
	check(err)
	wrapped, err := types.TransactionFromEIP155(eip)
	check(err)
	transactions = append(transactions, wrapped)
	transactionVectors = append(transactionVectors, map[string]any{"wireHex": hex.EncodeToString(wrapped.ToArray()), "hashHex": wrapped.Hash().ToHexString(), "kind": byte(types.EIP155), "unsignedHex": "", "source": "fixed legacy EIP155 fields signed by Go Ethereum and wrapped by Ontology"})
	data["rawTransactions"] = transactionVectors
	blocks := []map[string]any{}
	for count := 0; count <= len(transactions); count++ {
		block := &types.Block{Header: &types.Header{Height: 321}, Transactions: transactions[:count]}
		block.RebuildMerkleRoot()
		raw := block.ToArray()
		_, err := types.BlockFromRawBytes(raw)
		check(err)
		blocks = append(blocks, map[string]any{"wireHex": hex.EncodeToString(raw), "hashHex": block.Hash().ToHexString(), "transactionCount": count, "transactionsRootHex": block.Header.TransactionsRoot.ToHexString(), "source": "fixed mixed transaction kinds; Go Block.Serialization/Deserialization"})
	}
	data["rawBlocks"] = blocks
	invalidBlocks := []map[string]any{}
	for _, reason := range []string{"duplicateTransaction", "mismatchedTransactionsRoot"} {
		block := &types.Block{Header: &types.Header{Height: 321}, Transactions: transactions[:1]}
		if reason == "duplicateTransaction" {
			block.Transactions = []*types.Transaction{transactions[0], transactions[0]}
			block.RebuildMerkleRoot()
		}
		raw := block.ToArray()
		if _, err := types.BlockFromRawBytes(raw); err == nil {
			panic("Go accepted invalid block")
		}
		invalidBlocks = append(invalidBlocks, map[string]any{"wireHex": hex.EncodeToString(raw), "reason": reason})
	}
	data["invalidBlocks"] = invalidBlocks
	preExecutions := []map[string]any{}
	for _, value := range []any{"", "01", "00", "ff", "8000", "6869", "zz", []any{"01", []any{"ff", ""}}, []any{}} {
		raw, err := json.Marshal(map[string]any{"State": byte(1), "Gas": uint64(9007199254740991), "Result": value})
		check(err)
		var result sdkcommon.PreExecResult
		check(json.Unmarshal(raw, &result))
		preExecutions = append(preExecutions, map[string]any{"json": string(raw), "state": result.State, "gas": strconv.FormatUint(result.Gas, 10), "result": resultVector(result.Result), "source": "fixed input evaluated by SDK PreExecResult.UnmarshalJSON and ResultItem conversion methods"})
	}
	data["preExecutions"] = preExecutions
	precisionJSON := `{"State":1,"Gas":9007199254740993}`
	var precision sdkcommon.PreExecResult
	check(json.Unmarshal([]byte(precisionJSON), &precision))
	if precision.Gas != 9007199254740992 {
		panic("Go precision behavior changed")
	}
	data["preExecutionPrecisionDifference"] = map[string]any{"json": precisionJSON, "observedGoGas": strconv.FormatUint(precision.Gas, 10), "expectedSwiftGas": "9007199254740993", "classification": "intentional fix: Go intermediary float64 loses integer precision"}
	data["chainResults"] = chainResultVectors()
	data["transferRecords"] = transferVectors()
	data["responseValues"] = responseValueVectors()
	data["globalParameters"] = parameterVectors()
	data["nativeAssets"] = assetVectors()
	data["hashStrings"] = hashStringVectors()
	encoded, err := json.MarshalIndent(data, "", "  ")
	check(err)
	check(os.MkdirAll(filepath.Dir(*output), 0755))
	check(os.WriteFile(*output, append(encoded, '\n'), 0644))
	fmt.Printf("Exported OntCore vectors: %d addresses, %d Neo integers, %d VarUInt boundaries\n", len(addresses), len(integers), len(variable))
}
