// Pure Go constructors and encoders; fresh signatures come from Swift only.
package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	base58 "github.com/itchyny/base58-go"
	"github.com/ontio/ontology-crypto/keypair"
	cryptoSig "github.com/ontio/ontology-crypto/signature"
	sdk "github.com/ontio/ontology-go-sdk"
	"github.com/ontio/ontology/common"
	coreSig "github.com/ontio/ontology/core/signature"
	"github.com/ontio/ontology/core/types"
	"github.com/ontio/ontology/core/validation"
	"github.com/ontio/ontology/smartcontract/service/native/ontid"
	"math/big"
	"os"
	"reflect"
)

type member struct {
	Identity *string `json:"identityHex,omitempty"`
	Group    *group  `json:"group,omitempty"`
}
type group struct {
	Members   []member `json:"members"`
	Threshold uint64   `json:"threshold"`
}
type participant struct {
	Identity string `json:"identityHex"`
	Index    uint32 `json:"keyIndex"`
}
type encoding struct {
	ID       string `json:"id"`
	Group    group  `json:"group"`
	Accepted bool   `json:"goAccepted"`
	Bytes    string `json:"encodedHex"`
}
type participantEncoding struct {
	ID           string        `json:"id"`
	Participants []participant `json:"participants"`
	Bytes        string        `json:"encodedHex"`
}
type record struct {
	ID               string        `json:"id"`
	Operation        string        `json:"operation"`
	Identity         string        `json:"identityHex"`
	Group            group         `json:"group"`
	Participants     []participant `json:"participants"`
	Index            uint32        `json:"index"`
	PublicKey        string        `json:"publicKeyHex"`
	Controller       string        `json:"controllerHex"`
	Profile          string        `json:"profile"`
	Nonce            uint32        `json:"nonce"`
	Chain            uint32        `json:"chainID"`
	Unsigned         string        `json:"unsignedHex"`
	SignedUnsigned   string        `json:"signedUnsignedHex"`
	Hash             string        `json:"hashHex"`
	OriginalUnsigned string        `json:"originalGoUnsignedHex,omitempty"`
}
type fixture struct {
	Revision     string                `json:"goSDKRevision"`
	CoreSource   string                `json:"coreTestSource"`
	Source       string                `json:"source"`
	Keys         []string              `json:"publishedTestKeys"`
	Groups       []encoding            `json:"groupVectors"`
	Participants []participantEncoding `json:"participantVectors"`
	Records      []record              `json:"records"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func hx(b []byte) string       { return hex.EncodeToString(b) }
func raw(s string) []byte      { b, e := hex.DecodeString(s); check(e); return b }
func identity(s string) member { v := hx([]byte(s)); return member{Identity: &v} }
func goGroup(g group) *ontid.Group {
	r := &ontid.Group{Threshold: uint(g.Threshold), Members: []interface{}{}}
	for _, m := range g.Members {
		if m.Identity != nil {
			r.Members = append(r.Members, raw(*m.Identity))
		} else if m.Group != nil {
			r.Members = append(r.Members, goGroup(*m.Group))
		} else {
			panic("bad member")
		}
	}
	return r
}
func participants(p []participant) []ontid.Signer {
	r := []ontid.Signer{}
	for _, v := range p {
		r = append(r, ontid.Signer{Id: raw(v.Identity), Index: v.Index})
	}
	return r
}
func encode(g group) (s string, accepted bool) {
	defer func() {
		if recover() != nil {
			accepted = false
		}
	}()
	return hx(sdk.SerializeGroup(goGroup(g))), true
}
func unsigned(tx *types.MutableTransaction) string {
	v, e := tx.IntoImmutable()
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
func expectedSigners(r record, a []*sdk.Account) []*sdk.Account {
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
	id := string(raw(r.Identity))
	g := goGroup(r.Group)
	s := participants(r.Participants)
	key := raw(r.PublicKey)
	controller := string(raw(r.Controller))
	switch r.Operation {
	case "registerWithController":
		return c.Native.OntId.NewRegIDWithControllerTransaction(500, 20000, id, g, s)
	case "revokeByController":
		return c.Native.OntId.NewRevokeIDByControllerTransaction(500, 20000, id, s)
	case "removeController":
		return c.Native.OntId.NewRemoveControllerTransaction(500, 20000, id, r.Index)
	case "setRecovery":
		return c.Native.OntId.NewSetRecoveryTransaction(500, 20000, id, g, r.Index)
	case "updateRecovery":
		return c.Native.OntId.NewUpdateRecoveryTransaction(500, 20000, id, g, s)
	case "removeRecovery":
		return c.Native.OntId.NewRemoveRecoveryTransaction(500, 20000, id, r.Index)
	case "addKeyByController":
		return c.Native.OntId.NewAddKeyByControllerTransaction(500, 20000, id, key, s, controller)
	case "removeKeyByController":
		// The SDK wrapper drops its unexported publicKeyIndex. The actual contract
		// controller.go removeKeyByController requires an integer between ID and signers.
		fields := struct {
			Identity string
			Index    uint32
			Signers  []byte
		}{id, r.Index, ontid.SerializeSigners(s)}
		return c.Native.NewNativeInvokeTransaction(500, 20000, 0, sdk.ONT_ID_CONTRACT_ADDRESS, "removeKeyByController", []interface{}{fields})
	case "addKeyByRecovery":
		return c.Native.OntId.NewAddKeyByRecoveryTransaction(500, 20000, id, key, s, controller)
	case "removeKeyByRecovery":
		return c.Native.OntId.NewRemoveKeyByRecoveryTransaction(500, 20000, id, r.Index, s)
	case "addAttributesByController":
		return c.Native.OntId.NewAddAttributesByControllerTransaction(500, 20000, id, []*sdk.DDOAttribute{{Key: []byte("1"), ValueType: []byte("3"), Value: []byte("2")}}, s)
	case "removeAttributeByController":
		return c.Native.OntId.NewRemoveAttributesByControllerTransaction(500, 20000, id, []byte("1"), s)
	default:
		panic(r.Operation)
	}
}
func export() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", CoreSource: "ontology v1.18.0-go-sdk smartcontract/service/native/ontid/group_test.go:TestDeserializeGroup, including original nested group hex", Source: "Go SerializeGroup, ontid.SerializeSigners and twelve actual SDK constructors; removeKeyByController original omitted-index bytes retained, corrected ABI built via public native constructor according to core controller.go. Original TestOntId attribute triple, published test keys. Added empty/deep/wide groups, UInt64 threshold and UInt32 index boundaries, binary/duplicate participants, permissive Go identity numeric-base58 cases. No Go signing, node access or VM execution.", Keys: []string{"75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb7cf", "75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb8cf", "75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb9cf"}}
	ids := []string{"did:ont:ARY2ekof1eCSetcimGdjqyzUYaVDDPVWmw", "did:ont:ASbxtSqrpmydpjqCUGDiQp2mzsfd4zFArs", "did:ont:AGxc3cdeB6QFvmZXzWhGwzuvohNtqaaaDw"}
	sub := group{Members: []member{identity(ids[1]), identity(ids[2])}, Threshold: 2}
	original := group{Members: []member{identity(ids[0]), {Group: &sub}}, Threshold: 1}
	bytes_, ok := encode(original)
	if !ok || bytes_ != "01022a6469643a6f6e743a41525932656b6f6631654353657463696d47646a71797a5559615644445056576d775a01022a6469643a6f6e743a4153627874537172706d7964706a7143554744695170326d7a736664347a464172732a6469643a6f6e743a414778633363646542365146766d5a587a576847777a75766f684e7471616161447701020101" {
		panic("upstream original vector changed")
	}
	add := func(id string, g group) { v, ok := encode(g); f.Groups = append(f.Groups, encoding{id, g, ok, v}) }
	add("original-core-nested", original)
	empty := group{Members: []member{}, Threshold: 0}
	add("empty", empty)
	for _, count := range []int{127, 128, 253} {
		g := group{Members: []member{}, Threshold: uint64(count)}
		for i := 0; i < count; i++ {
			g.Members = append(g.Members, identity(ids[i%3]))
		}
		add(fmt.Sprintf("wide-%d", count), g)
	}
	add("max-uint64-threshold", group{Members: []member{}, Threshold: 18446744073709551615})
	deep := group{Members: []member{identity(ids[0])}, Threshold: 1}
	for i := 1; i <= 9; i++ {
		next := deep
		deep = group{Members: []member{{Group: &next}}, Threshold: 1}
		if i == 7 || i == 8 || i == 9 {
			add(fmt.Sprintf("nested-depth-%d", i), deep)
		}
	}
	payload := append([]byte{0x42}, make([]byte, 20)...)
	sum := sha256.Sum256(payload)
	sum = sha256.Sum256(sum[:])
	data := append(payload, sum[:4]...)
	alt, e := base58.BitcoinEncoding.Encode([]byte(new(big.Int).SetBytes(data).String()))
	check(e)
	add("nondefault-version", group{Members: []member{identity("did:ont:" + string(alt))}, Threshold: 1})
	add("leading-base58-zero", group{Members: []member{identity("did:ont:1" + ids[0][8:])}, Threshold: 1})
	add("invalid-identity", group{Members: []member{identity("did:ont:invalid0")}, Threshold: 1})
	p := []participant{{hx([]byte(ids[0])), 1}, {hx([]byte(ids[1])), 2}}
	binary := []participant{{"ff0001", 0}, {"ff0001", 4294967295}}
	for i, ps := range [][]participant{{}, p, binary} {
		f.Participants = append(f.Participants, participantEncoding{fmt.Sprint(i), ps, hx(ontid.SerializeSigners(participants(ps)))})
	}
	many := []participant{}
	for i := 0; i < 128; i++ {
		many = append(many, participant{hx([]byte(ids[i%3])), uint32(i)})
	}
	f.Participants = append(f.Participants, participantEncoding{"count-128", many, hx(ontid.SerializeSigners(participants(many)))})
	a := accounts(f.Keys)
	inputs := []record{{Identity: hx([]byte(ids[0])), Group: original, Participants: p, Index: 1, PublicKey: hx(keypair.SerializePublicKey(a[1].PublicKey)), Controller: hx([]byte(ids[1]))}, {Identity: "", Group: empty, Participants: []participant{}, Index: 0}, {Identity: "ff0001", Group: original, Participants: binary, Index: 4294967295, PublicKey: "ff00", Controller: "ff00"}}
	for ii, input := range inputs {
		for _, op := range []string{"registerWithController", "revokeByController", "removeController", "setRecovery", "updateRecovery", "removeRecovery", "addKeyByController", "removeKeyByController", "addKeyByRecovery", "removeKeyByRecovery", "addAttributesByController", "removeAttributeByController"} {
			for _, profile := range []string{"one", "multiple", "duplicate", "layer2"} {
				r := input
				r.ID = fmt.Sprintf("%d-%s-%s", ii, op, profile)
				r.Operation = op
				r.Profile = profile
				r.Nonce = uint32(len(f.Records) + 1)
				if profile == "layer2" {
					r.Chain = 1
				}
				c := sdk.NewOntologySdk()
				tx, e := construct(c, r)
				check(e)
				tx.Nonce = r.Nonce
				r.Unsigned = unsigned(tx)
				if op == "removeKeyByController" {
					old, e := c.Native.OntId.NewRemoveKeyByControllerTransaction(500, 20000, string(raw(r.Identity)), common.BigIntToNeoBytes(new(big.Int).SetUint64(uint64(r.Index))), participants(r.Participants))
					check(e)
					old.Nonce = r.Nonce
					r.OriginalUnsigned = unsigned(old)
					if r.OriginalUnsigned == r.Unsigned {
						panic("missing corrected index")
					}
				}
				addresses := []common.Address{}
				for _, signer := range expectedSigners(r, a) {
					addresses = append(addresses, signer.Address)
				}
				if profile == "duplicate" {
					addresses = append(addresses, a[0].Address)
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
	f := export()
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
			panic("group fixture changed")
		}
	case *swift != "":
		var outputs []struct {
			ID       string `json:"id"`
			Unsigned string `json:"unsignedHex"`
			Signed   string `json:"signedHex"`
			Hash     string `json:"hashHex"`
		}
		b, e := os.ReadFile(*swift)
		check(e)
		check(json.Unmarshal(b, &outputs))
		if len(outputs) != len(f.Records) {
			panic("incomplete outputs")
		}
		a := accounts(f.Keys)
		for i, o := range outputs {
			r := f.Records[i]
			if o.ID != r.ID || o.Unsigned != r.Unsigned || o.Hash != r.Hash {
				panic("Swift preimage differs: " + r.ID)
			}
			serialized := raw(o.Signed)
			tx, e := types.TransactionFromRawBytes(serialized)
			check(e)
			if !bytes.Equal(tx.Raw, serialized) || !bytes.HasPrefix(serialized, raw(r.SignedUnsigned)) || tx.Hash().ToHexString() != r.Hash {
				panic("bad signed preimage")
			}
			expected := expectedSigners(r, a)
			if len(tx.Sigs) != len(expected) {
				panic("wrong witnesses")
			}
			hash := tx.SigHashForChain(r.Chain)
			for j, s := range tx.Sigs {
				if s.M != 1 || len(s.PubKeys) != 1 || len(s.SigData) != 1 || !bytes.Equal(keypair.SerializePublicKey(s.PubKeys[0]), keypair.SerializePublicKey(expected[j].PublicKey)) {
					panic("wrong signer")
				}
				if coreSig.Verify(s.PubKeys[0], hash[:], s.SigData[0]) != nil {
					panic("Go signature rejected: " + r.ID)
				}
			}
			if r.Chain == 0 && validation.VerifyTransaction(tx, true) != 0 {
				panic("Go transaction rejected: " + r.ID)
			}
		}
	default:
		panic("specify output/verify/verify-swift")
	}
	fmt.Printf("Go checked %d group vectors, %d participant vectors and %d transactions\n", len(f.Groups), len(f.Participants), len(f.Records))
}
