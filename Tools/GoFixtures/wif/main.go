// Deterministic WIF vectors. Never use these public scalars for assets.
package main

import (
	"crypto/elliptic"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"math/big"
	"os"
	"reflect"

	"github.com/ontio/ontology-crypto/ec"
	"github.com/ontio/ontology-crypto/keypair"
)

type vector struct {
	ID         string `json:"id"`
	Source     string `json:"source"`
	PrivateHex string `json:"privateHex"`
	PublicHex  string `json:"publicHex"`
	WIF        string `json:"wif"`
}
type fixture struct {
	Revision string   `json:"goSDKRevision"`
	Vectors  []vector `json:"vectors"`
}

func check(err error) {
	if err != nil {
		panic(err)
	}
}
func export() fixture {
	curve := elliptic.P256()
	last := new(big.Int).Sub(curve.Params().N, big.NewInt(1))
	result := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a"}
	for _, item := range []struct{ id, source, scalar string }{
		{"original", "ontology-crypto v1.2.2/keypair/wif_test.go TestKey2WIF and TestWIF2Key; original fixed data", "46358132e7d8dd2bfc65748e95dc3a36384f6c3d592c1dd578708e8da219d7d4"},
		{"one", "derived boundary: fixed scalar 1 exported by pinned Go", fmt.Sprintf("%064x", 1)},
		{"last", "derived boundary: P256 order minus 1 exported by pinned Go", fmt.Sprintf("%064x", last)},
	} {
		raw, err := hex.DecodeString(item.scalar)
		check(err)
		key := &ec.PrivateKey{Algorithm: ec.ECDSA, PrivateKey: ec.ConstructPrivateKey(raw, curve)}
		encoded, err := keypair.Key2WIF(key)
		check(err)
		// Validate both Go entry points, including the one called by SDK Wallet.
		for _, parse := range []func([]byte) (keypair.PrivateKey, error){keypair.WIF2Key, keypair.GetP256KeyPairFromWIF} {
			decoded, err := parse(encoded)
			check(err)
			if !reflect.DeepEqual(keypair.SerializePrivateKey(decoded), keypair.SerializePrivateKey(key)) {
				panic("Go WIF round trip failed")
			}
		}
		if item.id == "original" && string(encoded) != "KyaBriGFNXzaWf8Y7S1HxaCr1EhhFypdZYPdLJuFPqqW2d9cEtHw" {
			panic("upstream WIF test changed")
		}
		result.Vectors = append(result.Vectors, vector{item.id, item.source, item.scalar, hex.EncodeToString(keypair.SerializePublicKey(key.Public())), string(encoded)})
	}
	return result
}
func main() {
	output := flag.String("output", "", "export canonical deterministic fixture")
	verify := flag.String("verify", "", "verify fixture or Swift output using both Go WIF entry points")
	flag.Parse()
	canonical := export()
	if *verify != "" {
		raw, err := os.ReadFile(*verify)
		check(err)
		var actual fixture
		check(json.Unmarshal(raw, &actual))
		if !reflect.DeepEqual(actual, canonical) {
			panic("WIF data or complete coverage differs from pinned Go")
		}
		fmt.Println("Go accepted 3 complete WIF records and key encodings")
		return
	}
	if *output == "" {
		panic("specify -output or -verify")
	}
	raw, err := json.MarshalIndent(canonical, "", "  ")
	check(err)
	check(os.WriteFile(*output, append(raw, '\n'), 0644))
}
