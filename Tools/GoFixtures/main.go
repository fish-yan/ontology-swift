// Package main exports public test vectors without contacting a node.
package main

import (
	"crypto/ecdsa"
	"crypto/ed25519"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"path/filepath"

	"github.com/ontio/ontology-crypto/ec"
	"github.com/ontio/ontology-crypto/keypair"
	signature "github.com/ontio/ontology-crypto/signature"
	sdk "github.com/ontio/ontology-go-sdk"
	"github.com/ontio/ontology/common"
	"github.com/ontio/ontology/core/types"
	"golang.org/x/crypto/scrypt"
)

const revision = "7be3a87f67896f1f18a0c404107896d244d00f4a"
const testPrivate = "75de8489fcb2dcaf2ef3cd607feffde18789de7da129b5e97c81e001793cb7cf"

type cryptoVector struct {
	Name            string `json:"name"`
	Scheme          byte   `json:"scheme"`
	Curve           string `json:"curve"`
	PrivateKeyHex   string `json:"privateKeyHex"`
	PublicKeyHex    string `json:"publicKeyHex"`
	RawPublicKeyHex string `json:"rawPublicKeyHex"`
	MessageHex      string `json:"messageHex"`
	SignatureHex    string `json:"signatureHex"`
}

type fixture struct {
	SchemaVersion  int              `json:"schemaVersion"`
	GoSDKRevision  string           `json:"goSDKRevision"`
	Source         string           `json:"source"`
	Classification string           `json:"classification"`
	Crypto         []cryptoVector   `json:"crypto"`
	HD             []map[string]any `json:"hd"`
	Scrypt         map[string]any   `json:"scrypt"`
	Transfer       map[string]any   `json:"transfer"`
}

func must[T any](value T, err error) T {
	if err != nil {
		panic(err)
	}
	return value
}
func fromHex(value string) []byte { return must(hex.DecodeString(value)) }

func main() {
	output := flag.String("output", "Tests/OntMigrationTests/Fixtures/compatibility.json", "fixture output")
	verify := flag.String("verify-swift", "", "verify Swift-generated signature records")
	group := flag.String("verify-group", "", "required signature group: base or extra")
	reference := flag.String("reference", "../../Tests/OntMigrationTests/Fixtures/compatibility.json", "canonical fixture")
	flag.Parse()
	if *verify != "" {
		var records []cryptoVector
		must(0, json.Unmarshal(must(os.ReadFile(*verify)), &records))
		var canonical fixture
		must(0, json.Unmarshal(must(os.ReadFile(*reference)), &canonical))
		if canonical.GoSDKRevision != revision {
			panic("reference revision differs from baseline")
		}
		must(0, verifyRecords(records, canonical.Crypto, *group))
		fmt.Printf("Go accepted %d Swift signatures\n", len(records))
		return
	}
	result := fixture{SchemaVersion: 1, GoSDKRevision: revision,
		Source:         "ont_sdk_test.go:TestParseNativeTxPayload, TestOntologySdk_GenerateMnemonicCodesStr; ontology-crypto v1.2.2",
		Classification: "derived-from-upstream-scenarios; fixed public test keys; signatures sampled once"}
	curves := []byte{keypair.P224, keypair.P256, keypair.P384, keypair.P521, keypair.P224, keypair.P256, keypair.P384, keypair.P521, keypair.P256, keypair.SM2P256V1, keypair.ED25519, keypair.SECP256K1}
	schemes := []signature.SignatureScheme{0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 1}
	for i, curveLabel := range curves {
		scheme := schemes[i]
		var private keypair.PrivateKey
		var rawPublic []byte
		scalar := fromHex(testPrivate)
		curveName := "ed25519"
		if curveLabel == keypair.ED25519 {
			private = ed25519.NewKeyFromSeed(scalar)
			rawPublic = []byte(private.Public().(ed25519.PublicKey))
		} else {
			curve := must(keypair.GetCurve(curveLabel))
			curveName = curve.Params().Name
			size := (curve.Params().BitSize + 7) / 8
			if size < len(scalar) {
				scalar = scalar[len(scalar)-size:]
			}
			rawScalar := make([]byte, size)
			copy(rawScalar[size-len(scalar):], scalar)
			scalar = rawScalar
			algorithm := ec.ECDSA
			if curveLabel == keypair.SM2P256V1 {
				algorithm = ec.SM2
			}
			private = &ec.PrivateKey{Algorithm: algorithm, PrivateKey: ec.ConstructPrivateKey(scalar, curve)}
			rawPublic = ec.EncodePublicKey(private.(*ec.PrivateKey).PrivateKey.Public().(*ecdsa.PublicKey), true)
		}
		message := []byte("ontology-swift compatibility probe")
		sig := must(signature.Sign(scheme, private, message, nil))
		if !signature.Verify(private.Public(), message, sig) {
			panic("Go self-verification failed")
		}
		result.Crypto = append(result.Crypto, cryptoVector{Name: scheme.Name() + "/" + curveName, Scheme: byte(scheme), Curve: curveName,
			PrivateKeyHex: hex.EncodeToString(scalar), PublicKeyHex: hex.EncodeToString(keypair.SerializePublicKey(private.Public())),
			RawPublicKeyHex: hex.EncodeToString(rawPublic), MessageHex: hex.EncodeToString(message), SignatureHex: hex.EncodeToString(must(signature.Serialize(sig)))})
	}
	ont := sdk.NewOntologySdk()
	mnemonic := "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
	for _, index := range []uint32{0, 1, 10} {
		private := must(ont.GetPrivateKeyFromMnemonicCodesStrBip44(mnemonic, index))
		account := must(sdk.NewAccountFromPrivateKey(private, signature.SHA256withECDSA))
		result.HD = append(result.HD, map[string]any{"mnemonic": mnemonic, "passphrase": "", "index": index, "path": fmt.Sprintf("m/44'/1024'/0'/0/%d", index), "privateKeyHex": hex.EncodeToString(private), "publicKeyHex": hex.EncodeToString(keypair.SerializePublicKey(account.PublicKey)), "address": account.Address.ToBase58()})
	}
	derived := must(scrypt.Key([]byte("password"), []byte("NaCl"), 1024, 8, 1, 64))
	result.Scrypt = map[string]any{"password": "password", "saltHex": hex.EncodeToString([]byte("NaCl")), "n": 1024, "r": 8, "p": 1, "length": 64, "derivedKeyHex": hex.EncodeToString(derived)}
	account := must(sdk.NewAccountFromPrivateKey(fromHex(testPrivate), signature.SHA256withECDSA))
	tx := must(ont.Native.Ont.NewTransferTransaction(2500, 20000, account.Address, account.Address, 100))
	tx.Nonce = 0x11223344
	tx.Payer = account.Address
	immutable := must(tx.IntoImmutable())
	result.Transfer = map[string]any{"privateKeyHex": testPrivate, "address": account.Address.ToBase58(), "addressHex": hex.EncodeToString(account.Address[:]), "publicKeyHex": hex.EncodeToString(keypair.SerializePublicKey(account.PublicKey)), "nonce": tx.Nonce, "gasPrice": tx.GasPrice, "gasLimit": tx.GasLimit, "amount": 100, "payloadHex": hex.EncodeToString(common.SerializeToBytes(tx.Payload)), "rawTransactionHex": hex.EncodeToString(immutable.ToArray()), "hashHex": immutable.Hash().ToHexString()}
	// Ensure the exported transaction is accepted by the same protocol decoder.
	_ = must(types.TransactionFromRawBytes(immutable.ToArray()))
	encoded := must(json.MarshalIndent(result, "", "  "))
	must(0, os.MkdirAll(filepath.Dir(*output), 0755))
	must(0, os.WriteFile(*output, append(encoded, '\n'), 0644))
	fmt.Printf("Exported %d signature vectors, %d HD vectors and an offline transfer\n", len(result.Crypto), len(result.HD))
}

