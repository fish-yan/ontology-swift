// Actual Go Auth/Governance constructors; normal verification never signs in Go.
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
	"github.com/ontio/ontology/common"
	coreSig "github.com/ontio/ontology/core/signature"
	"github.com/ontio/ontology/core/types"
	"github.com/ontio/ontology/core/validation"
	"os"
	"reflect"
	"sort"
)

type record struct {
	ID             string   `json:"id"`
	Operation      string   `json:"operation"`
	Contract       string   `json:"contractHex"`
	Admin          string   `json:"administratorHex"`
	From           string   `json:"fromHex"`
	To             string   `json:"toHex"`
	Role           string   `json:"roleHex"`
	Functions      []string `json:"functionsHex"`
	Identities     []string `json:"identitiesHex"`
	Index          int64    `json:"keyIndex"`
	Period         int64    `json:"period"`
	Level          int64    `json:"level"`
	Peer           string   `json:"peerHex"`
	PeerCost       uint32   `json:"peerCost"`
	StakeCost      uint32   `json:"stakeCost"`
	FeeAddress     string   `json:"feeAddressHex"`
	Profile        string   `json:"profile"`
	Chain          uint32   `json:"chainID"`
	Nonce          uint32   `json:"nonce"`
	Unsigned       string   `json:"unsignedHex"`
	SignedUnsigned string   `json:"signedUnsignedHex"`
	Hash           string   `json:"hashHex"`
}
type fixture struct {
	Revision  string            `json:"goSDKRevision"`
	Source    string            `json:"source"`
	Keys      []string          `json:"publishedTestKeys"`
	Addresses map[string]string `json:"addresses"`
	Versions  map[string]byte   `json:"versions"`
	Opcodes   []int             `json:"legacyPayloadOpcodes"`
	Records   []record          `json:"records"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func raw(s string) []byte { b, e := hex.DecodeString(s); check(e); return b }
func hx(b []byte) string  { return hex.EncodeToString(b) }
func unsigned(t *types.MutableTransaction) string {
	v, e := t.IntoImmutable()
	check(e)
	return hx(v.Raw[:len(v.Raw)-1])
}
func accounts(keys []string) []*sdk.Account {
	a := []*sdk.Account{}
	for _, k := range keys {
		v, e := sdk.NewAccountFromPrivateKey(raw(k), cryptoSig.SHA256withECDSA)
		check(e)
		a = append(a, v)
	}
	return a
}
func signers(r record, a []*sdk.Account) []*sdk.Account {
	if r.Operation == "governance" {
		if r.Profile == "one" || r.Profile == "duplicate" {
			return []*sdk.Account{a[0]}
		}
		return []*sdk.Account{a[2], a[0]}
	}
	switch r.Profile {
	case "one":
		return []*sdk.Account{a[0]}
	case "duplicate":
		return []*sdk.Account{a[0], a[1]}
	default:
		return []*sdk.Account{a[2], a[0], a[1]}
	}
}
func construct(c *sdk.OntologySdk, r record) (*types.MutableTransaction, error) {
	address, e := common.AddressParseFromBytes(raw(r.Contract))
	check(e)
	index := int(r.Index)
	admin, from, to, role := raw(r.Admin), raw(r.From), raw(r.To), raw(r.Role)
	functions := []string{}
	for _, s := range r.Functions {
		functions = append(functions, string(raw(s)))
	}
	ids := [][]byte{}
	for _, s := range r.Identities {
		ids = append(ids, raw(s))
	}
	switch r.Operation {
	case "assignFunctions":
		return c.Native.Auth.NewAssignFuncsToRoleTransaction(500, 20000, address, admin, role, functions, index)
	case "delegate":
		return c.Native.Auth.NewDelegateTransaction(500, 20000, address, from, to, role, int(r.Period), int(r.Level), index)
	case "withdraw":
		return c.Native.Auth.NewWithdrawTransaction(500, 20000, address, from, to, role, index)
	case "assignIdentities":
		return c.Native.Auth.NewAssignOntIDsToRoleTransaction(500, 20000, address, admin, role, ids, index)
	case "transferAdministrator":
		return c.Native.Auth.NewTransferTransaction(500, 20000, address, admin, index)
	case "verifyToken":
		name := ""
		if len(functions) > 0 {
			name = functions[0]
		}
		return c.Native.Auth.NewVerifyTokenTransaction(500, 20000, address, from, name, index)
	case "governance":
		owner, e := common.AddressParseFromBytes(raw(r.FeeAddress))
		check(e)
		return c.Native.Governance.SetFeePercentageTransaction(500, 20000, string(raw(r.Peer)), owner, r.PeerCost, r.StakeCost)
	default:
		panic(r.Operation)
	}
}
func build() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "actual six Auth constructors and current Governance.SetFeePercentageTransaction; published SDK test keys. Reuses core auth/param_test.go foo1/foo2, role, persons 03040506/0708090a, period 86400/level3; random identities replaced by fixed byte ranges. Governance peer from fixed public key; rates fixed and endpoint boundaries generated. All original addresses, versions and opcode table read from SDK exports. Added empty/binary strings, Int64/UInt32 extrema, payer deduplication and Layer2. No Go signatures, nodes or VM execution.", Keys: []string{"75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb7cf", "75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb8cf", "75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb9cf"}, Addresses: map[string]string{"ONT": hx(sdk.ONT_CONTRACT_ADDRESS[:]), "ONG": hx(sdk.ONG_CONTRACT_ADDRESS[:]), "ONTID": hx(sdk.ONT_ID_CONTRACT_ADDRESS[:]), "GlobalParams": hx(sdk.GLOABL_PARAMS_CONTRACT_ADDRESS[:]), "Auth": hx(sdk.AUTH_CONTRACT_ADDRESS[:]), "Governance": hx(sdk.GOVERNANCE_CONTRACT_ADDRESS[:])}, Versions: map[string]byte{"ONT": sdk.ONT_CONTRACT_VERSION, "ONG": sdk.ONG_CONTRACT_VERSION, "ONTID": sdk.ONT_ID_CONTRACT_VERSION, "GlobalParams": sdk.GLOBAL_PARAMS_CONTRACT_VERSION, "Auth": sdk.AUTH_CONTRACT_VERSION, "Governance": sdk.GOVERNANCE_CONTRACT_VERSION}}
	for op, v := range sdk.OPCODE_IN_PAYLOAD {
		if !v {
			panic("unexpected false opcode")
		}
		f.Opcodes = append(f.Opcodes, int(op))
	}
	sort.Ints(f.Opcodes)
	a := accounts(f.Keys)
	ramp := make([]byte, 32)
	for i := range ramp {
		ramp[i] = byte(i)
	}
	inputs := []record{{Contract: hx(sdk.ONT_CONTRACT_ADDRESS[:]), Admin: hx(ramp), From: hx(ramp[:20]), To: hx(bytes.Repeat([]byte{1}, 20)), Role: hx([]byte("role")), Functions: []string{hx([]byte("foo1")), hx([]byte("foo2"))}, Identities: []string{"03040506", "0708090a"}, Index: 1, Period: 86400, Level: 3, Peer: hx([]byte(hx(keypair.SerializePublicKey(a[0].PublicKey)))), PeerCost: 20, StakeCost: 80}, {Contract: hx(make([]byte, 20)), Functions: []string{}, Identities: []string{}}, {Contract: hx(bytes.Repeat([]byte{255}, 20)), Admin: "ff0001", From: "ff00", To: "00ff", Role: hx([]byte("角色\x00😀")), Functions: []string{"ff0001", "", "ff0001"}, Identities: []string{"ff00", "", "ff00"}, Index: -9223372036854775808, Period: 9223372036854775807, Level: -1, Peer: "ff0001", PeerCost: 4294967295, StakeCost: 4294967295}}
	for ii, input := range inputs {
		for _, op := range []string{"assignFunctions", "delegate", "withdraw", "assignIdentities", "transferAdministrator", "verifyToken", "governance"} {
			for _, profile := range []string{"one", "multiple", "duplicate", "layer2"} {
				r := input
				r.ID = fmt.Sprintf("%d-%s-%s", ii, op, profile)
				r.Operation = op
				r.Profile = profile
				r.FeeAddress = hx(a[0].Address[:])
				r.Nonce = uint32(len(f.Records) + 1)
				if profile == "layer2" {
					r.Chain = 1
				}
				c := sdk.NewOntologySdk()
				tx, e := construct(c, r)
				check(e)
				tx.Nonce = r.Nonce
				r.Unsigned = unsigned(tx)
				addresses := []common.Address{}
				for _, s := range signers(r, a) {
					addresses = append(addresses, s.Address)
				}
				check(c.SetSignerAddresses(tx, addresses...))
				r.SignedUnsigned = unsigned(tx)
				v, e := tx.IntoImmutable()
				check(e)
				r.Hash = v.Hash().ToHexString()
				f.Records = append(f.Records, r)
			}
		}
	}
	return f
}
func main() {
	output := flag.String("output", "", "export")
	verify := flag.String("verify", "", "verify frozen")
	swift := flag.String("verify-swift", "", "verify Swift signatures")
	flag.Parse()
	f := build()
	switch {
	case *output != "":
		b, e := json.MarshalIndent(f, "", "  ")
		check(e)
		check(os.WriteFile(*output, append(b, '\n'), 0644))
	case *verify != "":
		var old fixture
		b, e := os.ReadFile(*verify)
		check(e)
		check(json.Unmarshal(b, &old))
		if !reflect.DeepEqual(old, f) {
			panic("native admin fixture changed")
		}
	case *swift != "":
		var out []struct {
			ID       string `json:"id"`
			Unsigned string `json:"unsignedHex"`
			Signed   string `json:"signedHex"`
			Hash     string `json:"hashHex"`
		}
		b, e := os.ReadFile(*swift)
		check(e)
		check(json.Unmarshal(b, &out))
		if len(out) != len(f.Records) {
			panic("incomplete outputs")
		}
		a := accounts(f.Keys)
		for i, o := range out {
			r := f.Records[i]
			if o.ID != r.ID || o.Unsigned != r.Unsigned || o.Hash != r.Hash {
				panic("Swift admin differs: " + r.ID)
			}
			data := raw(o.Signed)
			tx, e := types.TransactionFromRawBytes(data)
			check(e)
			if !bytes.Equal(data, tx.Raw) || !bytes.HasPrefix(data, raw(r.SignedUnsigned)) || tx.Hash().ToHexString() != r.Hash {
				panic("bad preimage")
			}
			ss := signers(r, a)
			if len(tx.Sigs) != len(ss) {
				panic("wrong witness count")
			}
			h := tx.SigHashForChain(r.Chain)
			for j, s := range tx.Sigs {
				if s.M != 1 || len(s.PubKeys) != 1 || len(s.SigData) != 1 || !bytes.Equal(keypair.SerializePublicKey(s.PubKeys[0]), keypair.SerializePublicKey(ss[j].PublicKey)) {
					panic("wrong signer")
				}
				if coreSig.Verify(s.PubKeys[0], h[:], s.SigData[0]) != nil {
					panic("Go signature rejected: " + r.ID)
				}
			}
			if r.Chain == 0 && validation.VerifyTransaction(tx, true) != 0 {
				panic("Go transaction rejected")
			}
		}
	default:
		panic("specify output/verify/verify-swift")
	}
	fmt.Printf("Go checked %d Auth/Governance transactions and native constants\n", len(f.Records))
}
