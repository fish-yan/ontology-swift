package main

import (
	"encoding/hex"
	"encoding/json"
	"testing"

	"github.com/ontio/ontology-crypto/keypair"
	signature "github.com/ontio/ontology-crypto/signature"
	sdk "github.com/ontio/ontology-go-sdk"
	"github.com/ontio/ontology/core/types"
)

// Synthetic oracle self-test only. This never emits physical acceptance evidence.
func validReports(t *testing.T) (report, report, peerRecord, publicFixture) {
	t.Helper()
	var fixture publicFixture
	if err := readJSON("../../../Tests/OntMigrationTests/Fixtures/cryptography.json", &fixture); err != nil {
		t.Fatal(err)
	}
	run := "0123456789abcdef0123456789abcdef"
	a := report{SchemaVersion: 1, RunID: run, Phase: "create", Passed: true, OperatingSystem: "synthetic oracle test", WalletRevision: 2}
	b := a
	b.Phase = "verify"
	b.KeychainCleared = true
	b.KeychainAttributes = map[string]string{"accessibility": "aku", "synchronizable": "false"}
	b.NetworkVersion = "ont-sdk-physical-smoke-v1"
	p := peerRecord{RunID: run, Method: "POST", Path: "/" + run}
	p.Body.Version = "2.0"
	p.Body.ID = "test"
	p.Body.Method = "getversion"
	p.Body.Params = []json.RawMessage{}
	schemes := map[string]signature.SignatureScheme{"P256": signature.SHA256withECDSA, "secp256k1": signature.SHA256withECDSA, "Ed25519": signature.SHA512withEDDSA}
	message := []byte("Ontology Swift physical-device Go interop:" + run)
	for _, item := range fixture.Keys {
		scheme, ok := schemes[item.ID]
		if !ok {
			continue
		}
		raw, err := hex.DecodeString(item.PrivateHex)
		if err != nil {
			t.Fatal(err)
		}
		key, err := keypair.DeserializePrivateKey(raw)
		if err != nil {
			t.Fatal(err)
		}
		sig, err := signature.Sign(scheme, key, message, nil)
		if err != nil {
			t.Fatal(err)
		}
		encoded, err := signature.Serialize(sig)
		if err != nil {
			t.Fatal(err)
		}
		b.Signatures = append(b.Signatures, signedRecord{KeyID: item.ID, Scheme: scheme.Name(), PublicKeyHex: item.PublicHex, SignatureHex: hex.EncodeToString(encoded), MessageHex: hex.EncodeToString(message)})
		if item.ID != "P256" {
			continue
		}
		params := &keypair.ScryptParam{N: 16, R: 8, P: 1, DKLen: 64}
		publicAddress := types.AddressFromPubKey(key.Public())
		address := publicAddress.ToBase58()
		protected, err := keypair.EncryptWithCustomScrypt(key, address, []byte{2}, params)
		if err != nil {
			t.Fatal(err)
		}
		account := &sdk.AccountData{ProtectedKey: *protected, PubKey: item.PublicHex, SigSch: scheme.Name(), IsDefault: true}
		wallet := sdk.WalletData{Name: "physical-device-committed", Version: "1.1", Extra: run, Scrypt: params, Accounts: []*sdk.AccountData{account}}
		data, err := json.Marshal(wallet)
		if err != nil {
			t.Fatal(err)
		}
		a.WalletJSON = string(data)
		b.WalletJSON = string(data)
	}
	return a, b, p, fixture
}

func TestCompletePublicReportPair(t *testing.T) {
	a, b, p, f := validReports(t)
	if err := verifyReports(a, b, p, f); err != nil {
		t.Fatal(err)
	}
}

func TestRejectTamperedOrIncompleteReports(t *testing.T) {
	for _, name := range []string{"run-replay", "wallet-changed", "signature-tampered", "duplicate-key", "wrong-keychain-policy", "wrong-passcode-policy", "not-cleaned", "broadcast-request", "missing-scheme"} {
		t.Run(name, func(t *testing.T) {
			a, b, p, f := validReports(t)
			switch name {
			case "run-replay":
				b.RunID = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
			case "wallet-changed":
				b.WalletJSON += " "
			case "signature-tampered":
				b.Signatures[0].SignatureHex = "00"
			case "duplicate-key":
				b.Signatures[1] = b.Signatures[0]
			case "wrong-keychain-policy":
				b.KeychainAttributes["accessibility"] = "ak"
			case "wrong-passcode-policy":
				b.KeychainAttributes["accessibility"] = "akpu"
			case "not-cleaned":
				b.KeychainCleared = false
			case "broadcast-request":
				p.Body.Method = "sendrawtransaction"
			case "missing-scheme":
				b.Signatures = b.Signatures[:2]
			}
			if err := verifyReports(a, b, p, f); err == nil {
				t.Fatal("invalid report accepted")
			}
		})
	}
}
