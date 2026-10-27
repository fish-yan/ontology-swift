// Fixed-version IAVL verifier vectors. The in-memory Go tree is test-only;
// Swift receives proofs and caller-supplied trust roots, never a database.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"go/ast"
	"go/parser"
	"go/token"
	"os"
	"reflect"
	"strconv"

	sdk "github.com/ontio/ontology-go-sdk"
	"github.com/ontio/ontology-go-sdk/utils"
	"github.com/ontio/ontology/common"
	"github.com/tendermint/iavl"
	db "github.com/tendermint/tm-db"
)

const revision = "7be3a87f67896f1f18a0c404107896d244d00f4a"

type record struct {
	ID            string `json:"id"`
	Source        string `json:"source"`
	Proof         string `json:"proof"`
	Root          string `json:"root"`
	Key           string `json:"key"`
	Value         string `json:"value"`
	GoAccepted    bool   `json:"goAccepted"`
	GoPanicked    bool   `json:"goPanicked"`
	SwiftAccepted bool   `json:"swiftAccepted"`
	Canonical     bool   `json:"canonical"`
}
type fixture struct {
	Revision   string   `json:"goSDKRevision"`
	IAVL       string   `json:"iavlVersion"`
	Provenance string   `json:"provenance"`
	Records    []record `json:"records"`
}
type output struct {
	ID       string `json:"id"`
	Accepted bool   `json:"accepted"`
	Encoded  string `json:"encoded"`
}

