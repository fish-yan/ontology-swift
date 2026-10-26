// Public deterministic key inputs and frozen Go signature samples for stage 2.
package main

import (
	"bytes"
	"crypto/ed25519"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"reflect"

	ethcrypto "github.com/ethereum/go-ethereum/crypto"
	"github.com/ontio/ontology-crypto/ec"
	"github.com/ontio/ontology-crypto/keypair"
	signature "github.com/ontio/ontology-crypto/signature"
)

const revision = "7be3a87f67896f1f18a0c404107896d244d00f4a"

type keyVector struct {
	ID                   string `json:"id"`
	Native               bool   `json:"native"`
	Algorithm            byte   `json:"algorithm"`
	Curve                byte   `json:"curve"`
	PrivateHex           string `json:"privateHex"`
	PublicHex            string `json:"publicHex"`
	UncompressedHex      string `json:"uncompressedHex"`
	SerializedPublicHex  string `json:"serializedPublicHex"`
	SerializedPrivateHex string `json:"serializedPrivateHex"`
}
type signatureVector struct {
	Name         string `json:"name"`
	KeyID        string `json:"keyID"`
	Scheme       byte   `json:"scheme"`
	InputMode    string `json:"inputMode"`
	MessageHex   string `json:"messageHex"`
	GoVerifyHex  string `json:"goVerifyHex"`
	IdentityHex  string `json:"identityHex"`
	SignatureHex string `json:"signatureHex"`
	Group        string `json:"group"`
}
type rejection struct {
	KeyID   string `json:"keyID"`
	Scheme  byte   `json:"scheme"`
	GoError string `json:"goError"`
}

type fixture struct {
	Rejections  []rejection       `json:"rejections"`
	Revision    string            `json:"goSDKRevision"`
	Source      string            `json:"source"`
	SchemeNames []string          `json:"schemeNames"`
	Keys        []keyVector       `json:"keys"`
	Signatures  []signatureVector `json:"signatures"`
}

func check(err error) {
	if err != nil {
		panic(err)
	}
}
func decode(s string) []byte { b, e := hex.DecodeString(s); check(e); return b }

func checkIdentity(sig *signature.Signature, record signatureVector) {
	if record.Scheme != 9 {
		return
	}
	actual, ok := sig.Value.(*signature.SM2Signature)
	if !ok || hex.EncodeToString([]byte(actual.ID)) != record.IdentityHex {
		panic("SM2 signature identity differs from metadata")
	}
}

// EthereumPrivateKey embeds ecdsa.PrivateKey.Public, which returns the unwrapped
// Go type. SDK Account stores the Ethereum wrapper separately; do the same here.
func publicKey(key keypair.PrivateKey) keypair.PublicKey {
	if ethereum, ok := key.(*ec.EthereumPrivateKey); ok {
		return &ec.EthereumPublicKey{&ethereum.PrivateKey.PublicKey}
	}
	return key.Public()
}

func keys() ([]keyVector, map[string]keypair.PrivateKey) {
	records := []keyVector{}
	private := map[string]keypair.PrivateKey{}
	for _, item := range []struct {
		id               string
		algorithm, curve byte
	}{
		{"P224", 0x12, 1}, {"P256", 0x12, 2}, {"P384", 0x12, 3}, {"P521", 0x12, 4},
		{"secp256k1", 0x12, 5}, {"SM2", 0x13, 20}, {"Ed25519", 0x14, 25}, {"Ethereum", 0x15, 5}, {"SM2-P256", 0x13, 2}, {"ECDSA-SM2", 0x12, 20},
	} {
		var key keypair.PrivateKey
		var raw, public, uncompressed []byte
		switch item.algorithm {
		case 0x12, 0x13:
			curve, err := keypair.GetCurve(item.curve)
			check(err)
			size := (curve.Params().BitSize + 7) / 8
			raw = make([]byte, size)
			raw[size-1] = 1
			algorithm := ec.ECDSA
			if item.algorithm == 0x13 {
				algorithm = ec.SM2
			}
			ecKey := &ec.PrivateKey{Algorithm: algorithm, PrivateKey: ec.ConstructPrivateKey(raw, curve)}
			key = ecKey
			public = ec.EncodePublicKey(&ecKey.PublicKey, true)
			uncompressed = ec.EncodePublicKey(&ecKey.PublicKey, false)
		case 0x14:
			raw = make([]byte, 32)
			for i := range raw {
				raw[i] = byte(i)
			}
			key = ed25519.NewKeyFromSeed(raw)
			public = key.Public().(ed25519.PublicKey)
			uncompressed = public
		case 0x15:
			raw = make([]byte, 32)
			raw[31] = 1
			ecKey, err := ethcrypto.ToECDSA(raw)
			check(err)
			key = &ec.EthereumPrivateKey{ecKey}
			public = ethcrypto.FromECDSAPub(&ecKey.PublicKey)
			uncompressed = public
		}
		private[item.id] = key
		records = append(records, keyVector{ID: item.id, Native: item.curve != 1 && item.curve != 20, Algorithm: item.algorithm, Curve: item.curve,
			PrivateHex: hex.EncodeToString(raw), PublicHex: hex.EncodeToString(public), UncompressedHex: hex.EncodeToString(uncompressed),
			SerializedPublicHex: hex.EncodeToString(keypair.SerializePublicKey(publicKey(key))), SerializedPrivateHex: hex.EncodeToString(keypair.SerializePrivateKey(key))})
	}
	return records, private
}

