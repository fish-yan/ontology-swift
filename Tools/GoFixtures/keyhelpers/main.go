// Fixed SDK coin catalog and key/signature helper vectors.
package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"github.com/ontio/ontology-crypto/keypair"
	"github.com/ontio/ontology-go-sdk/bip44"
	sdkutils "github.com/ontio/ontology-go-sdk/utils"
	"os"
	"reflect"
)

type coin struct {
	GoName    string `json:"goName"`
	SwiftName string `json:"swiftName"`
	Value     uint32 `json:"value"`
}

var catalog = []coin{
	{"TypeBitcoin", "bitcoin", bip44.TypeBitcoin},
	{"TypeTestnet", "testnet", bip44.TypeTestnet},
	{"TypeLitecoin", "litecoin", bip44.TypeLitecoin},
	{"TypeDogecoin", "dogecoin", bip44.TypeDogecoin},
	{"TypeReddcoin", "reddcoin", bip44.TypeReddcoin},
	{"TypeDash", "dash", bip44.TypeDash},
	{"TypePeercoin", "peercoin", bip44.TypePeercoin},
	{"TypeNamecoin", "namecoin", bip44.TypeNamecoin},
	{"TypeFeathercoin", "feathercoin", bip44.TypeFeathercoin},
	{"TypeCounterparty", "counterparty", bip44.TypeCounterparty},
	{"TypeBlackcoin", "blackcoin", bip44.TypeBlackcoin},
	{"TypeNuShares", "nuShares", bip44.TypeNuShares},
	{"TypeNuBits", "nuBits", bip44.TypeNuBits},
	{"TypeMazacoin", "mazacoin", bip44.TypeMazacoin},
	{"TypeViacoin", "viacoin", bip44.TypeViacoin},
	{"TypeClearingHouse", "clearingHouse", bip44.TypeClearingHouse},
	{"TypeRubycoin", "rubycoin", bip44.TypeRubycoin},
	{"TypeGroestlcoin", "groestlcoin", bip44.TypeGroestlcoin},
	{"TypeDigitalcoin", "digitalcoin", bip44.TypeDigitalcoin},
	{"TypeCannacoin", "cannacoin", bip44.TypeCannacoin},
	{"TypeDigiByte", "digiByte", bip44.TypeDigiByte},
	{"TypeOpenAssets", "openAssets", bip44.TypeOpenAssets},
	{"TypeMonacoin", "monacoin", bip44.TypeMonacoin},
	{"TypeClams", "clams", bip44.TypeClams},
	{"TypePrimecoin", "primecoin", bip44.TypePrimecoin},
	{"TypeNeoscoin", "neoscoin", bip44.TypeNeoscoin},
	{"TypeJumbucks", "jumbucks", bip44.TypeJumbucks},
	{"TypeziftrCOIN", "ziftrCoin", bip44.TypeziftrCOIN},
	{"TypeVertcoin", "vertcoin", bip44.TypeVertcoin},
	{"TypeNXT", "nxt", bip44.TypeNXT},
	{"TypeBurst", "burst", bip44.TypeBurst},
	{"TypeMonetaryUnit", "monetaryUnit", bip44.TypeMonetaryUnit},
	{"TypeZoom", "zoom", bip44.TypeZoom},
	{"TypeVpncoin", "vpnCoin", bip44.TypeVpncoin},
	{"TypeCanadaeCoin", "canadaeCoin", bip44.TypeCanadaeCoin},
	{"TypeShadowCash", "shadowCash", bip44.TypeShadowCash},
	{"TypeParkByte", "parkByte", bip44.TypeParkByte},
	{"TypePandacoin", "pandacoin", bip44.TypePandacoin},
	{"TypeStartCOIN", "startCoin", bip44.TypeStartCOIN},
	{"TypeMOIN", "moin", bip44.TypeMOIN},
	{"TypeArgentum", "argentum", bip44.TypeArgentum},
	{"TypeGlobalCurrencyReserve", "globalCurrencyReserve", bip44.TypeGlobalCurrencyReserve},
	{"TypeNovacoin", "novacoin", bip44.TypeNovacoin},
	{"TypeAsiacoin", "asiacoin", bip44.TypeAsiacoin},
	{"TypeBitcoindark", "bitcoinDark", bip44.TypeBitcoindark},
	{"TypeDopecoin", "dopecoin", bip44.TypeDopecoin},
	{"TypeTemplecoin", "templecoin", bip44.TypeTemplecoin},
	{"TypeAIB", "aib", bip44.TypeAIB},
	{"TypeEDRCoin", "edrCoin", bip44.TypeEDRCoin},
	{"TypeSyscoin", "syscoin", bip44.TypeSyscoin},
	{"TypeSolarcoin", "solarcoin", bip44.TypeSolarcoin},
	{"TypeSmileycoin", "smileycoin", bip44.TypeSmileycoin},
	{"TypeEther", "ether", bip44.TypeEther},
	{"TypeEtherClassic", "etherClassic", bip44.TypeEtherClassic},
	{"TypeOpenChain", "openChain", bip44.TypeOpenChain},
	{"TypeOKCash", "okCash", bip44.TypeOKCash},
	{"TypeDogecoinDark", "dogecoinDark", bip44.TypeDogecoinDark},
	{"TypeElectronicGulden", "electronicGulden", bip44.TypeElectronicGulden},
	{"TypeClubCoin", "clubCoin", bip44.TypeClubCoin},
	{"TypeRichCoin", "richCoin", bip44.TypeRichCoin},
	{"TypePotcoin", "potcoin", bip44.TypePotcoin},
	{"TypeQuarkcoin", "quarkcoin", bip44.TypeQuarkcoin},
	{"TypeTerracoin", "terracoin", bip44.TypeTerracoin},
	{"TypeGridcoin", "gridcoin", bip44.TypeGridcoin},
	{"TypeAuroracoin", "auroracoin", bip44.TypeAuroracoin},
	{"TypeIXCoin", "ixCoin", bip44.TypeIXCoin},
	{"TypeGulden", "gulden", bip44.TypeGulden},
	{"TypeBitBean", "bitBean", bip44.TypeBitBean},
	{"TypeBata", "bata", bip44.TypeBata},
	{"TypeMyriadcoin", "myriadcoin", bip44.TypeMyriadcoin},
	{"TypeBitSend", "bitSend", bip44.TypeBitSend},
	{"TypeUnobtanium", "unobtanium", bip44.TypeUnobtanium},
	{"TypeMasterTrader", "masterTrader", bip44.TypeMasterTrader},
	{"TypeGoldBlocks", "goldBlocks", bip44.TypeGoldBlocks},
	{"TypeSaham", "saham", bip44.TypeSaham},
	{"TypeChronos", "chronos", bip44.TypeChronos},
	{"TypeUbiquoin", "ubiquoin", bip44.TypeUbiquoin},
	{"TypeEvotion", "evotion", bip44.TypeEvotion},
	{"TypeSaveTheOcean", "saveTheOcean", bip44.TypeSaveTheOcean},
	{"TypeBigUp", "bigUp", bip44.TypeBigUp},
	{"TypeGameCredits", "gameCredits", bip44.TypeGameCredits},
	{"TypeDollarcoins", "dollarcoins", bip44.TypeDollarcoins},
	{"TypeZayedcoin", "zayedcoin", bip44.TypeZayedcoin},
	{"TypeDubaicoin", "dubaicoin", bip44.TypeDubaicoin},
	{"TypeStratis", "stratis", bip44.TypeStratis},
	{"TypeShilling", "shilling", bip44.TypeShilling},
	{"TypePiggyCoin", "piggyCoin", bip44.TypePiggyCoin},
	{"TypeMonero", "monero", bip44.TypeMonero},
	{"TypeNavCoin", "navCoin", bip44.TypeNavCoin},
	{"TypeFactomFactoids", "factomFactoids", bip44.TypeFactomFactoids},
	{"TypeFactomEntryCredits", "factomEntryCredits", bip44.TypeFactomEntryCredits},
	{"TypeZcash", "zcash", bip44.TypeZcash},
	{"TypeLisk", "lisk", bip44.TypeLisk},
	{"TypeFactomIdentity", "factomIdentity", bip44.TypeFactomIdentity},
}