func must(err error) {
	if err != nil {
		panic(err)
	}
}
func hx(b []byte) string  { return hex.EncodeToString(b) }
func raw(s string) []byte { b, e := hex.DecodeString(s); must(e); return b }
func encode(p *iavl.RangeProof) []byte {
	p2 := utils.Layer2StoreProof(*p)
	s := common.NewZeroCopySink(nil)
	p2.Serialization(s)
	return s.Bytes()
}
func outcome(p, key, value, root []byte) (accepted, panicked bool) {
	defer func() {
		if recover() != nil {
			accepted = false
			panicked = true
		}
	}()
	accepted, e := sdk.NewLayer2Sdk().VerifyLayer2StoreProof(key, value, p, root)
	return accepted && e == nil, false
}
func build() fixture {
	f := fixture{Revision: revision, IAVL: "v0.14.0", Provenance: "New fixed-input protocol vectors from actual pinned IAVL in-memory tree and SDK VerifyLayer2StoreProof; includes the raw original ont_sdk_test.go TestOntologySdk_VerifyLayer2StoreProof vector plus exported-derived and new boundaries; no node/assets/wallet access or package test init execution. Tampering and truncation are explicit boundaries."}
	add := func(source string, p, key, value, root []byte, expected *bool) {
		accepted, panicked := outcome(p, key, value, root)
		cp := new(utils.Layer2StoreProof)
		src := common.NewZeroCopySource(p)
		err := cp.Deserialization(src)
		canonical := false
		if err == nil {
			sink := common.NewZeroCopySink(nil)
			cp.Serialization(sink)
			canonical = bytes.Equal(sink.Bytes(), p)
		}
		swift := accepted && canonical && len(root) == 32
		if expected != nil {
			swift = *expected
		}
		f.Records = append(f.Records, record{ID: fmt.Sprint(len(f.Records)), Source: source, Proof: hx(p), Key: hx(key), Value: hx(value), Root: hx(root), GoAccepted: accepted, GoPanicked: panicked, SwiftAccepted: swift, Canonical: canonical})
	}
	for _, size := range []int{1, 2, 3, 7, 16, 63} {
		tree, err := iavl.NewMutableTree(db.NewMemDB(), 0)
		must(err)
		for i := 0; i < size; i++ {
			tree.Set([]byte(fmt.Sprintf("key-%03d", i)), []byte(fmt.Sprintf("value-%03d", i)))
		}
		root, version, err := tree.SaveVersion()
		must(err)
		if size >= 3 {
			tree.Set([]byte("key-001"), []byte("updated\x00value"))
			root, version, err = tree.SaveVersion()
			must(err)
		}
		immutable, err := tree.GetImmutable(version)
		must(err)
		for _, i := range []int{0, size / 2, size - 1} {
			key := []byte(fmt.Sprintf("key-%03d", i))
			value, p, err := immutable.GetWithProof(key)
			must(err)
			wire := encode(p)
			source := fmt.Sprintf("IAVL GetWithProof tree=%d version=%d key=%d", size, version, i)
			add(source, wire, key, value, root, nil)
			badRoot := append([]byte{}, root...)
			badRoot[0] ^= 1
			add(source+" wrong trust root", wire, key, value, badRoot, nil)
			add(source+" wrong value", wire, key, append(append([]byte{}, value...), 0), root, nil)
			add(source+" wrong key", wire, []byte("missing"), value, root, nil)
		}
		for _, limit := range []int{0, 1, 2, 4} {
			keys, values, p, err := immutable.GetRangeWithProof(nil, nil, limit)
			must(err)
			for i, key := range keys {
				add(fmt.Sprintf("IAVL GetRangeWithProof tree=%d limit=%d leaf=%d", size, limit, i), encode(p), key, values[i], root, nil)
			}
		}
		// An absence proof is not membership, even when root verification succeeds.
		for _, key := range [][]byte{[]byte("a"), []byte("key-000x"), []byte("z")} {
			value, p, err := immutable.GetWithProof(key)
			must(err)
			add(fmt.Sprintf("absence tree=%d", size), encode(p), key, value, root, nil)
		}
	}
	// Signed Amino extremes independently exercise zigzag and byte lengths.
	for _, version := range []int64{-9223372036854775808, 9223372036854775807, 128} {
		p := &iavl.RangeProof{Leaves: []iavl.ProofLeafNode{{Key: raw(f.Records[0].Key), ValueHash: nil, Version: version}}}
		base := new(utils.Layer2StoreProof)
		must(base.Deserialization(common.NewZeroCopySource(raw(f.Records[0].Proof))))
		p.Leaves[0].ValueHash = base.Leaves[0].ValueHash
		p.LeftPath = iavl.PathToLeaf{{Height: -128, Size: -9223372036854775808, Version: version, Right: make([]byte, 32)}}
		add("new signed Amino metadata extremes", encode(p), raw(f.Records[0].Key), raw(f.Records[0].Value), p.ComputeRootHash(), nil)
	}
	{
		p := new(utils.Layer2StoreProof)
		must(p.Deserialization(common.NewZeroCopySource(raw(f.Records[0].Proof))))
		p.LeftPath = iavl.PathToLeaf{{Height: 1, Size: 2, Version: 1, Left: make([]byte, 32), Right: make([]byte, 32)}}
		rangeProof := iavl.RangeProof(*p)
		no := false
		add("new redundant sibling ignored by Go", encode(&rangeProof), raw(f.Records[0].Key), raw(f.Records[0].Value), rangeProof.ComputeRootHash(), &no)
	}
	// Truncation and trailing bytes explicitly retain the SDK's original result.
	sample := f.Records[0]
	p := raw(sample.Proof)
	no := false
	for i := 0; i < len(p); i++ {
		add(fmt.Sprintf("new truncated singleton at %d", i), p[:i], raw(sample.Key), raw(sample.Value), raw(sample.Root), &no)
	}
	add("new trailing byte", append(p, 0), raw(sample.Key), raw(sample.Value), raw(sample.Root), &no)
	for _, n := range []int{0, 1, 31, 33} {
		add("new root length", p, raw(sample.Key), raw(sample.Value), make([]byte, n), &no)
	}
	// Corrupt every byte of a multi-leaf proof: all trust-root checks still use
	// the original root. Sizes are small; no allocation-count bytes are touched.
	for _, r := range f.Records {
		if len(raw(r.Proof)) > 300 && r.GoAccepted {
			proof := raw(r.Proof)
			for i := 4; i < len(proof); i++ {
				if i%11 != 0 {
					continue
				}
				copy := append([]byte{}, proof...)
				copy[i] ^= 0x80
				// Mutating lengths could create giant allocations in Go's unbounded parser.
				// Parse first with conservative static framing before calling that parser.
				if bounded(copy) {
					add(fmt.Sprintf("new tamper offset %d", i), copy, raw(r.Key), raw(r.Value), raw(r.Root), nil)
				}
			}
			break
		}
	}
	// Extract the four literals from the original AST without executing its
	// package init (which opens wallet.dat) or any network-dependent test.
	original := originalGoProof()
	yes := true
	add("raw original ont_sdk_test.go:TestOntologySdk_VerifyLayer2StoreProof", original["proof"], original["key"], original["value"], original["stateRoot"], &yes)
	last := f.Records[len(f.Records)-1]
	if !last.GoAccepted || !last.Canonical {
		panic("original SDK proof no longer verifies")
	}
	wrongRoot := append([]byte{}, original["stateRoot"]...)
	wrongRoot[0] ^= 1
	add("derived original Go proof: wrong root", original["proof"], original["key"], original["value"], wrongRoot, nil)
	add("derived original Go proof: wrong value", original["proof"], original["key"], append(append([]byte{}, original["value"]...), 0), original["stateRoot"], nil)
	add("derived original Go proof: missing key", original["proof"], []byte("absent"), original["value"], original["stateRoot"], nil)

	return f
}

