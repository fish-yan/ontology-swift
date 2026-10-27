// Deterministic GlobalParams protocol oracle; no Go signing or blockchain access.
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
	gp "github.com/ontio/ontology/smartcontract/service/native/global_params"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"
	"sort"
)

type entry struct {
	Key   string `json:"keyHex"`
	Value string `json:"valueHex"`
}
type transaction struct {
	ID             string  `json:"id"`
	Operation      string  `json:"operation"`
	Parameters     []entry `json:"parameters"`
	Address        string  `json:"addressHex"`
	Profile        string  `json:"profile"`
	Chain          uint32  `json:"chainID"`
	Nonce          uint32  `json:"nonce"`
	Unsigned       string  `json:"unsignedHex"`
	SignedUnsigned string  `json:"signedUnsignedHex"`
	Hash           string  `json:"hashHex"`
}
type query struct {
	ID            string   `json:"id"`
	Keys          []string `json:"keysHex"`
	Response      string   `json:"responseJSON"`
	Unsigned      string   `json:"unsignedHex"`
	GoAccepted    bool     `json:"goAccepted"`
	GoPanics      bool     `json:"goPanics"`
	SwiftAccepted bool     `json:"swiftAccepted"`
	Values        []entry  `json:"values"`
}
type sample struct {
	Parameters []entry `json:"observedParameters"`
	Unsigned   string  `json:"unsignedHex"`
}
type fixture struct {
	Revision     string        `json:"goSDKRevision"`
	Source       string        `json:"source"`
	Keys         []string      `json:"publishedTestKeys"`
	Transactions []transaction `json:"transactions"`
	Queries      []query       `json:"queries"`
	Sample       *sample       `json:"actualGoMultiKeySample,omitempty"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func hx(b []byte) string     { return hex.EncodeToString(b) }
func raw(s string) []byte    { b, e := hex.DecodeString(s); check(e); return b }
func pair(k, v string) entry { return entry{hx([]byte(k)), hx([]byte(v))} }
func unsigned(t *types.MutableTransaction) string {
	v, e := t.IntoImmutable()
	check(e)
	return hx(v.Raw[:len(v.Raw)-1])
}
func params(es []entry) gp.Params {
	p := gp.Params{}
	for _, e := range es {
		p.SetParam(gp.Param{Key: string(raw(e.Key)), Value: string(raw(e.Value))})
	}
	return p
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
func signers(r transaction, a []*sdk.Account) []*sdk.Account {
	switch r.Profile {
	case "one":
		return []*sdk.Account{a[0]}
	case "duplicate":
		return []*sdk.Account{a[0], a[1]}
	default:
		return []*sdk.Account{a[2], a[0], a[1]}
	}
}
func construct(c *sdk.OntologySdk, r transaction) (*types.MutableTransaction, error) {
	address, e := common.AddressParseFromBytes(raw(r.Address))
	check(e)
	switch r.Operation {
	case "set":
		p := params(r.Parameters)
		if len(p) <= 1 {
			m := map[string]string{}
			for _, v := range p {
				m[v.Key] = v.Value
			}
			return c.Native.GlobalParams.NewSetGlobalParamsTransaction(500, 20000, m)
		}
		return c.Native.NewNativeInvokeTransaction(500, 20000, 0, sdk.GLOABL_PARAMS_CONTRACT_ADDRESS, gp.SET_GLOBAL_PARAM_NAME, []interface{}{p})
	case "transferAdmin":
		return c.Native.GlobalParams.NewTransferAdminTransaction(500, 20000, address)
	case "acceptAdmin":
		return c.Native.GlobalParams.NewAcceptAdminTransaction(500, 20000, address)
	case "setOperator":
		return c.Native.GlobalParams.NewSetOperatorTransaction(500, 20000, address)
	case "snapshot":
		return c.Native.GlobalParams.NewCreateSnapshotTransaction(500, 20000)
	default:
		panic(r.Operation)
	}
}
func encoded(p gp.Params) string {
	sink := common.NewZeroCopySink(nil)
	p.Serialization(sink)
	return hx(sink.Bytes())
}
func response(binary string, state int) string {
	return fmt.Sprintf(`{"State":%d,"Gas":0,"Result":%q}`, state, binary)
}
func evaluate(c *sdk.OntologySdk, keys []string) (values []entry, accepted, panics bool) {
	defer func() {
		if recover() != nil {
			panics = true
			accepted = false
		}
	}()
	m, e := c.Native.GlobalParams.GetGlobalParams(keys)
	if e != nil {
		return
	}
	values = []entry{}
	for k, v := range m {
		values = append(values, pair(k, v))
	}
	sort.Slice(values, func(i, j int) bool { return values[i].Key < values[j].Key })
	return values, true, false
}
func build() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "actual SDK GlobalParams constructors and GetGlobalParams against local httptest; original TestGlobalParam_GetGlobalParams gasPrice and core TestParams_Serialize_Deserialize key0..9/value0..9. Explicit ordered multi-key inputs use public native constructor plus actual core Params.SetParam; one-key/empty calls use SDK map wrapper directly. One multi-key map wrapper sample is exported once with its observed order, then verified without resampling. Added raw Unicode-distinct/binary keys, repeated keys, count/length/truncation and response boundaries. No Go signatures, node or VM execution.", Keys: []string{"75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb7cf", "75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb8cf", "75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb9cf"}}
	a := accounts(f.Keys)
	inputs := [][]entry{{pair("gasPrice", "500")}, {}, {pair("gasPrice", "500"), pair("e\u0301", "first"), pair("é", "second"), pair("gasPrice", "501"), {Key: "ff00", Value: "00ff"}}}
	for ii, input := range inputs {
		for _, op := range []string{"set", "transferAdmin", "acceptAdmin", "setOperator", "snapshot"} {
			for _, profile := range []string{"one", "multiple", "duplicate", "layer2"} {
				r := transaction{ID: fmt.Sprintf("%d-%s-%s", ii, op, profile), Operation: op, Parameters: input, Address: hx(a[0].Address[:]), Profile: profile, Nonce: uint32(len(f.Transactions) + 1)}
				if ii == 1 {
					r.Address = hx(make([]byte, 20))
				}
				if ii == 2 {
					r.Address = hx(bytes.Repeat([]byte{255}, 20))
				}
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
				f.Transactions = append(f.Transactions, r)
			}
		}
	}
	original := gp.Params{}
	for i := 0; i < 10; i++ {
		original.SetParam(gp.Param{Key: fmt.Sprintf("key%d", i), Value: fmt.Sprintf("value%d", i)})
	}
	valid := encoded(gp.Params{{Key: "gasPrice", Value: "500"}})
	duplicate := encoded(gp.Params{{Key: "gasPrice", Value: "first"}, {Key: "gasPrice", Value: "last"}, {Key: string([]byte{255, 0}), Value: string([]byte{0, 255})}})
	specs := []struct {
		id, res string
		reject  bool
	}{{"valid", response(valid, 1), false}, {"core-original", response(encoded(original), 1), false}, {"duplicates-binary", response(duplicate, 1), false}, {"empty", response("00", 1), false}, {"sign-extended-count", response("020100"+valid[4:], 1), false}, {"trailing", response(valid+"00", 1), true}, {"truncated-count", response("01", 1), true}, {"truncated-key", response("01010561", 1), true}, {"truncated-value", response("01010867617350726963650561", 1), true}, {"irregular-key-length", response("0101fd01006100", 1), true}, {"negative-count", response("01ff", 1), true}, {"max-count", response("09ffffffffffffffff00", 1), true}, {"overflow-count", response("09000000000000000001", 1), true}, {"invalid-hex", response("0g", 1), true}, {"fault", response(valid, 0), true}, {"missing", `{"State":1,"Gas":0}`, true}, {"null", `{"State":1,"Gas":0,"Result":null}`, true}, {"array", `{"State":1,"Gas":0,"Result":[]}`, true}}
	for ki, requested := range [][]string{{"gasPrice", "key1", string([]byte{255, 0}), "missing", "gasPrice"}, {}} {
		keysHex := []string{}
		for _, k := range requested {
			keysHex = append(keysHex, hx([]byte(k)))
		}
		for _, spec := range specs {
			r := query{ID: fmt.Sprintf("%d-%s", ki, spec.id), Keys: keysHex, Response: spec.res}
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
				fmt.Fprintf(w, `{"id":%q,"error":0,"result":%s}`, body.ID, spec.res)
			}))
			c := sdk.NewOntologySdk()
			c.NewRpcClient().SetAddress(server.URL).SetHttpClient(server.Client())
			r.Values, r.GoAccepted, r.GoPanics = evaluate(c, requested)
			server.Close()
			if captured == nil {
				panic("missing request")
			}
			r.Unsigned = unsigned(captured)
			r.SwiftAccepted = r.GoAccepted && !spec.reject
			f.Queries = append(f.Queries, r)
		}
	}
	return f
}
func sampleMap() sample {
	base := []entry{pair("alpha", "a"), pair("gasPrice", "500"), pair("zeta", "z")}
	m := map[string]string{}
	for _, p := range base {
		m[string(raw(p.Key))] = string(raw(p.Value))
	}
	c := sdk.NewOntologySdk()
	tx, e := c.Native.GlobalParams.NewSetGlobalParamsTransaction(500, 20000, m)
	check(e)
	tx.Nonce = 900
	sample_ := sample{Unsigned: unsigned(tx)}
	for _, order := range [][]int{{0, 1, 2}, {0, 2, 1}, {1, 0, 2}, {1, 2, 0}, {2, 0, 1}, {2, 1, 0}} {
		es := []entry{base[order[0]], base[order[1]], base[order[2]]}
		r := transaction{Operation: "set", Parameters: es, Address: hx(make([]byte, 20))}
		candidate, e := construct(c, r)
		check(e)
		candidate.Nonce = 900
		if unsigned(candidate) == sample_.Unsigned {
			sample_.Parameters = es
			return sample_
		}
	}
	panic("unknown map wrapper encoding")
}
func verifySample(s *sample) {
	if s == nil || len(s.Parameters) != 3 {
		panic("missing map sample")
	}
	expected := map[string]string{hx([]byte("alpha")): hx([]byte("a")), hx([]byte("gasPrice")): hx([]byte("500")), hx([]byte("zeta")): hx([]byte("z"))}
	for _, p := range s.Parameters {
		if expected[p.Key] != p.Value {
			panic("map sample changed")
		}
		delete(expected, p.Key)
	}
	if len(expected) != 0 {
		panic("incomplete map sample")
	}
	tx, e := construct(sdk.NewOntologySdk(), transaction{Operation: "set", Parameters: s.Parameters, Address: hx(make([]byte, 20))})
	check(e)
	tx.Nonce = 900
	if unsigned(tx) != s.Unsigned {
		panic("map sample bytes changed")
	}
}
func main() {
	output := flag.String("output", "", "export incl actual map sample")
	verify := flag.String("verify", "", "verify frozen")
	swift := flag.String("verify-swift", "", "verify Swift signatures/results")
	flag.Parse()
	f := build()
	switch {
	case *output != "":
		s := sampleMap()
		f.Sample = &s
		verifySample(f.Sample)
		b, e := json.MarshalIndent(f, "", "  ")
		check(e)
		check(os.WriteFile(*output, append(b, '\n'), 0644))
	case *verify != "":
		var old fixture
		b, e := os.ReadFile(*verify)
		check(e)
		check(json.Unmarshal(b, &old))
		verifySample(old.Sample)
		old.Sample = nil
		if !reflect.DeepEqual(old, f) {
			panic("global fixture changed")
		}
	case *swift != "":
		var out struct {
			Transactions []struct {
				ID       string `json:"id"`
				Unsigned string `json:"unsignedHex"`
				Signed   string `json:"signedHex"`
				Hash     string `json:"hashHex"`
			} `json:"transactions"`
			Queries []struct {
				ID       string  `json:"id"`
				Unsigned string  `json:"unsignedHex"`
				Accepted bool    `json:"accepted"`
				Values   []entry `json:"values"`
			} `json:"queries"`
		}
		b, e := os.ReadFile(*swift)
		check(e)
		check(json.Unmarshal(b, &out))
		if len(out.Transactions) != len(f.Transactions) || len(out.Queries) != len(f.Queries) {
			panic("incomplete outputs")
		}
		a := accounts(f.Keys)
		for i, o := range out.Transactions {
			r := f.Transactions[i]
			if o.ID != r.ID || o.Unsigned != r.Unsigned || o.Hash != r.Hash {
				panic("Swift transaction differs: " + r.ID)
			}
			data := raw(o.Signed)
			tx, e := types.TransactionFromRawBytes(data)
			check(e)
			if !bytes.Equal(data, tx.Raw) || !bytes.HasPrefix(data, raw(r.SignedUnsigned)) || tx.Hash().ToHexString() != r.Hash {
				panic("bad preimage")
			}
			ss := signers(r, a)
			if len(tx.Sigs) != len(ss) {
				panic("wrong witnesses")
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
		for i, o := range out.Queries {
			r := f.Queries[i]
			if o.ID != r.ID || o.Unsigned != r.Unsigned || o.Accepted != r.SwiftAccepted || (o.Accepted && !reflect.DeepEqual(o.Values, r.Values)) {
				panic("Swift query differs: " + r.ID)
			}
		}
	default:
		panic("specify output/verify/verify-swift")
	}
	fmt.Printf("Go checked %d GlobalParams transactions and %d queries\n", len(f.Transactions), len(f.Queries))
}