type key struct {
	ID                  string `json:"id"`
	Native              bool   `json:"native"`
	SerializedPublicHex string `json:"serializedPublicHex"`
}
type equality struct {
	Left     []string `json:"left"`
	Right    []string `json:"right"`
	Native   bool     `json:"native"`
	Expected bool     `json:"expected"`
}
type signatureCase struct {
	ID         string   `json:"id"`
	KeyID      string   `json:"keyID"`
	Native     bool     `json:"native"`
	InputHex   string   `json:"inputHex"`
	Signatures []string `json:"signatures"`
	Expected   bool     `json:"expected"`
}
type fixture struct {
	Revision   string          `json:"goSDKRevision"`
	Coins      []coin          `json:"coins"`
	Keys       []key           `json:"keys"`
	Equalities []equality      `json:"equalities"`
	Signatures []signatureCase `json:"signatures"`
}

func check(e error) {
	if e != nil {
		panic(e)
	}
}
func decode(s string) []byte { d, e := hex.DecodeString(s); check(e); return d }
func has(data []byte, pk keypair.PublicKey, sigs [][]byte) (result bool) {
	defer func() {
		if recover() != nil {
			result = false
		}
	}()
	return sdkutils.HasAlreadySig(data, pk, sigs)
}
func export() fixture {
	raw, e := os.ReadFile("../../Tests/OntMigrationTests/Fixtures/addresses.json")
	check(e)
	var addresses struct {
		Keys []key `json:"keys"`
	}
	check(json.Unmarshal(raw, &addresses))
	f := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Coins: catalog, Keys: addresses.Keys}
	keys := map[string]keypair.PublicKey{}
	native := map[string]bool{}
	all := []string{}
	for _, k := range f.Keys {
		pk, e := keypair.DeserializePublicKey(decode(k.SerializedPublicHex))
		check(e)
		keys[k.ID] = pk
		native[k.ID] = k.Native
		all = append(all, k.ID)
	}
	add := func(a, b []string) {
		left := []keypair.PublicKey{}
		right := []keypair.PublicKey{}
		n := true
		for _, id := range a {
			left = append(left, keys[id])
			n = n && native[id]
		}
		for _, id := range b {
			right = append(right, keys[id])
			n = n && native[id]
		}
		f.Equalities = append(f.Equalities, equality{a, b, n, sdkutils.PubKeysEqual(left, right)})
	}
	add([]string{}, []string{})
	add([]string{"P256"}, []string{"P256"})
	add([]string{"P256"}, []string{})
	add([]string{"P256", "P384"}, []string{"P384", "P256"})
	add([]string{"P256", "P256", "P384"}, []string{"P384", "P256", "P256"})
	add([]string{"P256", "P256", "P384"}, []string{"P384", "P384", "P256"})
	add([]string{"P256"}, []string{"negative-P256"})
	add([]string{"P256"}, []string{"SM2-P256"})
	reverse := append([]string{}, all...)
	for i, j := 0, len(reverse)-1; i < j; i, j = i+1, j-1 {
		reverse[i], reverse[j] = reverse[j], reverse[i]
	}
	add(all, reverse)
	raw, e = os.ReadFile("../../Tests/OntMigrationTests/Fixtures/cryptography.json")
	check(e)
	var signatures struct {
		Signatures []struct {
			Name         string
			KeyID        string
			GoVerifyHex  string
			SignatureHex string
			Group        string
		} `json:"signatures"`
	}
	check(json.Unmarshal(raw, &signatures))
	for _, s := range signatures.Signatures {
		good := decode(s.SignatureHex)
		input := decode(s.GoVerifyHex)
		for index, list := range [][][]byte{{good}, {{}, {255}}, {{}, {255}, good}} {
			encoded := []string{}
			for _, sig := range list {
				encoded = append(encoded, hex.EncodeToString(sig))
			}
			f.Signatures = append(f.Signatures, signatureCase{fmt.Sprintf("%s/%d", s.Name, index), s.KeyID, s.Group == "native", s.GoVerifyHex, encoded, has(input, keys[s.KeyID], list)})
		}
		changed := append(append([]byte{}, input...), 1)
		f.Signatures = append(f.Signatures, signatureCase{s.Name + "/tampered", s.KeyID, s.Group == "native", hex.EncodeToString(changed), []string{s.SignatureHex}, has(changed, keys[s.KeyID], [][]byte{good})})
	}
	return f
}
func main() {
	output := flag.String("output", "", "export deterministic fixture")
	verify := flag.String("verify", "", "verify complete fixture or Swift output")
	flag.Parse()
	expected := export()
	if *verify != "" {
		raw, e := os.ReadFile(*verify)
		check(e)
		var actual fixture
		check(json.Unmarshal(raw, &actual))
		if !reflect.DeepEqual(actual, expected) {
			panic("coin/helper complete coverage differs from pinned Go")
		}
		data, e := json.Marshal(actual)
		check(e)
		if !bytes.Contains(data, []byte("TypeBitcoin")) {
			panic("missing coin catalog")
		}
		fmt.Printf("Go accepted %d coins, %d multiset and %d signature helper cases\n", len(actual.Coins), len(actual.Equalities), len(actual.Signatures))
		return
	}
	if *output == "" {
		panic("specify -output or -verify")
	}
	data, e := json.MarshalIndent(expected, "", "  ")
	check(e)
	check(os.WriteFile(*output, append(data, '\n'), 0644))
}
