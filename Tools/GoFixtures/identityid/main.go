// Fixed inputs for the pinned SDK CreateID and VerifyID entry points.
package main

import (
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"reflect"

	sdk "github.com/ontio/ontology-go-sdk"
)

type record struct {
	NonceHex string `json:"nonceHex"`
	ID       string `json:"id"`
}

type fixture struct {
	Revision string   `json:"goSDKRevision"`
	Source   string   `json:"source"`
	Records  []record `json:"records"`
}

func check(err error) {
	if err != nil {
		panic(err)
	}
}

func export() fixture {
	result := fixture{
		Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a",
		Source:   "derived fixed inputs for identity.go CreateID / VerifyID; existing SDK credential tests generate random identities and provide no fixed expected ID",
	}
	for _, nonce := range [][]byte{nil, {0}, {255}, []byte("Ontology"), []byte("身份"), make([]byte, 32), {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31}} {
		id, err := sdk.CreateID(nonce)
		check(err)
		if !sdk.VerifyID(id) {
			panic("SDK rejected its own ID")
		}
		result.Records = append(result.Records, record{hex.EncodeToString(nonce), id})
	}
	return result
}

func main() {
	output := flag.String("output", "", "export deterministic fixture")
	verify := flag.String("verify", "", "verify full fixture or actual Swift output")
	flag.Parse()
	expected := export()
	if *verify != "" {
		raw, err := os.ReadFile(*verify)
		check(err)
		var actual fixture
		check(json.Unmarshal(raw, &actual))
		if !reflect.DeepEqual(expected, actual) {
			panic("ID fixture differs from pinned Go")
		}
		for _, item := range actual.Records {
			if !sdk.VerifyID(item.ID) {
				panic("Go rejected actual ID")
			}
		}
		fmt.Println("Go accepted all 7 complete identity ID records")
		return
	}
	if *output == "" {
		panic("specify -output or -verify")
	}
	raw, err := json.MarshalIndent(expected, "", "  ")
	check(err)
	check(os.WriteFile(*output, append(raw, '\n'), 0644))
}
