// Go encrypted-key fixtures. Fixed salt/passwords are PUBLIC TEST DATA ONLY.
package main

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"reflect"

	"github.com/ontio/ontology-crypto/ec"
	"github.com/ontio/ontology-crypto/keypair"
	"golang.org/x/crypto/ed25519"
	"golang.org/x/crypto/scrypt"
)

type record struct {
	ID            string              `json:"id"`
	Native        bool                `json:"native"`
	Source        string              `json:"source"`
	PrivateHex    string              `json:"privateHex"`
	PasswordHex   string              `json:"passwordHex"`
	Parameters    keypair.ScryptParam `json:"parameters"`
	ProtectedJSON string              `json:"protectedJSON"`
}
type fixture struct {
	Revision string   `json:"goSDKRevision"`
	Records  []record `json:"records"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func decode(s string) []byte { d, e := hex.DecodeString(s); check(e); return d }
func export() fixture {
	raw, e := os.ReadFile("../../Tests/OntMigrationTests/Fixtures/cryptography.json")
	check(e)
	var input struct {
		Keys []struct {
			ID                   string `json:"id"`
			Native               bool   `json:"native"`
			SerializedPrivateHex string `json:"serializedPrivateHex"`
		} `json:"keys"`
	}
	check(json.Unmarshal(raw, &input))
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a"}
	fixedSalt := decode("000102030405060708090a0b0c0d0e0f")
	add := func(id string, native bool, source string, private keypair.PrivateKey, password []byte, parameters keypair.ScryptParam, protected *keypair.ProtectedKey) {
		actual, e := keypair.DecryptWithCustomScrypt(protected, password, &parameters)
		check(e)
		if !bytes.Equal(keypair.SerializePrivateKey(actual), keypair.SerializePrivateKey(private)) {
			panic("Go protection round trip failed")
		}
		raw, e := json.Marshal(protected)
		check(e)
		f.Records = append(f.Records, record{id, native, source, hex.EncodeToString(keypair.SerializePrivateKey(private)), hex.EncodeToString(password), parameters, string(raw)})
	}
	for _, v := range input.Keys {
		if v.ID == "Ethereum" {
			continue
		} // Go encrypt.go does not support this wrapper.
		private, e := keypair.DeserializePrivateKey(decode(v.SerializedPrivateHex))
		check(e)
		params := keypair.ScryptParam{N: 16, R: 8, P: 1, DKLen: 64}
		password := []byte{0, 255, 128, 42}
		// Address derivation is already verified by the shared address fixture; load it here.
		var addresses struct {
			Keys []struct {
				ID     string `json:"id"`
				Base58 string `json:"base58"`
			} `json:"keys"`
		}
		raw, e := os.ReadFile("../../Tests/OntMigrationTests/Fixtures/addresses.json")
		check(e)
		check(json.Unmarshal(raw, &addresses))
		address := ""
		for _, a := range addresses.Keys {
			if a.ID == v.ID {
				address = a.Base58
			}
		}
		if address == "" {
			panic("missing public test address")
		}
		originalReader := rand.Reader
		rand.Reader = bytes.NewReader(fixedSalt)
		protected, e := keypair.EncryptWithCustomScrypt(private, address, password, &params)
		rand.Reader = originalReader
		check(e)
		if !bytes.Equal(protected.Salt, fixedSalt) {
			panic("fixed salt exporter was not honored")
		}
		add(v.ID+"-GCM", v.Native, "derived fixed scalar/seed and salt; Go EncryptWithCustomScrypt", private, password, params, protected)
		derivedSalt := sha256.Sum256([]byte(address))
		derivedSalt = sha256.Sum256(derivedSalt[:])
		derived, e := scrypt.Key(password, derivedSalt[:4], params.N, params.R, params.P, params.DKLen)
		check(e)
		var plaintext []byte
		switch key := private.(type) {
		case *ec.PrivateKey:
			plaintext = key.D.Bytes()
		case ed25519.PrivateKey:
			plaintext = []byte(key)
		default:
			panic("unsupported fixture key")
		}
		block, e := aes.NewCipher(derived[len(derived)-32:])
		check(e)
		encrypted := make([]byte, len(plaintext))
		cipher.NewCTR(block, derived[:16]).XORKeyStream(encrypted, plaintext)
		legacy := *protected
		legacy.EncAlg = "aes-256-ctr"
		legacy.Key = encrypted
		legacy.Salt = nil
		add(v.ID+"-CTR", v.Native, "derived legacy CTR bytes using pinned Go scrypt/AES and address salt", private, password, params, &legacy)
		if v.ID == "P256" {
			// One-byte plaintext cannot authenticate a password. Freeze this
			// independently verified collision so Swift cannot promise otherwise.
			collision, e := keypair.DecryptWithCustomScrypt(&legacy, []byte{1}, &params)
			check(e)
			if !bytes.Equal(keypair.SerializePrivateKey(collision), keypair.SerializePrivateKey(private)) {
				panic("legacy scalar-1 collision fixture changed")
			}
			params.DKLen = 32
			rand.Reader = bytes.NewReader(fixedSalt)
			protected, e = keypair.EncryptWithCustomScrypt(private, address, password, &params)
			rand.Reader = originalReader
			check(e)
			add("P256-GCM-DK32", true, "derived minimum Go DKLen", private, password, params, protected)
		}
	}
	originalJSON := `{"address":"test address","enc-alg":"aes-256-gcm","key":"7qt5d2sdRb40QfH55KaRkNBbcAN9bKhurGwUVQ/7d68bsbGJSgldC/SoKNaqEp6t","algorithm":"ECDSA","salt":"f9IdwXxGK77/4x1whpBl1g==","parameters":{"curve":"P-256"}}`
	var original keypair.ProtectedKey
	check(json.Unmarshal([]byte(originalJSON), &original))
	parameters := keypair.GetScryptParameters()
	private, e := keypair.DecryptWithCustomScrypt(&original, []byte("test password"), parameters)
	check(e)
	if hex.EncodeToString(private.(*ec.PrivateKey).D.Bytes()) != "3e47428fd73f915a7937bf1f8d3bffc27a45dbb6ef4e57bd9513c1a8bfbcbfd4" {
		panic("original Go TestDecrypt failed")
	}
	add("original-default", true, "ontology-crypto v1.2.2/keypair/encrypt_test.go TestDecrypt; original JSON/password/scalar", private, []byte("test password"), *parameters, &original)
	return f
}
func main() {
	output := flag.String("output", "", "export deterministic fixture")
	verify := flag.String("verify", "", "verify full fixture or Swift output")
	flag.Parse()
	expected := export()
	if *verify != "" {
		raw, e := os.ReadFile(*verify)
		check(e)
		var actual fixture
		check(json.Unmarshal(raw, &actual))
		if len(actual.Records) != len(expected.Records) {
			panic("incomplete protection coverage")
		}
		for i, a := range actual.Records {
			var original, produced keypair.ProtectedKey
			check(json.Unmarshal([]byte(expected.Records[i].ProtectedJSON), &original))
			check(json.Unmarshal([]byte(a.ProtectedJSON), &produced))
			if !reflect.DeepEqual(original, produced) {
				panic("encrypted bytes/metadata differ from Go")
			}
			private, e := keypair.DecryptWithCustomScrypt(&produced, decode(a.PasswordHex), &a.Parameters)
			check(e)
			if hex.EncodeToString(keypair.SerializePrivateKey(private)) != a.PrivateHex {
				panic("Swift protected key rejected by Go")
			}
			expected.Records[i].ProtectedJSON = a.ProtectedJSON
		}
		if !reflect.DeepEqual(actual, expected) {
			panic("protection fixture metadata differs")
		}
		fmt.Printf("Go accepted %d protected-key records\n", len(actual.Records))
		return
	}
	if *output == "" {
		panic("specify -output or -verify")
	}
	raw, e := json.MarshalIndent(expected, "", "  ")
	check(e)
	check(os.WriteFile(*output, append(raw, '\n'), 0644))
}