func export(metadataOnly bool) fixture {
	records, private := keys()
	result := fixture{Revision: revision, Source: "ontology-crypto v1.2.2 keypair/signature; fixed scalar 1 and Ed25519 seed 00..1f; randomized EC/SM2 signatures sampled once", Keys: records}
	message := []byte("ontology Swift crypto vectors\x00v1")
	add := func(id string, scheme byte, input []byte, mode string, identity []byte) {
		var option any
		verify := input
		if scheme == 9 {
			option = string(identity)
		}
		if scheme == 11 {
			option = mode == "message"
			if mode == "message" && len(input) == 32 {
				verify = ethcrypto.Keccak256(input)
			}
		}
		var encoded []byte
		if !metadataOnly {
			sig, err := signature.Sign(signature.SignatureScheme(scheme), private[id], input, option)
			check(err)
			encoded, err = signature.Serialize(sig)
			check(err)
			parsed, err := signature.Deserialize(encoded)
			check(err)
			if !signature.Verify(publicKey(private[id]), verify, parsed) {
				panic("Go signature failed")
			}
		}
		group := "native"
		if id == "P224" || id == "SM2" || id == "ECDSA-SM2" || scheme == 8 || scheme == 9 {
			group = "extra"
		}
		name := fmt.Sprintf("%s/%d/%s/%s/%d", id, scheme, mode, hex.EncodeToString(identity), len(result.Signatures))
		result.Signatures = append(result.Signatures, signatureVector{name, id, scheme, mode, hex.EncodeToString(input), hex.EncodeToString(verify), hex.EncodeToString(identity), hex.EncodeToString(encoded), group})
	}
	for _, id := range []string{"P224", "P256", "P384", "P521", "secp256k1"} {
		for scheme := byte(0); scheme <= 8; scheme++ {
			add(id, scheme, message, "message", nil)
		}
	}
	for _, identity := range []string{"", "ontology-swift", "本体"} {
		add("SM2", 9, message, "message", []byte(identity))
	}
	add("Ed25519", 10, message, "message", nil)
	add("Ethereum", 11, message, "message", nil)
	add("Ethereum", 11, ethcrypto.Keccak256(message), "ethereumDigest", nil)
	add("Ethereum", 11, bytes.Repeat([]byte{0x42}, 32), "message", nil)
	add("Ethereum", 11, append([]byte{1}, message...), "message", nil)
	for _, id := range []string{"SM2", "SM2-P256", "ECDSA-SM2"} {
		for scheme := byte(0); scheme <= 8; scheme++ {
			add(id, scheme, message, "message", nil)
		}
	}
	add("ECDSA-SM2", 9, message, "message", nil)
	add("ECDSA-SM2", 9, message, "message", []byte("ontology-swift"))
	for _, item := range []struct {
		id     string
		scheme byte
	}{{"P256", 9}, {"P256", 10}, {"Ed25519", 1}, {"Ethereum", 1}} {
		_, err := signature.Sign(signature.SignatureScheme(item.scheme), private[item.id], message, nil)
		if err == nil {
			panic("expected Go signing rejection")
		}
		result.Rejections = append(result.Rejections, rejection{item.id, item.scheme, err.Error()})
	}
	for scheme := byte(0); scheme < 12; scheme++ {
		result.SchemeNames = append(result.SchemeNames, signature.SignatureScheme(scheme).Name())
	}
	return result
}

