package main

import (
	"encoding/json"
	"os"
	"testing"
)

func TestSignatureCoverageGate(t *testing.T) {
	var reference fixture
	data, err := os.ReadFile("../../Tests/OntMigrationTests/Fixtures/compatibility.json")
	if err != nil {
		t.Fatal(err)
	}
	if err = json.Unmarshal(data, &reference); err != nil {
		t.Fatal(err)
	}
	var base, extra []cryptoVector
	for _, v := range reference.Crypto {
		if v.Scheme == 1 || v.Scheme == 2 || v.Scheme == 3 || v.Scheme == 10 {
			base = append(base, v)
		} else {
			extra = append(extra, v)
		}
	}
	for _, tc := range []struct {
		name    string
		group   string
		records []cryptoVector
		change  func([]cryptoVector)
		valid   bool
	}{
		{"complete base", "base", base, nil, true},
		{"complete extra", "extra", extra, nil, true},
		{"missing vector", "base", base[:4], nil, false},
		{"empty set", "base", nil, nil, false},
		{"duplicate vector", "base", base, func(v []cryptoVector) { v[1] = v[0] }, false},
		{"different message", "base", base, func(v []cryptoVector) { v[0].MessageHex = "00" }, false},
		{"different key", "base", base, func(v []cryptoVector) { v[0].PublicKeyHex = v[1].PublicKeyHex }, false},
		{"different curve", "base", base, func(v []cryptoVector) { v[0].Curve = "secp256k1" }, false},
		{"different scheme", "base", base, func(v []cryptoVector) { v[0].Scheme = 9 }, false},
		{"wrong signature", "base", base, func(v []cryptoVector) { v[0].SignatureHex = v[1].SignatureHex }, false},
		{"malformed hex", "base", base, func(v []cryptoVector) { v[0].SignatureHex = "zz" }, false},
		{"unknown group", "other", base, nil, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			records := append([]cryptoVector(nil), tc.records...)
			if tc.change != nil {
				tc.change(records)
			}
			err := verifyRecords(records, reference.Crypto, tc.group)
			if (err == nil) != tc.valid {
				t.Fatalf("valid=%t error=%v", tc.valid, err)
			}
		})
	}
}