// This guard protects the test exporter from malformed allocation counts. It is
// not the Swift implementation or oracle; actual outcomes still call Go SDK.
func bounded(b []byte) bool {
	s := common.NewZeroCopySource(b)
	path := func() bool {
		n, e := s.NextUint32()
		if e || n > 128 {
			return false
		}
		for i := uint32(0); i < n; i++ {
			_, e = s.NextBytes(17)
			if e {
				return false
			}
			for j := 0; j < 2; j++ {
				v, _, _, e := s.NextVarBytes()
				if e || len(v) > 1024 {
					return false
				}
			}
		}
		return true
	}
	if !path() {
		return false
	}
	n, e := s.NextUint32()
	if e || n > 128 {
		return false
	}
	for i := uint32(0); i < n; i++ {
		if !path() {
			return false
		}
	}
	n, e = s.NextUint32()
	if e || n > 128 {
		return false
	}
	for i := uint32(0); i < n; i++ {
		for j := 0; j < 2; j++ {
			v, _, _, e := s.NextVarBytes()
			if e || len(v) > 1024 {
				return false
			}
		}
		_, e = s.NextInt64()
		if e {
			return false
		}
	}
	return true
}
func main() {
	out := flag.String("output", "", "explicit fixture export")
	verify := flag.String("verify", "", "compare frozen fixture")
	swift := flag.String("swift", "", "verify fresh Swift output")
	flag.Parse()
	f := build()
	if *out != "" {
		b, e := json.MarshalIndent(f, "", "  ")
		must(e)
		must(os.WriteFile(*out, append(b, '\n'), 0644))
	}
	if *verify != "" {
		var expected fixture
		b, e := os.ReadFile(*verify)
		must(e)
		must(json.Unmarshal(b, &expected))
		if !reflect.DeepEqual(expected, f) {
			panic("frozen IAVL proof vectors changed")
		}
	}
	if *swift != "" {
		var outputs []output
		b, e := os.ReadFile(*swift)
		must(e)
		must(json.Unmarshal(b, &outputs))
		if len(outputs) != len(f.Records) {
			panic("missing Swift records")
		}
		for i, r := range f.Records {
			o := outputs[i]
			if o.ID != r.ID || o.Accepted != r.SwiftAccepted {
				panic(fmt.Sprintf("Swift decision mismatch %s: %+v", r.ID, o))
			}
			if o.Encoded != "" {
				if !r.Canonical || o.Encoded != r.Proof {
					panic("Swift wire mismatch")
				}
				p := new(utils.Layer2StoreProof)
				must(p.Deserialization(common.NewZeroCopySource(raw(o.Encoded))))
			}
		}
	}
	good := 0
	different := 0
	for _, r := range f.Records {
		if r.GoAccepted {
			good++
		}
		if r.GoAccepted != r.SwiftAccepted {
			different++
		}
	}
	fmt.Printf("IAVL v0.14.0 / Go SDK proof vectors verified: %d records, %d Go-valid, %d explicit Swift differences\n", len(f.Records), good, different)
}

func originalGoProof() map[string][]byte {
	parsed, e := parser.ParseFile(token.NewFileSet(), "../../../ontology-go-sdk/ont_sdk_test.go", nil, 0)
	must(e)
	values := map[string][]byte{}
	for _, decl := range parsed.Decls {
		f, ok := decl.(*ast.FuncDecl)
		if !ok || f.Name.Name != "TestOntologySdk_VerifyLayer2StoreProof" {
			continue
		}
		ast.Inspect(f.Body, func(n ast.Node) bool {
			a, ok := n.(*ast.AssignStmt)
			if !ok || len(a.Lhs) < 1 || len(a.Rhs) != 1 {
				return true
			}
			name, ok := a.Lhs[0].(*ast.Ident)
			if !ok {
				return true
			}
			call, ok := a.Rhs[0].(*ast.CallExpr)
			if !ok || len(call.Args) != 1 {
				return true
			}
			selector, ok := call.Fun.(*ast.SelectorExpr)
			if !ok || selector.Sel.Name != "DecodeString" {
				return true
			}
			literal, ok := call.Args[0].(*ast.BasicLit)
			if !ok {
				return true
			}
			text, e := strconv.Unquote(literal.Value)
			must(e)
			values[name.Name] = raw(text)
			return true
		})
	}
	if len(values) != 4 || len(values["stateRoot"]) != 32 {
		panic("missing original Go proof literals")
	}
	return values
}