func main() {
	output := flag.String("output", "../../Tests/OntMigrationTests/Fixtures/cryptography.json", "explicit fixture export")
	reference := flag.String("reference", "../../Tests/OntMigrationTests/Fixtures/cryptography.json", "canonical fixture")
	verifyFixture := flag.Bool("verify-fixture", false, "verify frozen fixture without regenerating randomized signatures")
	verifySwift := flag.String("verify-swift", "", "Swift signature records")
	group := flag.String("group", "", "native or extra")
	accountDefaults := flag.Bool("account-defaults", false, "verify Account.Sign records using its default SM2 identity")
	flag.Parse()
	if !*verifyFixture && *verifySwift == "" {
		data, err := json.MarshalIndent(export(false), "", "  ")
		check(err)
		check(os.WriteFile(*output, append(data, '\n'), 0644))
		fmt.Println("Exported stage 2 keys and signatures")
		return
	}
	var canonical fixture
	raw, err := os.ReadFile(*reference)
	check(err)
	check(json.Unmarshal(raw, &canonical))
	if canonical.Revision != revision {
		panic("wrong fixture revision")
	}
	expectedKeys, private := keys()
	if !reflect.DeepEqual(expectedKeys, canonical.Keys) {
		panic("key encoding differs from pinned Go")
	}
	expectedMetadata := export(true)
	if len(canonical.Signatures) != len(expectedMetadata.Signatures) {
		panic("missing canonical signature cases")
	}
	expectedNames := []string{}
	for scheme := byte(0); scheme < 12; scheme++ {
		expectedNames = append(expectedNames, signature.SignatureScheme(scheme).Name())
	}
	if !reflect.DeepEqual(expectedNames, canonical.SchemeNames) {
		panic("signature scheme names differ from Go")
	}
	for index, expected := range expectedMetadata.Signatures {
		expected.SignatureHex = canonical.Signatures[index].SignatureHex
		if !reflect.DeepEqual(expected, canonical.Signatures[index]) {
			panic("canonical signature coverage or metadata differs from Go specifications")
		}
	}
	if !reflect.DeepEqual(expectedMetadata.Rejections, canonical.Rejections) {
		panic("signing rejection cases differ from Go")
	}
	if *verifyFixture {
		seen := map[string]bool{}
		for _, record := range canonical.Signatures {
			if seen[record.Name] {
				panic("duplicate canonical name")
			}
			seen[record.Name] = true
			sig, err := signature.Deserialize(decode(record.SignatureHex))
			check(err)
			checkIdentity(sig, record)
			if byte(sig.Scheme) != record.Scheme || !signature.Verify(publicKey(private[record.KeyID]), decode(record.GoVerifyHex), sig) {
				panic("invalid canonical signature")
			}
		}
		fmt.Println("Go validated 10 key encodings and 82 frozen signatures")
		return
	}
	if *group != "native" && *group != "extra" {
		panic("group must be native or extra")
	}
	expected := map[string]signatureVector{}
	for _, record := range canonical.Signatures {
		if record.Group == *group {
			expected[record.Name] = record
		}
	}
	var records []signatureVector
	raw, err = os.ReadFile(*verifySwift)
	check(err)
	check(json.Unmarshal(raw, &records))
	if len(records) != len(expected) {
		panic("incomplete Swift signature coverage")
	}
	seen := map[string]bool{}
	for _, record := range records {
		original, ok := expected[record.Name]
		if !ok || seen[record.Name] {
			panic("unknown or duplicate signature case")
		}
		seen[record.Name] = true
		original.SignatureHex = record.SignatureHex
		if *accountDefaults && original.Scheme == 9 {
			original.IdentityHex = ""
		}
		if !reflect.DeepEqual(original, record) {
			panic("signature metadata differs from canonical fixture")
		}
		sig, err := signature.Deserialize(decode(record.SignatureHex))
		check(err)
		checkIdentity(sig, record)
		if byte(sig.Scheme) != record.Scheme || !signature.Verify(publicKey(private[record.KeyID]), decode(record.GoVerifyHex), sig) {
			panic("Swift signature rejected by Go")
		}
	}
	fmt.Printf("Go accepted %d production Swift signatures (%s)\n", len(records), *group)
}