// verifyRecords binds successful cryptography to the complete expected test set.
func verifyRecords(records, reference []cryptoVector, group string) error {
	if group != "base" && group != "extra" {
		return fmt.Errorf("verify-group must be base or extra")
	}
	expected := make(map[string]cryptoVector)
	for _, vector := range reference {
		base := (vector.Scheme == 1 && (vector.Curve == "P-256" || vector.Curve == "secp256k1")) ||
			(vector.Scheme == 2 && vector.Curve == "P-384") ||
			(vector.Scheme == 3 && vector.Curve == "P-521") ||
			(vector.Scheme == 10 && vector.Curve == "ed25519")
		if (group == "base") == base {
			expected[vector.Name] = vector
		}
	}
	required := 5
	if group == "extra" {
		required = 7
	}
	if len(expected) != required || len(records) != required {
		return fmt.Errorf("%s requires exactly %d vectors", group, required)
	}
	seen := make(map[string]bool)
	for _, record := range records {
		original, ok := expected[record.Name]
		if !ok || seen[record.Name] {
			return fmt.Errorf("unexpected or duplicate vector: %s", record.Name)
		}
		seen[record.Name] = true
		if record.Scheme != original.Scheme || record.Curve != original.Curve ||
			record.PublicKeyHex != original.PublicKeyHex || record.RawPublicKeyHex != original.RawPublicKeyHex ||
			record.MessageHex != original.MessageHex {
			return fmt.Errorf("vector provenance mismatch: %s", record.Name)
		}
		publicBytes, err := hex.DecodeString(record.PublicKeyHex)
		if err != nil {
			return fmt.Errorf("invalid public key hex: %w", err)
		}
		public, err := keypair.DeserializePublicKey(publicBytes)
		if err != nil {
			return err
		}
		signatureBytes, err := hex.DecodeString(record.SignatureHex)
		if err != nil {
			return fmt.Errorf("invalid signature hex: %w", err)
		}
		sig, err := signature.Deserialize(signatureBytes)
		if err != nil {
			return err
		}
		if byte(sig.Scheme) != record.Scheme {
			return fmt.Errorf("signature scheme mismatch: %s", record.Name)
		}
		message, err := hex.DecodeString(record.MessageHex)
		if err != nil {
			return err
		}
		if !signature.Verify(public, message, sig) {
			return fmt.Errorf("Swift signature rejected: %s", record.Name)
		}
	}
	return nil
}
