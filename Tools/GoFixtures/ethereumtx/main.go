// -output freezes signatures explicitly; verification never signs or resamples.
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
	"strings"

	ethcommon "github.com/ethereum/go-ethereum/common"
	ethtypes "github.com/ethereum/go-ethereum/core/types"
	"github.com/ethereum/go-ethereum/crypto"
	"github.com/ethereum/go-ethereum/rlp"
	sdk "github.com/ontio/ontology-go-sdk"
	"github.com/ontio/ontology/common"
	"github.com/ontio/ontology/core/types"
)

type record struct {
	ID           string    `json:"id"`
	RLP          string    `json:"rlpHex"`
	Raw          string    `json:"transactionHex"`
	Valid        bool      `json:"swiftValid"`
	GoValid      bool      `json:"goValid"`
	Error        string    `json:"goError,omitempty"`
	MutableError string    `json:"goMutableSerializationError,omitempty"`
	Expected     *metadata `json:"expected,omitempty"`
}
type metadata struct {
	Nonce        uint32   `json:"nonce"`
	GasPrice     uint64   `json:"gasPrice"`
	GasPriceWei  string   `json:"gasPriceWei"`
	GasLimit     uint64   `json:"gasLimit"`
	Destination  string   `json:"destinationWireHex"`
	Amount       string   `json:"amount"`
	Data         string   `json:"callDataHex"`
	Chain        string   `json:"chainID"`
	Protected    bool     `json:"replayProtected"`
	Sender       string   `json:"senderWireHex"`
	Public       string   `json:"publicKeyHex"`
	Hash         string   `json:"hashHex"`
	HashWire     string   `json:"hashWireHex"`
	Digest       string   `json:"signatureDigestWireHex"`
	UnsignedHash string   `json:"ontologySigningHashWireHex"`
	Domains      []domain `json:"domains"`
}
type domain struct {
	ID   uint32 `json:"chainID"`
	Hash string `json:"hashWireHex"`
}
type fixture struct {
	Revision string   `json:"goSDKRevision"`
	Source   string   `json:"source"`
	Records  []record `json:"records"`
}
type output struct {
	ID       string   `json:"id"`
	Raw      string   `json:"transactionHex"`
	RLP      string   `json:"rlpHex"`
	Metadata metadata `json:"metadata"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func hx(b []byte) string  { return hex.EncodeToString(b) }
func raw(s string) []byte { b, e := hex.DecodeString(s); check(e); return b }
func number(s string) *big.Int {
	n, ok := new(big.Int).SetString(s, 10)
	if !ok {
		panic(s)
	}
	return n
}
func wrap(encoded []byte) []byte {
	sink := common.NewZeroCopySink([]byte{0, byte(types.EIP155)})
	sink.WriteVarBytes(encoded)
	return sink.Bytes()
}

// Preserve the actual pinned Ontology behavior, including its chain-zero panic.
func inspect(b []byte) (result *metadata, err error) {
	defer func() {
		if p := recover(); p != nil {
			result = nil
			err = fmt.Errorf("Go panic: %v", p)
		}
	}()
	tx, e := types.TransactionFromRawBytes(b)
	if e != nil {
		return nil, e
	}
	eth, e := tx.GetEIP155Tx()
	if e != nil {
		return nil, e
	}
	m, e := inspectEthereum(eth)
	if e != nil {
		return nil, e
	}
	for i, id := range []uint32{0, 1, 4294967295} {
		if id == 0 {
			panicked := func() (yes bool) {
				defer func() {
					if recover() != nil {
						yes = true
					}
				}()
				tx.SigHashForChain(0)
				return false
			}()
			if !panicked {
				panic("expected pinned Go zero-domain panic disappeared")
			}
		} else {
			h := tx.SigHashForChain(id)
			if hx(h[:]) != m.Domains[i].Hash {
				panic("Go chain-domain mismatch")
			}
		}
	}
	if m.Sender != hx(tx.Payer[:]) || m.Nonce != tx.Nonce || m.GasPrice != tx.GasPrice || m.Hash != tx.Hash().ToHexString() {
		panic("Ontology fields disagree")
	}
	return m, nil
}

// The mature EIP155 signer supplies the missing zero-chain behavior without
// modifying the reference SDK or replacing the cryptographic implementation.
func compatibleSigner(chain *big.Int) ethtypes.Signer {
	if chain.Sign() == 0 {
		return ethtypes.NewEIP155Signer(chain)
	}
	return types.NewEvmSigner(chain)
}
func inspectEthereum(eth *ethtypes.Transaction) (*metadata, error) {
	signer := compatibleSigner(eth.ChainId())
	digest := signer.Hash(eth)
	if !eth.Protected() {
		digest = ethtypes.HomesteadSigner{}.Hash(eth)
	}
	from, e := signer.Sender(eth)
	if e != nil {
		return nil, e
	}
	v, r, s := eth.RawSignatureValues()
	rec := new(big.Int)
	if eth.Protected() {
		rec.Sub(v, new(big.Int).Mul(eth.ChainId(), big.NewInt(2)))
		rec.Sub(rec, big.NewInt(35))
	} else {
		rec.Sub(v, big.NewInt(27))
	}
	sig := make([]byte, 65)
	r.FillBytes(sig[:32])
	s.FillBytes(sig[32:64])
	sig[64] = byte(rec.Uint64())
	pub, e := crypto.Ecrecover(digest[:], sig)
	if e != nil {
		return nil, e
	}
	if eth.Nonce() > 4294967295 || !eth.GasPrice().IsUint64() || eth.GasPrice().Uint64()%1000000000 != 0 {
		return nil, fmt.Errorf("Ontology field range")
	}
	hash := common.Uint256(eth.Hash())
	m := &metadata{Nonce: uint32(eth.Nonce()), GasPrice: eth.GasPrice().Uint64() / 1000000000, GasPriceWei: eth.GasPrice().String(), GasLimit: eth.Gas(), Amount: eth.Value().String(), Data: hx(eth.Data()), Chain: eth.ChainId().String(), Protected: eth.Protected(), Sender: hx(from[:]), Public: hx(pub), Hash: hash.ToHexString(), HashWire: hx(eth.Hash().Bytes()), Digest: hx(digest[:]), UnsignedHash: hx(signer.Hash(eth).Bytes())}
	if eth.To() != nil {
		m.Destination = hx(eth.To().Bytes())
	}
	for _, id := range []uint32{0, 1, 4294967295} {
		h := compatibleSigner(new(big.Int).SetUint64(uint64(id))).Hash(eth)
		m.Domains = append(m.Domains, domain{id, hx(h[:])})
	}
	return m, nil
}
func export() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "derived fixed legacy EIP155/Homestead transactions using public test secret scalar 1; signed by pinned go-ethereum only on explicit -output; actual Ontology parser, sender, fields, hashes, chain-domain digests and GetMutableTx/GetTxData outcomes; added malformed RLP/signature/nonce/price boundaries; recorded Ontology NewPragueSigner chain-zero panic, using mature go-ethereum EIP155Signer reference for zero-chain/Homestead and chain-domain 0 without patching SDK"}
	key, e := crypto.ToECDSA(append(make([]byte, 31), 1))
	check(e)
	addr := ethcommon.BytesToAddress(bytes.Repeat([]byte{0x21}, 20))
	add := func(id string, b []byte, valid bool) {
		r := record{ID: id, RLP: hx(b), Raw: hx(wrap(b)), Valid: valid}
		r.Expected, e = inspect(wrap(b))
		r.GoValid = e == nil
		if e != nil {
			r.Error = e.Error()
		}
		if r.GoValid != valid {
			if valid && (id == "chain-0" || id == "homestead") {
				var tx ethtypes.Transaction
				check(rlp.DecodeBytes(b, &tx))
				r.Expected, e = inspectEthereum(&tx)
				check(e)
			} else {
				panic("Go validity differs: " + id + " " + r.Error)
			}
		}
		if r.GoValid {
			mutable, e := sdk.NewOntologySdk().GetMutableTx(r.Raw)
			check(e)
			_, e = sdk.NewOntologySdk().GetTxData(mutable)
			if e != nil {
				r.MutableError = e.Error()
			}
		}
		f.Records = append(f.Records, r)
	}
	sign := func(id, chain string, protected bool, nonce uint64, price *big.Int, gas uint64, to *ethcommon.Address, amount *big.Int, data []byte, valid bool) {
		legacy := &ethtypes.LegacyTx{Nonce: nonce, GasPrice: price, Gas: gas, To: to, Value: amount, Data: data}
		tx := ethtypes.NewTx(legacy)
		signer := compatibleSigner(number(chain))
		digest := signer.Hash(tx)
		if !protected {
			digest = ethtypes.HomesteadSigner{}.Hash(tx)
		}
		signature, e := crypto.Sign(digest[:], key)
		check(e)
		legacy.R = new(big.Int).SetBytes(signature[:32])
		legacy.S = new(big.Int).SetBytes(signature[32:64])
		legacy.V = big.NewInt(int64(signature[64]) + 27)
		if protected {
			legacy.V.Add(number(chain), number(chain))
			legacy.V.Add(legacy.V, big.NewInt(35+int64(signature[64])))
		}
		b, e := rlp.EncodeToBytes(ethtypes.NewTx(legacy))
		check(e)
		add(id, b, valid)
	}
	for _, chain := range []string{"0", "1", "58", "5851", "4294967295", "340282366920938463463374607431768211455"} {
		sign("chain-"+chain, chain, true, 7, big.NewInt(500000000000), 21000, &addr, big.NewInt(123456789), []byte{0, 1, 255}, true)
	}
	sign("homestead", "0", false, 0, big.NewInt(1000000000), 21000, &addr, big.NewInt(0), nil, true)
	sign("creation", "58", true, 0, big.NewInt(0), 0, nil, big.NewInt(0), bytes.Repeat([]byte{0xab}, 56), true)
	sign("maximum-fields", "58", true, 4294967295, number("18446744073000000000"), 18446744073709551615, &addr, number("115792089237316195423570985008687907853269984665640564039457584007913129639937"), bytes.Repeat([]byte{0x80}, 256), true)
	sign("nonce-overflow", "58", true, 4294967296, big.NewInt(1000000000), 21000, &addr, big.NewInt(1), nil, false)
	sign("price-unit", "58", true, 0, big.NewInt(1), 21000, &addr, big.NewInt(1), nil, false)
	sign("price-overflow", "58", true, 0, number("18446744074000000000"), 21000, &addr, big.NewInt(1), nil, false)
	base := raw(f.Records[1].RLP)
	var fields []rlp.RawValue
	check(rlp.DecodeBytes(base, &fields))
	change := func(id string, index int, value interface{}, valid bool) {
		copyFields := append([]rlp.RawValue{}, fields...)
		encoded, e := rlp.EncodeToBytes(value)
		check(e)
		copyFields[index] = encoded
		b, e := rlp.EncodeToBytes(copyFields)
		check(e)
		add(id, b, valid)
	}
	change("zero-r", 7, big.NewInt(0), false)
	change("zero-s", 8, big.NewInt(0), false)
	var s big.Int
	check(rlp.DecodeBytes(fields[8], &s))
	high := new(big.Int).Sub(crypto.S256().Params().N, &s)
	change("high-s", 8, high, false)
	for _, v := range []int64{0, 1, 29, 34} {
		change(fmt.Sprintf("invalid-v-%d", v), 6, big.NewInt(v), false)
	}
	var v big.Int
	check(rlp.DecodeBytes(fields[6], &v))
	// chain 1 has v=37 or 38; switch explicitly, preserving valid recovery.
	check(rlp.DecodeBytes(fields[6], &v))
	if v.Int64() == 37 {
		v.SetInt64(38)
	} else {
		v.SetInt64(37)
	}
	change("recovery-parity", 6, &v, true)
	change("short-destination", 3, make([]byte, 19), false)
	bad := append([]rlp.RawValue{}, fields...)
	bad[0] = []byte{0}
	b, e := rlp.EncodeToBytes(bad)
	check(e)
	add("zero-integer-byte", b, false)
	bad = append([]rlp.RawValue{}, fields...)
	bad[0] = []byte{0x81, 7}
	b, e = rlp.EncodeToBytes(bad)
	check(e)
	add("nonminimal-byte-string", b, false)
	bad = append([]rlp.RawValue{}, fields...)
	bad[0] = []byte{0x82, 0, 7}
	b, e = rlp.EncodeToBytes(bad)
	check(e)
	add("leading-zero-integer", b, false)
	bad = append([]rlp.RawValue{}, fields...)
	bad[0] = []byte{0xc0}
	b, e = rlp.EncodeToBytes(bad)
	check(e)
	add("nested-list", b, false)
	b, e = rlp.EncodeToBytes(fields[:8])
	check(e)
	add("missing-field", b, false)
	b, e = rlp.EncodeToBytes(append(fields, []byte{0x80}))
	check(e)
	add("extra-field", b, false)
	add("rlp-trailing", append(append([]byte{}, base...), 0), false)
	add("rlp-truncated", base[:len(base)-1], false)
	add("rlp-long-leading-zero", append([]byte{0xf9, 0, base[1]}, base[2:]...), false)
	typed := ethtypes.NewTx(&ethtypes.DynamicFeeTx{ChainID: big.NewInt(58), GasTipCap: big.NewInt(0), GasFeeCap: big.NewInt(1000000000), Gas: 21000, To: &addr, Value: big.NewInt(1)})
	signed, e := ethtypes.SignTx(typed, types.NewEvmSigner(big.NewInt(58)), key)
	check(e)
	b, e = rlp.EncodeToBytes(signed)
	check(e)
	add("typed-transaction", b, false)
	r := f.Records[1]
	r.ID = "ontology-trailing"
	r.Raw = hx(append(raw(r.Raw), 0))
	r.Valid = false
	r.Expected = nil
	f.Records = append(f.Records, r)
	return f
}
func load(path string) fixture {
	b, e := os.ReadFile(path)
	check(e)
	var f fixture
	check(json.Unmarshal(b, &f))
	return f
}
func verify(f fixture) {
	if f.Revision != "7be3a87f67896f1f18a0c404107896d244d00f4a" || len(f.Records) != 32 {
		panic("fixture coverage changed")
	}
	validIDs := []string{"chain-0", "chain-1", "chain-58", "chain-5851", "chain-4294967295", "chain-340282366920938463463374607431768211455", "homestead", "creation", "maximum-fields", "recovery-parity"}
	invalidIDs := []string{"nonce-overflow", "price-unit", "price-overflow", "zero-r", "zero-s", "high-s", "invalid-v-0", "invalid-v-1", "invalid-v-29", "invalid-v-34", "short-destination", "zero-integer-byte", "nonminimal-byte-string", "leading-zero-integer", "nested-list", "missing-field", "extra-field", "rlp-trailing", "rlp-truncated", "rlp-long-leading-zero", "typed-transaction", "ontology-trailing"}
	flags := map[string]bool{}
	for _, id := range validIDs {
		flags[id] = true
	}
	for _, id := range invalidIDs {
		flags[id] = false
	}
	byID := map[string]record{}
	for _, r := range f.Records {
		byID[r.ID] = r
	}
	key, e := crypto.ToECDSA(append(make([]byte, 31), 1))
	check(e)
	fixedPublic := hx(crypto.FromECDSAPub(&key.PublicKey))
	var base []rlp.RawValue
	check(rlp.DecodeBytes(raw(byID["chain-1"].RLP), &base))
	mutated := map[string][]byte{}
	change := func(id string, index int, value interface{}) {
		p := append([]rlp.RawValue{}, base...)
		b, e := rlp.EncodeToBytes(value)
		check(e)
		p[index] = b
		b, e = rlp.EncodeToBytes(p)
		check(e)
		mutated[id] = b
	}
	change("zero-r", 7, big.NewInt(0))
	change("zero-s", 8, big.NewInt(0))
	var ss big.Int
	check(rlp.DecodeBytes(base[8], &ss))
	change("high-s", 8, new(big.Int).Sub(crypto.S256().Params().N, &ss))
	for _, v := range []int64{0, 1, 29, 34} {
		change(fmt.Sprintf("invalid-v-%d", v), 6, big.NewInt(v))
	}
	change("short-destination", 3, make([]byte, 19))
	var parity big.Int
	check(rlp.DecodeBytes(base[6], &parity))
	if parity.Int64() == 37 {
		parity.SetInt64(38)
	} else {
		parity.SetInt64(37)
	}
	change("recovery-parity", 6, &parity)
	for id, b := range map[string][]byte{"zero-integer-byte": {0}, "nonminimal-byte-string": {0x81, 7}, "leading-zero-integer": {0x82, 0, 7}, "nested-list": {0xc0}} {
		p := append([]rlp.RawValue{}, base...)
		p[0] = b
		encoded, e := rlp.EncodeToBytes(p)
		check(e)
		mutated[id] = encoded
	}
	b, e := rlp.EncodeToBytes(base[:8])
	check(e)
	mutated["missing-field"] = b
	b, e = rlp.EncodeToBytes(append(append([]rlp.RawValue{}, base...), []byte{0x80}))
	check(e)
	mutated["extra-field"] = b
	original := raw(byID["chain-1"].RLP)
	mutated["rlp-trailing"] = append(append([]byte{}, original...), 0)
	mutated["rlp-truncated"] = original[:len(original)-1]
	mutated["rlp-long-leading-zero"] = append([]byte{0xf9, 0, original[1]}, original[2:]...)
	seen := map[string]bool{}
	for _, r := range f.Records {
		if seen[r.ID] {
			panic("duplicate fixture")
		}
		want, ok := flags[r.ID]
		if !ok || want != r.Valid {
			panic("unexpected case/validity " + r.ID)
		}
		expectedGo := want && r.ID != "chain-0" && r.ID != "homestead"
		if r.ID == "ontology-trailing" {
			expectedGo = true
		}
		if r.GoValid != expectedGo {
			panic("unexpected Go acceptance " + r.ID)
		}
		if b, ok := mutated[r.ID]; ok && !bytes.Equal(b, raw(r.RLP)) {
			panic("malformed input changed " + r.ID)
		}
		if r.ID == "ontology-trailing" {
			if r.Raw != hx(append(raw(byID["chain-1"].Raw), 0)) {
				panic("trailing vector changed")
			}
		} else if r.Raw != hx(wrap(raw(r.RLP))) {
			panic("wrong Ontology framing")
		}
		if r.ID == "nonce-overflow" || r.ID == "price-unit" || r.ID == "price-overflow" || r.ID == "typed-transaction" {
			var tx ethtypes.Transaction
			check(rlp.DecodeBytes(raw(r.RLP), &tx))
			sender, e := compatibleSigner(big.NewInt(58)).Sender(&tx)
			check(e)
			if sender != crypto.PubkeyToAddress(key.PublicKey) || tx.ChainId().String() != "58" || tx.Gas() != 21000 || tx.To() == nil || hx(tx.To().Bytes()) != strings.Repeat("21", 20) || tx.Value().Cmp(big.NewInt(1)) != 0 || len(tx.Data()) != 0 {
				panic("fixed invalid-case inputs changed")
			}
			switch r.ID {
			case "nonce-overflow":
				if tx.Nonce() != 4294967296 || tx.GasPrice().String() != "1000000000" {
					panic("nonce boundary changed")
				}
			case "price-unit":
				if tx.Nonce() != 0 || tx.GasPrice().String() != "1" {
					panic("price unit boundary changed")
				}
			case "price-overflow":
				if tx.Nonce() != 0 || tx.GasPrice().String() != "18446744074000000000" {
					panic("price overflow boundary changed")
				}
			case "typed-transaction":
				if tx.Type() != ethtypes.DynamicFeeTxType || tx.Nonce() != 0 || tx.GasFeeCap().String() != "1000000000" || tx.GasTipCap().Sign() != 0 {
					panic("typed transaction changed")
				}
			}
		}
		seen[r.ID] = true
		m, e := inspect(raw(r.Raw))
		if (e == nil) != r.GoValid {
			panic("Go validity changed " + r.ID)
		}
		if !r.GoValid && (e == nil || e.Error() != r.Error) {
			panic("Go error changed")
		}
		if r.GoValid {
			mutable, err := sdk.NewOntologySdk().GetMutableTx(r.Raw)
			check(err)
			_, err = sdk.NewOntologySdk().GetTxData(mutable)
			if err == nil || err.Error() != r.MutableError {
				panic("pinned Go mutable serialization behavior changed")
			}
		}
		if r.Valid && !r.GoValid {
			var tx ethtypes.Transaction
			check(rlp.DecodeBytes(raw(r.RLP), &tx))
			m, e = inspectEthereum(&tx)
			check(e)
		}
		if r.Valid {
			if r.ID != "recovery-parity" && m.Public != fixedPublic {
				panic("fixed signer changed")
			}
			if strings.HasPrefix(r.ID, "chain-") {
				if m.Chain != strings.TrimPrefix(r.ID, "chain-") || m.Nonce != 7 || m.GasPriceWei != "500000000000" || m.GasLimit != 21000 || m.Destination != strings.Repeat("21", 20) || m.Amount != "123456789" || m.Data != "0001ff" || !m.Protected {
					panic("fixed chain inputs changed")
				}
			}
			if r.ID == "homestead" && (m.Chain != "0" || m.Protected || m.Nonce != 0 || m.GasPriceWei != "1000000000" || m.Amount != "0" || m.Data != "") {
				panic("Homestead inputs changed")
			}
			if r.ID == "creation" && (m.Destination != "" || m.Chain != "58" || m.GasLimit != 0 || m.GasPriceWei != "0" || m.Data != strings.Repeat("ab", 56)) {
				panic("creation inputs changed")
			}
			if r.ID == "maximum-fields" && (m.Nonce != 4294967295 || m.GasPriceWei != "18446744073000000000" || m.GasLimit != 18446744073709551615 || m.Amount != "115792089237316195423570985008687907853269984665640564039457584007913129639937" || m.Data != strings.Repeat("80", 256)) {
				panic("maximum fields changed")
			}
		}
		if r.Valid && !reflect.DeepEqual(m, r.Expected) {
			panic("Go fields changed " + r.ID)
		}
	}
}
func main() {
	out := flag.String("output", "", "explicitly freeze signatures")
	fixed := flag.String("verify", "", "verify frozen input without signing")
	swift := flag.String("verify-swift", "", "verify actual Swift output")
	flag.Parse()
	if *out != "" {
		f := export()
		b, e := json.MarshalIndent(f, "", "  ")
		check(e)
		check(os.WriteFile(*out, append(b, '\n'), 0644))
		fmt.Println("exported", len(f.Records))
		return
	}
	f := load("../../Tests/OntMigrationTests/Fixtures/ethereum-transactions.json")
	verify(f)
	if *fixed != "" {
		actual := load(*fixed)
		if !reflect.DeepEqual(actual, f) {
			panic("frozen input differs")
		}
		fmt.Printf("Go verified %d frozen Ethereum cases without signing\n", len(f.Records))
		return
	}
	if *swift != "" {
		b, e := os.ReadFile(*swift)
		check(e)
		var actual []output
		check(json.Unmarshal(b, &actual))
		expected := map[string]record{}
		for _, r := range f.Records {
			if r.Valid {
				expected[r.ID] = r
			}
		}
		if len(actual) != len(expected) {
			panic("incomplete actual Swift output")
		}
		for _, r := range actual {
			want, ok := expected[r.ID]
			if !ok || r.Raw != want.Raw || r.RLP != want.RLP || !reflect.DeepEqual(&r.Metadata, want.Expected) {
				panic("Swift Ethereum mismatch " + r.ID)
			}
			m, e := inspect(raw(r.Raw))
			if !want.GoValid {
				var tx ethtypes.Transaction
				check(rlp.DecodeBytes(raw(r.RLP), &tx))
				m, e = inspectEthereum(&tx)
			}
			check(e)
			if !reflect.DeepEqual(m, &r.Metadata) {
				panic("Go rejected Swift Ethereum fields")
			}
			delete(expected, r.ID)
		}
		fmt.Printf("Go reference checked %d actual Swift Ethereum results (8 accepted by Ontology core; 2 chain-zero/Homestead via mature EIP155 signer)\n", len(actual))
		return
	}
	panic("specify -output, -verify or -verify-swift")
}
