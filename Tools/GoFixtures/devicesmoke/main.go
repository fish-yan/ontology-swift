// Independent verifier for actual test-app reports. Test data is public only.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"

	"github.com/ontio/ontology-crypto/keypair"
	signature "github.com/ontio/ontology-crypto/signature"
	sdk "github.com/ontio/ontology-go-sdk"
	"github.com/ontio/ontology/core/types"
)

type signedRecord struct {
	KeyID        string `json:"keyID"`
	Scheme       string `json:"scheme"`
	PublicKeyHex string `json:"publicKeyHex"`
	SignatureHex string `json:"signatureHex"`
	MessageHex   string `json:"messageHex"`
}
type report struct {
	SchemaVersion      int               `json:"schemaVersion"`
	RunID              string            `json:"runID"`
	Phase              string            `json:"phase"`
	Passed             bool              `json:"passed"`
	OperatingSystem    string            `json:"operatingSystem"`
	WalletJSON         string            `json:"walletJSON"`
	WalletRevision     uint64            `json:"walletRevision"`
	Signatures         []signedRecord    `json:"signatures"`
	NetworkVersion     string            `json:"networkVersion"`
	KeychainAttributes map[string]string `json:"keychainAttributes"`
	KeychainCleared    bool              `json:"keychainCleared"`
	Error              *string           `json:"error"`
}
type publicFixture struct {
	Revision string `json:"goSDKRevision"`
	Keys     []struct {
		ID         string `json:"id"`
		PublicHex  string `json:"serializedPublicHex"`
		PrivateHex string `json:"serializedPrivateHex"`
	} `json:"keys"`
}
type peerRecord struct {
	RunID  string `json:"runID"`
	Method string `json:"method"`
	Path   string `json:"path"`
	Body   struct {
		Version string            `json:"jsonrpc"`
		ID      string            `json:"id"`
		Method  string            `json:"method"`
		Params  []json.RawMessage `json:"params"`
	} `json:"body"`
}

