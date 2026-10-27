// Fixed-clock policy vectors plus actual pinned SDK non-boundary checks.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"reflect"
	"time"

	sdk "github.com/ontio/ontology-go-sdk"
)

const layout = "2006-01-02T15:04:05Z"

type parsed struct {
	Input    string `json:"input"`
	Accepted bool   `json:"accepted"`
	Seconds  int64  `json:"seconds"`
}
type policy struct {
	ID                 string `json:"id"`
	Kind               string `json:"kind"`
	Now                int64  `json:"now"`
	ExpirationDate     string `json:"expirationDate,omitempty"`
	IssuanceDate       string `json:"issuanceDate,omitempty"`
	Expiration         int64  `json:"expiration"`
	NotBefore          int64  `json:"notBefore"`
	IssuedAt           int64  `json:"issuedAt"`
	ExpirationAccepted bool   `json:"expirationAccepted"`
	IssuanceAccepted   bool   `json:"issuanceAccepted"`
}
type fixture struct {
	Revision string   `json:"goSDKRevision"`
	Source   string   `json:"source"`
	Parsed   []parsed `json:"parsed"`
	Policy   []policy `json:"policy"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func build() fixture {
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "New time boundaries, not upstream credential test data. Parsed uses actual Go time.Parse UTC layout and Unix(). Fixed-clock comparisons transcribe the four pinned SDK methods with time.Now replaced by an explicit integer. Additional actual SDK methods are checked on stable non-boundary past/future/zero cases at execution; no node or signatures."}
	inputs := []string{"", "1970-01-01T00:00:00Z", "1969-12-31T23:59:59Z", "1969-12-31T23:59:59.999999999Z", "0000-01-01T00:00:00Z", "0000-02-29T00:00:00Z", "0001-01-01T00:00:00Z", "1582-10-04T00:00:00Z", "1582-10-15T00:00:00Z", "1900-02-29T00:00:00Z", "2000-02-29T12:34:56Z", "2100-02-29T00:00:00Z", "9999-12-31T23:59:59Z", "2020-06-29T10:11:36Z"}
	for _, year := range []int{0, 1, 4, 100, 400, 1582, 1600, 1900, 1970, 2000, 2024, 2100, 2400, 9999} {
		for _, month := range []int{1, 2, 3, 12} {
			inputs = append(inputs, fmt.Sprintf("%04d-%02d-01T00:00:00Z", year, month))
		}
	}
	for _, suffix := range []string{"0:00:00Z", "1:00:00Z", "01:00:00Z", "001:00:00Z", "23:59:59Z", "24:00:00Z", "00:60:00Z", "00:00:60Z", "00:00:00.1Z", "00:00:00,12345678901234567890Z", "00:00:00.Z", "00:00:00,Z", "00:00:00.1.2Z", "00:00:00.١Z", "00:00:00+00:00", "00:00:00z", "00:00:00Z ", "00:0:00Z", "00:00:0Z"} {
		inputs = append(inputs, "2024-02-29T"+suffix)
	}
	inputs = append(inputs, "2024-2-29T00:00:00Z", "2024-02-9T00:00:00Z", "2024-13-01T00:00:00Z", "2024-00-01T00:00:00Z", "2024-01-00T00:00:00Z", "2024-04-31T00:00:00Z", "2023-02-29T00:00:00Z", "-001-01-01T00:00:00Z", "10000-01-01T00:00:00Z", "２０２４-01-01T00:00:00Z", "2024-01-01t00:00:00Z", "2024-01-01 00:00:00Z")
	for _, s := range inputs {
		r := parsed{Input: s}
		t, e := time.Parse(layout, s)
		if e == nil {
			r.Accepted = true
			r.Seconds = t.Unix()
		}
		f.Parsed = append(f.Parsed, r)
		for _, now := range []int64{-62167219201, -1, 0, 1593425495, 1593425496, 1593425497, 253402300799} {
			x := policy{ID: fmt.Sprint(len(f.Policy)), Kind: "json", Now: now, ExpirationDate: s, IssuanceDate: s, ExpirationAccepted: s == "" || (e == nil && now <= t.Unix()), IssuanceAccepted: e == nil && now >= t.Unix()}
			f.Policy = append(f.Policy, x)
		}
	}
	for _, values := range [][3]int64{{0, 0, 0}, {-1, -1, -1}, {1, 1, 1}, {1593425496, 1593425496, 1593425496}, {0, 0, 1}, {0, 1, 0}, {-9223372036854775808, 9223372036854775807, 0}, {9223372036854775807, -9223372036854775808, 0}} {
		for _, now := range []int64{-9223372036854775808, -1, 0, 1, 1593425495, 1593425496, 1593425497, 9223372036854775807} {
			x := policy{ID: fmt.Sprint(len(f.Policy)), Kind: "jwt", Now: now, Expiration: values[0], NotBefore: values[1], IssuedAt: values[2], ExpirationAccepted: values[0] == 0 || now <= values[0], IssuanceAccepted: (values[1] == 0 || now >= values[1]) && (values[2] == 0 || now >= values[2])}
			f.Policy = append(f.Policy, x)
		}
	}
	return f
}
func actualSDKChecks() {
	service := new(sdk.Credential)
	for _, x := range []struct {
		date          string
		exp, issuance bool
	}{{"", true, false}, {"invalid", false, false}, {"1970-01-01T00:00:00Z", false, true}, {"9999-12-31T23:59:59Z", true, false}, {"0000-02-29T1:00:00,123Z", false, true}} {
		c := &sdk.VerifiableCredential{ExpirationDate: x.date, IssuanceDate: x.date}
		if (service.VerifyExpirationDate(c) == nil) != x.exp || (service.VerifyIssuanceDate(c) == nil) != x.issuance {
			panic("actual SDK JSON policy changed")
		}
	}
	for _, x := range []struct {
		e, n, i       int64
		exp, issuance bool
	}{{0, 0, 0, true, true}, {1, 1, 1, false, true}, {253402300799, 253402300799, 0, true, false}, {0, 0, 253402300799, true, false}} {
		j := &sdk.JWTCredential{Header: &sdk.Header{}, Payload: &sdk.Payload{Exp: x.e, Nbf: x.n, Iat: x.i}}
		s, e := j.ToString()
		check(e)
		if (service.VerifyJWTExpirationDate(s) == nil) != x.exp || (service.VerifyJWTIssuanceDate(s) == nil) != x.issuance {
			panic("actual SDK JWT policy changed")
		}
	}
	fmt.Println("Actual pinned SDK checked 5 JSON and 4 JWT stable past/future/zero cases; fixed-clock boundaries are separate")
}
func main() {
	out := flag.String("output", "", "explicit fixture export")
	verify := flag.String("verify", "", "frozen fixture")
	swift := flag.String("swift", "", "fresh Swift output")
	flag.Parse()
	f := build()
	actualSDKChecks()
	if *out != "" {
		b, e := json.MarshalIndent(f, "", "  ")
		check(e)
		check(os.WriteFile(*out, append(b, '\n'), 0644))
		fmt.Printf("Exported %d date parses and %d fixed-clock policies\n", len(f.Parsed), len(f.Policy))
		return
	}
	var old fixture
	b, e := os.ReadFile(*verify)
	check(e)
	check(json.Unmarshal(b, &old))
	if !reflect.DeepEqual(old, f) {
		panic("credential time fixture changed")
	}
	if *swift != "" {
		var got struct {
			Parsed []parsed `json:"parsed"`
			Policy []struct {
				ID                 string `json:"id"`
				ExpirationAccepted bool   `json:"expirationAccepted"`
				IssuanceAccepted   bool   `json:"issuanceAccepted"`
			} `json:"policy"`
		}
		b, e := os.ReadFile(*swift)
		check(e)
		check(json.Unmarshal(b, &got))
		if !reflect.DeepEqual(got.Parsed, f.Parsed) || len(got.Policy) != len(f.Policy) {
			panic("missing/changed Swift parsed dates")
		}
		for i, r := range got.Policy {
			w := f.Policy[i]
			if r.ID != w.ID || r.ExpirationAccepted != w.ExpirationAccepted || r.IssuanceAccepted != w.IssuanceAccepted {
				panic("Swift time policy mismatch: " + w.ID)
			}
		}
		fmt.Printf("Go checked %d fresh Swift date parses and %d fixed-clock policies\n", len(got.Parsed), len(got.Policy))
	}
	fmt.Println("Frozen credential time vectors verified")
}
