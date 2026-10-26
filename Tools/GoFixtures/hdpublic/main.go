// Correct P256 public-CKD expectations come from Go CKDpriv followed by neutering.
// The fork's broken public decompression is recorded separately, never copied.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"github.com/ontio/go-bip32"
	"os"
	"reflect"
)

type record struct {
	ID                     string   `json:"id"`
	SeedHex                string   `json:"seedHex"`
	ParentPath             []uint32 `json:"parentPath"`
	Path                   []uint32 `json:"path"`
	ParentXpub             string   `json:"parentXpub"`
	Xpub                   string   `json:"xpub"`
	PublicHex              string   `json:"publicHex"`
	ChainCodeHex           string   `json:"chainCodeHex"`
	FingerprintHex         string   `json:"fingerprintHex"`
	Depth                  byte     `json:"depth"`
	ChildIndex             uint32   `json:"childIndex"`
	GoPublicMatchesPrivate bool     `json:"goPublicMatchesPrivate"`
}
type fixture struct {
	Revision string   `json:"goSDKRevision"`
	Source   string   `json:"source"`
	Records  []record `json:"records"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func derive(parent *bip32.Key, path []uint32) *bip32.Key {
	key := parent
	for _, i := range path {
		k, e := key.NewChildKey(i)
		check(e)
		key = k
	}
	return key
}
func legacyMatches(parent *bip32.Key, path []uint32, expected *bip32.Key) (matches bool) {
	defer func() {
		if recover() != nil {
			matches = false
		}
	}()
	key := parent.PublicKey()
	for _, i := range path {
		k, e := key.NewChildKey(i)
		if e != nil {
			return false
		}
		key = k
	}
	return bytes.Equal(key.Key, expected.PublicKey().Key) && key.B58Serialize() == expected.PublicKey().B58Serialize()
}
func export() fixture {
	raw, e := os.ReadFile("../../Tests/OntMigrationTests/Fixtures/hd.json")
	check(e)
	var inputs struct {
		Vectors []struct {
			SeedHex string `json:"seedHex"`
		} `json:"vectors"`
	}
	check(json.Unmarshal(raw, &inputs))
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "derived deterministic P256 public CKD expectations from pinned Go private CKD/neutering; legacy public branch outcome retained separately because expandPublicKey omits P256 -3x"}
	for _, seedIndex := range []int{0, 1, 5} {
		seedHex := inputs.Vectors[seedIndex].SeedHex
		seed, e := hex.DecodeString(seedHex)
		check(e)
		master, e := bip32.NewMasterKey(seed)
		check(e)
		for parentIndex, parentPath := range [][]uint32{{}, {0x8000002c, 0x80000400, 0x80000000}} {
			parent := derive(master, parentPath)
			for pathIndex, path := range [][]uint32{{0}, {1}, {0x7fffffff}, {1, 2, 1000}} {
				child := derive(parent, path)
				public := child.PublicKey()
				index := uint32(0)
				for _, b := range child.ChildNumber {
					index = (index << 8) | uint32(b)
				}
				legacy := legacyMatches(parent, path, child)
				f.Records = append(f.Records, record{fmt.Sprintf("%d/%d/%d", seedIndex, parentIndex, pathIndex), seedHex, parentPath, path, parent.PublicKey().B58Serialize(), public.B58Serialize(), hex.EncodeToString(public.Key), hex.EncodeToString(public.ChainCode), hex.EncodeToString(public.FingerPrint), public.Depth, index, legacy})
			}
		}
	}
	return f
}
func main() {
	output := flag.String("output", "", "export deterministic fixtures")
	verify := flag.String("verify", "", "verify complete fixture or Swift output against private CKD")
	flag.Parse()
	expected := export()
	if *verify != "" {
		raw, e := os.ReadFile(*verify)
		check(e)
		var actual fixture
		check(json.Unmarshal(raw, &actual))
		if !reflect.DeepEqual(actual, expected) {
			panic("incomplete or incompatible public CKD records")
		}
		for _, r := range actual.Records {
			key, e := bip32.B58Deserialize(r.Xpub)
			check(e)
			if key.IsPrivate || hex.EncodeToString(key.Key) != r.PublicHex {
				panic("Swift xpub rejected by Go")
			}
		}
		legacyMatches := 0
		for _, r := range expected.Records {
			if r.GoPublicMatchesPrivate {
				legacyMatches++
			}
		}
		fmt.Printf("Go private CKD accepted %d Swift public nodes; legacy public branch agrees on %d\n", len(actual.Records), legacyMatches)
		return
	}
	if *output == "" {
		panic("specify -output or -verify")
	}
	raw, e := json.MarshalIndent(expected, "", "  ")
	check(e)
	check(os.WriteFile(*output, append(raw, '\n'), 0644))
}