func readJSON(path string, out any) error {
	file, err := os.Open(path)
	if err != nil {
		return err
	}
	defer file.Close()
	decoder := json.NewDecoder(io.LimitReader(file, 2*1024*1024))
	if err = decoder.Decode(out); err != nil {
		return err
	}
	var trailing any
	if decoder.Decode(&trailing) != io.EOF {
		return errors.New("trailing JSON")
	}
	return nil
}
func decode(s string) ([]byte, error) { return hex.DecodeString(s) }
func verifyReports(create, verify report, peer peerRecord, fixture publicFixture) error {
	if fixture.Revision != "7be3a87f67896f1f18a0c404107896d244d00f4a" {
		return errors.New("fixture baseline")
	}
	run, err := hex.DecodeString(create.RunID)
	if err != nil || len(run) != 16 || create.RunID != verify.RunID {
		return errors.New("run ID")
	}
	if create.SchemaVersion != 1 || verify.SchemaVersion != 1 || create.Phase != "create" || verify.Phase != "verify" || !create.Passed || !verify.Passed || create.Error != nil || verify.Error != nil {
		return errors.New("failed/incomplete report")
	}
	if create.OperatingSystem == "" || create.OperatingSystem != verify.OperatingSystem || create.WalletRevision != 2 || verify.WalletRevision != 2 {
		return errors.New("runtime/revision mismatch")
	}
	if create.KeychainCleared || !verify.KeychainCleared || len(create.Signatures) != 0 || create.NetworkVersion != "" {
		return errors.New("phase boundary")
	}
	if create.WalletJSON == "" || create.WalletJSON != verify.WalletJSON {
		return errors.New("wallet changed across process restart")
	}
	// kSecAttrAccessibleWhenUnlockedThisDeviceOnly; akpu is the distinct passcode-only policy.
	if verify.KeychainAttributes["accessibility"] != "aku" || verify.KeychainAttributes["synchronizable"] != "false" {
		return errors.New("keychain attributes")
	}
	const version = "ont-sdk-physical-smoke-v1"
	if verify.NetworkVersion != version || peer.RunID != verify.RunID || peer.Method != "POST" || peer.Path != "/"+verify.RunID || peer.Body.Version != "2.0" || peer.Body.ID == "" || peer.Body.Method != "getversion" || peer.Body.Params == nil || len(peer.Body.Params) != 0 {
		return errors.New("controlled peer request/result")
	}
	keys := map[string]string{}
	private := map[string]string{}
	for _, k := range fixture.Keys {
		keys[k.ID] = k.PublicHex
		private[k.ID] = k.PrivateHex
	}
	schemes := map[string]signature.SignatureScheme{"P256": signature.SHA256withECDSA, "secp256k1": signature.SHA256withECDSA, "Ed25519": signature.SHA512withEDDSA}
	if len(verify.Signatures) != len(schemes) {
		return errors.New("incomplete signature schemes")
	}
	seen := map[string]bool{}
	message := []byte("Ontology Swift physical-device Go interop:" + verify.RunID)
	for _, record := range verify.Signatures {
		scheme, ok := schemes[record.KeyID]
		if !ok || seen[record.KeyID] || record.PublicKeyHex != keys[record.KeyID] || record.Scheme != scheme.Name() {
			return errors.New("key/scheme binding")
		}
		seen[record.KeyID] = true
		msg, e := decode(record.MessageHex)
		if e != nil || !bytes.Equal(msg, message) {
			return errors.New("signature message binding")
		}
		pubBytes, e := decode(record.PublicKeyHex)
		if e != nil {
			return e
		}
		pub, e := keypair.DeserializePublicKey(pubBytes)
		if e != nil {
			return e
		}
		raw, e := decode(record.SignatureHex)
		if e != nil {
			return e
		}
		sig, e := signature.Deserialize(raw)
		if e != nil || sig.Scheme != scheme || !signature.Verify(pub, msg, sig) {
			return errors.New("Go signature verification")
		}
	}
	var wallet sdk.WalletData
	if err = json.Unmarshal([]byte(verify.WalletJSON), &wallet); err != nil {
		return err
	}
	if wallet.Name != "physical-device-committed" || wallet.Version != "1.1" || wallet.Extra != verify.RunID || wallet.Scrypt == nil || len(wallet.Accounts) != 1 || len(wallet.Identities) != 0 {
		return errors.New("Go wallet metadata")
	}
	s := wallet.Scrypt
	if s.N != 16 || s.R != 8 || s.P != 1 || s.DKLen != 64 {
		return errors.New("public-test KDF parameters")
	}
	account := wallet.Accounts[0]
	if account == nil || !account.IsDefault || account.Lock || account.PubKey != keys["P256"] || account.SigSch != signature.SHA256withECDSA.Name() || account.EncAlg != "aes-256-gcm" {
		return errors.New("Go account metadata")
	}
	key, e := keypair.DecryptWithCustomScrypt(&account.ProtectedKey, []byte{2}, s)
	if e != nil {
		return fmt.Errorf("Go wallet decrypt: %w", e)
	}
	if hex.EncodeToString(keypair.SerializePrivateKey(key)) != private["P256"] || hex.EncodeToString(keypair.SerializePublicKey(key.Public())) != keys["P256"] {
		return errors.New("Go wallet private/public key mismatch")
	}
	address := types.AddressFromPubKey(key.Public())
	if account.Address != address.ToBase58() {
		return errors.New("Go wallet address mismatch")
	}
	return nil
}
func main() {
	createPath := flag.String("create", "", "create-phase report")
	verifyPath := flag.String("verify", "", "verify-phase report")
	peerPath := flag.String("peer", "", "single accepted peer request JSON")
	fixturePath := flag.String("fixture", "../../Tests/OntMigrationTests/Fixtures/cryptography.json", "frozen public key fixture")
	flag.Parse()
	var a, b report
	var p peerRecord
	var f publicFixture
	paths := []struct {
		path string
		out  any
	}{{*createPath, &a}, {*verifyPath, &b}, {*peerPath, &p}, {*fixturePath, &f}}
	for _, item := range paths {
		if err := readJSON(item.path, item.out); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
	}
	if err := verifyReports(a, b, p, f); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	fmt.Println("Go verified three fresh P256/secp256k1/Ed25519 signatures, encrypted wallet exchange, run/phase binding and one controlled RPC request; physical execution provenance must be checked separately")
}
