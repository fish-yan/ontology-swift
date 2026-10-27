// Standard library and actual protected-key JSON oracle. No decrypt/sign/export.
package main

import (
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"github.com/ontio/ontology-crypto/keypair"
	"os"
	"reflect"
	"strings"
)

type record struct {
	ID       string `json:"id"`
	Input    string `json:"input"`
	Accepted bool   `json:"accepted"`
	Hex      string `json:"hex"`
}
type protected struct {
	ID       string `json:"id"`
	JSON     string `json:"json"`
	Accepted bool   `json:"accepted"`
	Key      string `json:"keyHex"`
	Salt     string `json:"saltHex"`
}
type fixture struct {
	Revision  string      `json:"goSDKRevision"`
	Source    string      `json:"source"`
	Records   []record    `json:"records"`
	Protected []protected `json:"protectedKeys"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func build() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "Go encoding/base64.StdEncoding and encoding/json into actual ontology-crypto keypair.ProtectedKey. Original P256-GCM encrypted key/salt copied from frozen protection.json; added excess/internal padding, URL alphabet, NUL/whitespace, CR/LF and nonzero discarded padding bits. No new random encryption, passwords, decryption or signatures."}
	for i, s := range []string{"", "AA==", "/x==", "AB==", "AQI=", "AQID", "A\r\nQI=", "AQI", "AQ===", "A Q==", "AA-_", "\x00AAA", "AAA=AAAA", "====", "A===", "AB=C", "A\nB==", "MQ==\n", "🎉"} {
		b, e := base64.StdEncoding.DecodeString(s)
		r := record{ID: fmt.Sprint(i), Input: s, Accepted: e == nil}
		if e == nil {
			r.Hex = hex.EncodeToString(b)
		}
		f.Records = append(f.Records, r)
	}
	var originals struct {
		Records []struct {
			ID   string `json:"id"`
			JSON string `json:"protectedJSON"`
		}
	}
	b, e := os.ReadFile("../../Tests/OntMigrationTests/Fixtures/protection.json")
	check(e)
	check(json.Unmarshal(b, &originals))
	var original map[string]interface{}
	for _, r := range originals.Records {
		if r.ID == "P256-GCM" {
			check(json.Unmarshal([]byte(r.JSON), &original))
		}
	}
	if original == nil {
		panic("missing original key")
	}
	for _, field := range []string{"key", "salt"} {
		value := original[field].(string)
		alphabet := "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
		pad := len(value) - len(strings.TrimRight(value, "="))
		if pad < 1 || pad > 2 {
			panic("fixture needs padded base64")
		}
		noncanonical := []byte(value)
		pos := len(value) - pad - 1
		digit := strings.IndexByte(alphabet, noncanonical[pos])
		mask := 3
		if pad == 2 {
			mask = 15
		}
		noncanonical[pos] = alphabet[digit|mask]
		for _, spec := range []struct{ id, text string }{{"original", value}, {"extra-padding", value + "="}, {"CRLF", value[:4] + "\r\n" + value[4:]}, {"trailing-data", value + "AAAA"}, {"tab", "\t" + value}, {"nonzero-pad-bits", string(noncanonical)}} {
			fields := map[string]interface{}{}
			for k, v := range original {
				fields[k] = v
			}
			fields[field] = spec.text
			data, e := json.Marshal(fields)
			check(e)
			var key keypair.ProtectedKey
			err := json.Unmarshal(data, &key)
			r := protected{ID: field + "-" + spec.id, JSON: string(data), Accepted: err == nil}
			if err == nil {
				r.Key = hex.EncodeToString(key.Key)
				r.Salt = hex.EncodeToString(key.Salt)
			}
			f.Protected = append(f.Protected, r)
		}
	}
	return f
}
func main() {
	output := flag.String("output", "", "export")
	verify := flag.String("verify", "", "verify frozen")
	swift := flag.String("verify-swift", "", "verify Swift outputs")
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
			panic("base64 fixture changed")
		}
	case *swift != "":
		var out struct {
			Records   []record    `json:"records"`
			Protected []protected `json:"protectedKeys"`
		}
		b, e := os.ReadFile(*swift)
		check(e)
		check(json.Unmarshal(b, &out))
		if len(out.Records) != len(f.Records) || len(out.Protected) != len(f.Protected) {
			panic("incomplete outputs")
		}
		for i, o := range out.Records {
			r := f.Records[i]
			if o.ID != r.ID || o.Accepted != r.Accepted || (o.Accepted && o.Hex != r.Hex) {
				panic("Swift base64 differs: " + r.ID)
			}
		}
		for i, o := range out.Protected {
			r := f.Protected[i]
			if o.ID != r.ID || o.Accepted != r.Accepted || (o.Accepted && (o.Key != r.Key || o.Salt != r.Salt)) {
				panic("Swift protected base64 differs: " + r.ID)
			}
		}
	default:
		panic("specify output/verify/verify-swift")
	}
	fmt.Printf("Go checked %d Base64 vectors and %d protected-key JSON vectors\n", len(f.Records), len(f.Protected))
}
