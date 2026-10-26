// Deterministic documents derived from already frozen signatures and wire data.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"reflect"

	sdk "github.com/ontio/ontology-go-sdk"
	"github.com/ontio/ontology-go-sdk/utils"
	"github.com/ontio/ontology/common"
	"github.com/ontio/ontology/core/types"
)

type txRecord struct {
	ID         string `json:"id"`
	Native     bool   `json:"native"`
	Raw        string `json:"transactionHex"`
	Normalized string `json:"normalizedHex"`
	Hash       string `json:"hashHex"`
}
type blockRecord struct {
	ID    string `json:"id"`
	Raw   string `json:"blockHex"`
	Valid bool   `json:"valid"`
	Hash  string `json:"hashHex,omitempty"`
	Count int    `json:"transactionCount"`
}
type fixture struct {
	Revision     string        `json:"goSDKRevision"`
	Source       string        `json:"source"`
	Transactions []txRecord    `json:"transactions"`
	Blocks       []blockRecord `json:"blocks"`
}
type txOutput struct {
	ID         string `json:"id"`
	Raw        string `json:"transactionHex"`
	Normalized string `json:"normalizedHex"`
	Hash       string `json:"hashHex"`
}
type blockOutput struct {
	ID    string `json:"id"`
	Raw   string `json:"blockHex"`
	Hash  string `json:"hashHex"`
	Count int    `json:"transactionCount"`
}
type output struct {
	Group        string        `json:"group"`
	Transactions []txOutput    `json:"transactions"`
	Blocks       []blockOutput `json:"blocks"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func raw(s string) []byte { b, e := hex.DecodeString(s); check(e); return b }
func hx(b []byte) string  { return hex.EncodeToString(b) }
func read(path string, v interface{}) {
	b, e := os.ReadFile(path)
	check(e)
	check(json.Unmarshal(b, v))
}
func export() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "derived from transaction-signing.json (169), transaction-draft.json (8), and core.json original raw transactions/blocks; actual SDK GetMutableTx/GetTxData and utils.TransactionFromHexString/GetTransaction/GetBlock; no signature resampling"}
	add := func(id, text string, native bool) {
		tx, e := utils.TransactionFromHexString(text)
		check(e)
		rpc, e := json.Marshal(text)
		check(e)
		parsed, e := utils.GetTransaction(rpc)
		check(e)
		if tx.Hash() != parsed.Hash() {
			panic("RPC hash differs")
		}
		mutable, e := sdk.NewOntologySdk().GetMutableTx(text)
		check(e)
		normalized, e := sdk.NewOntologySdk().GetTxData(mutable)
		check(e)
		f.Transactions = append(f.Transactions, txRecord{id, native, text, normalized, tx.Hash().ToHexString()})
	}
	var signing struct {
		Records []struct {
			ID     string `json:"id"`
			Native bool   `json:"native"`
			Raw    string `json:"transactionHex"`
		}
	}
	read("../../Tests/OntMigrationTests/Fixtures/transaction-signing.json", &signing)
	for _, r := range signing.Records {
		add("signing/"+r.ID, r.Raw, r.Native)
	}
	var drafts struct {
		Records []struct {
			ID  string `json:"id"`
			Raw string `json:"transactionHex"`
		}
	}
	read("../../Tests/OntMigrationTests/Fixtures/transaction-draft.json", &drafts)
	for _, r := range drafts.Records {
		add("draft/"+r.ID, r.Raw, true)
	}
	var core struct {
		Transactions []struct {
			Raw  string `json:"wireHex"`
			Kind byte   `json:"kind"`
		} `json:"rawTransactions"`
		Blocks []struct {
			Raw string `json:"wireHex"`
		} `json:"rawBlocks"`
		Invalid []struct {
			Raw string `json:"wireHex"`
		} `json:"invalidBlocks"`
	}
	read("../../Tests/OntMigrationTests/Fixtures/core.json", &core)
	for i, r := range core.Transactions {
		if r.Kind == byte(types.EIP155) {
			continue
		}
		add(fmt.Sprintf("core/%d", i), r.Raw, true)
	}
	addBlock := func(id, text string, valid bool) {
		rpc, e := json.Marshal(text)
		check(e)
		block, e := utils.GetBlock(rpc)
		if (e == nil) != valid {
			panic("Go block status differs")
		}
		r := blockRecord{ID: id, Raw: text, Valid: valid}
		if valid {
			r.Hash = block.Hash().ToHexString()
			r.Count = len(block.Transactions)
		}
		f.Blocks = append(f.Blocks, r)
	}
	for i, r := range core.Blocks {
		addBlock(fmt.Sprintf("core/%d", i), r.Raw, true)
	}
	for i, r := range core.Invalid {
		addBlock(fmt.Sprintf("invalid/%d", i), r.Raw, false)
	}
	// Reject header keys even when the raw framing and Merkle root are intact.
	empty := raw(core.Blocks[0].Raw)
	b, e := types.BlockFromRawBytes(empty)
	check(e)
	b.Header.Bookkeepers = nil
	b.Header.SigData = nil
	sink := common.NewZeroCopySink(nil)
	b.Header.Serialization(sink)
	header := sink.Bytes()
	if len(header) < 2 || header[len(header)-2] != 0 || header[len(header)-1] != 0 {
		panic("empty header assumption")
	}
	bad := append([]byte{}, header[:len(header)-2]...)
	bad = append(bad, 1, 1, 255, 0, 0, 0, 0, 0)
	addBlock("invalid-bookkeeper", hx(bad), false)
	return f
}
func main() {
	out := flag.String("output", "", "export deterministic fixture")
	verify := flag.String("verify", "", "verify fixture")
	swift := flag.String("verify-swift", "", "verify Swift documents")
	flag.Parse()
	expected := export()
	if *out != "" {
		b, e := json.MarshalIndent(expected, "", "  ")
		check(e)
		check(os.WriteFile(*out, append(b, '\n'), 0644))
		fmt.Printf("exported %d documents / %d blocks\n", len(expected.Transactions), len(expected.Blocks))
		return
	}
	if *verify != "" {
		var actual fixture
		read(*verify, &actual)
		if !reflect.DeepEqual(actual, expected) {
			panic("document fixture changed")
		}
		fmt.Printf("Go verified %d document / %d block cases\n", len(expected.Transactions), len(expected.Blocks))
		return
	}
	if *swift != "" {
		var actual output
		read(*swift, &actual)
		if actual.Group != "native" && actual.Group != "extra" {
			panic("invalid group")
		}
		want := map[string]txRecord{}
		blocks := map[string]blockRecord{}
		for _, r := range expected.Transactions {
			if r.Native == (actual.Group == "native") {
				want[r.ID] = r
			}
		}
		if actual.Group == "native" {
			for _, r := range expected.Blocks {
				if r.Valid {
					blocks[r.ID] = r
				}
			}
		}
		if len(want) != len(actual.Transactions) || len(blocks) != len(actual.Blocks) {
			panic("incomplete Swift output")
		}
		for _, r := range actual.Transactions {
			v, ok := want[r.ID]
			if !ok || v.Raw != r.Raw || v.Normalized != r.Normalized || v.Hash != r.Hash {
				panic("Swift transaction document mismatch " + r.ID)
			}
			tx, e := utils.TransactionFromHexString(r.Normalized)
			check(e)
			if tx.Hash().ToHexString() != r.Hash {
				panic("normalized hash changed")
			}
			delete(want, r.ID)
		}
		for _, r := range actual.Blocks {
			v, ok := blocks[r.ID]
			if !ok || v.Raw != r.Raw || v.Hash != r.Hash || v.Count != r.Count {
				panic("Swift block mismatch")
			}
			rpc, _ := json.Marshal(r.Raw)
			b, e := utils.GetBlock(rpc)
			check(e)
			if !bytes.Equal(b.ToArray(), raw(r.Raw)) {
				panic("block bytes changed")
			}
			delete(blocks, r.ID)
		}
		fmt.Printf("Go accepted %d %s Swift documents / %d blocks\n", len(actual.Transactions), actual.Group, len(actual.Blocks))
		return
	}
	panic("specify -output, -verify or -verify-swift")
}
