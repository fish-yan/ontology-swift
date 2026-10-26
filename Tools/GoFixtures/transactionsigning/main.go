// Frozen Go SDK transaction signatures. Only -output samples new signatures;
// verification modes never regenerate frozen EC/SM2 signature bytes.
package main

import (
	"bytes"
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
	cryptoSig "github.com/ontio/ontology-crypto/signature"
	sdk "github.com/ontio/ontology-go-sdk"
	"github.com/ontio/ontology/common"
	coreSig "github.com/ontio/ontology/core/signature"
	"github.com/ontio/ontology/core/types"
	"github.com/ontio/ontology/core/validation"
)

type keyRecord struct {
	ID         string `json:"id"`
	Native     bool   `json:"native"`
	PrivateHex string `json:"serializedPrivateHex"`
	PublicHex  string `json:"serializedPublicHex"`
}
type signerRecord struct {
	KeyID  string `json:"keyID"`
	Scheme byte   `json:"scheme"`
}
type groupRecord struct {
	Keys      []string       `json:"keys"`
	Threshold int            `json:"threshold"`
	Signers   []signerRecord `json:"signers"`
}
type record struct {
	ID             string        `json:"id"`
	Native         bool          `json:"native"`
	ChainID        uint32        `json:"chainID"`
	Policy         string        `json:"policy"`
	Groups         []groupRecord `json:"groups"`
	UnsignedHex    string        `json:"unsignedHex"`
	TransactionHex string        `json:"transactionHex"`
	HashHex        string        `json:"hashHex"`
	SigningHashHex string        `json:"signingHashHex"`
	GoValid        bool          `json:"goValid"`
	SwiftValid     bool          `json:"swiftValid"`
	Partial        bool          `json:"partial"`
	Mutation       string        `json:"mutation"`
}
type fixture struct {
	Revision string      `json:"goSDKRevision"`
	Source   string      `json:"source"`
	Keys     []keyRecord `json:"keys"`
	Records  []record    `json:"records"`
}
type output struct {
	Group   string `json:"group"`
	Records []struct {
		ID         string `json:"id"`
		DecodedHex string `json:"decodedHex"`
		SignedHex  string `json:"signedHex"`
	} `json:"records"`
}

func check(err error) {
	if err != nil {
		panic(err)
	}
}
func decode(text string) []byte             { raw, err := hex.DecodeString(text); check(err); return raw }
func hashBytes(value common.Uint256) []byte { return value.ToArray() }
func public(key keypair.PrivateKey) keypair.PublicKey {
	if eth, ok := key.(*ec.EthereumPrivateKey); ok {
		return &ec.EthereumPublicKey{&eth.PrivateKey.PublicKey}
	}
	return key.Public()
}
func keysAndPairs() ([]keyRecord, []signerRecord, map[string]keypair.PrivateKey) {
	raw, err := os.ReadFile("../../Tests/OntMigrationTests/Fixtures/cryptography.json")
	check(err)
	var original struct {
		Keys       []keyRecord    `json:"keys"`
		Signatures []signerRecord `json:"signatures"`
	}
	check(json.Unmarshal(raw, &original))
	keys := original.Keys
	private := map[string]keypair.PrivateKey{}
	for _, item := range keys {
		key, err := keypair.DeserializePrivateKey(decode(item.PrivateHex))
		check(err)
		private[item.ID] = key
	}
	for number := int64(2); number <= 16; number++ {
		key := &ec.PrivateKey{Algorithm: ec.ECDSA, PrivateKey: ec.ConstructPrivateKey(big.NewInt(number).Bytes(), elliptic.P256())}
		id := fmt.Sprintf("P256-%d", number)
		private[id] = key
		keys = append(keys, keyRecord{id, true, hex.EncodeToString(keypair.SerializePrivateKey(key)), hex.EncodeToString(keypair.SerializePublicKey(public(key)))})
	}
	seen := map[signerRecord]bool{}
	pairs := []signerRecord{}
	for _, item := range original.Signatures {
		if !seen[item] {
			seen[item] = true
			pairs = append(pairs, item)
		}
	}
	if len(pairs) != 76 || len(keys) != 25 {
		panic("source crypto coverage changed")
	}
	return keys, pairs, private
}
func account(item signerRecord, private map[string]keypair.PrivateKey) *sdk.Account {
	key := private[item.KeyID]
	if key == nil {
		panic("unknown key")
	}
	pub := public(key)
	return &sdk.Account{PrivateKey: key, PublicKey: pub, SigScheme: cryptoSig.SignatureScheme(item.Scheme), Address: types.AddressFromPubKey(pub)}
}
func unsigned(tx *types.MutableTransaction) []byte {
	copy := *tx
	copy.Sigs = nil
	immutable, err := copy.IntoImmutable()
	check(err)
	return immutable.Raw[:len(immutable.Raw)-1]
}
func frame(unsigned []byte, invoke, verify []byte) []byte {
	sink := common.NewZeroCopySink(nil)
	sink.WriteBytes(unsigned)
	sink.WriteVarUint(1)
	sink.WriteVarBytes(invoke)
	sink.WriteVarBytes(verify)
	return sink.Bytes()
}
func valid(tx *types.Transaction, chainID uint32, legacy bool) bool {
	if chainID == 0 {
		return validation.VerifyTransaction(tx, !legacy) == 0
	}
	hash := tx.SigHashForChain(chainID)
	addresses := map[common.Address]bool{}
	if legacy && len(tx.ExtraSigners) > 0 {
		return false
	}
	for _, sig := range tx.Sigs {
		if sig.M < 1 || int(sig.M) > len(sig.PubKeys) || len(sig.SigData) < int(sig.M) {
			return false
		}
		if len(sig.PubKeys) == 1 {
			if coreSig.Verify(sig.PubKeys[0], hash[:], sig.SigData[0]) != nil {
				return false
			}
		} else if coreSig.VerifyMultiSignature(hash[:], sig.PubKeys, int(sig.M), sig.SigData) != nil {
			return false
		}
		addresses[sig.SignerAddress()] = true
	}
	if !addresses[tx.Payer] {
		return false
	}
	if !legacy && len(addresses) != len(tx.ExtraSigners)+1 {
		return false
	}
	for _, extra := range tx.ExtraSigners {
		if !addresses[extra] {
			return false
		}
	}
	return true
}
func specifications(pairs []signerRecord) []record {
	result := []record{}
	add := func(id string, chain uint32, policy string, groups []groupRecord, swiftValid, partial bool, mutation string) {
		result = append(result, record{ID: id, ChainID: chain, Policy: policy, Groups: groups, SwiftValid: swiftValid, Partial: partial, Mutation: mutation})
	}
	for _, pair := range pairs {
		for _, chain := range []uint32{0, 1} {
			add(fmt.Sprintf("single-%s-%d-chain%d", pair.KeyID, pair.Scheme, chain), chain, "declared", []groupRecord{{[]string{pair.KeyID}, 1, []signerRecord{pair}}}, true, false, "")
		}
	}
	members := []string{"P256-3", "P256", "P256-2"}
	for _, chain := range []uint32{0, 1} {
		add(fmt.Sprintf("multi-2of3-chain%d", chain), chain, "declared", []groupRecord{{members, 2, []signerRecord{{"P256-2", 1}, {"P256", 1}}}}, true, false, "")
		add(fmt.Sprintf("multi-extra-valid-chain%d", chain), chain, "declared", []groupRecord{{members, 1, []signerRecord{{"P256-2", 1}, {"P256", 1}, {"P256-3", 1}}}}, true, false, "")
		add(fmt.Sprintf("two-accounts-chain%d", chain), chain, "declared", []groupRecord{{[]string{"P256"}, 1, []signerRecord{{"P256", 1}}}, {[]string{"Ed25519"}, 1, []signerRecord{{"Ed25519", 10}}}}, true, false, "")
		add(fmt.Sprintf("payer-and-multi-chain%d", chain), chain, "declared", []groupRecord{{[]string{"P256"}, 1, []signerRecord{{"P256", 1}}}, {members, 2, []signerRecord{{"P256-2", 1}, {"P256-3", 1}}}}, true, false, "")
		add(fmt.Sprintf("mixed-curves-chain%d", chain), chain, "declared", []groupRecord{{[]string{"P256", "SM2", "P224"}, 2, []signerRecord{{"P224", 0}, {"SM2", 9}}}}, true, false, "")
	}
	add("legacy-two-accounts", 0, "legacy", []groupRecord{{[]string{"P256"}, 1, []signerRecord{{"P256", 1}}}, {[]string{"P256-2"}, 1, []signerRecord{{"P256-2", 1}}}}, true, false, "")
	add("nonminimal-single", 0, "declared", []groupRecord{{[]string{"P256"}, 1, []signerRecord{{"P256", 1}}}}, true, false, "nonminimal")
	add("partial-2of3", 0, "declared", []groupRecord{{members, 2, []signerRecord{{"P256", 1}}}}, false, true, "")
	add("go-ignores-trailing-invalid", 0, "declared", []groupRecord{{members, 1, []signerRecord{{"P256", 1}}}}, false, false, "trailing-invalid")
	add("go-counts-duplicate-members", 0, "declared", []groupRecord{{[]string{"P256", "P256"}, 2, []signerRecord{{"P256", 1}}}}, false, false, "duplicate-signature")
	all := []string{"P256"}
	signers := []signerRecord{{"P256", 1}}
	for i := 2; i <= 16; i++ {
		id := fmt.Sprintf("P256-%d", i)
		all = append(all, id)
		signers = append(signers, signerRecord{id, 1})
	}
	add("same-members-two-thresholds", 0, "declared", []groupRecord{{[]string{"P256", "P256-2"}, 1, []signerRecord{{"P256", 1}}}, {[]string{"P256", "P256-2"}, 2, []signerRecord{{"P256", 1}, {"P256-2", 1}}}}, true, false, "protocol-multiple-thresholds")
	add("multi-16of16", 0, "declared", []groupRecord{{all, 16, signers}}, true, false, "")
	return result
}
func export() fixture {
	keys, pairs, private := keysAndPairs()
	native := map[string]bool{}
	for _, key := range keys {
		native[key.ID] = key.Native
	}
	result := fixture{Revision: "7be3a87f67896f1f18a0c404107896d244d00f4a", Source: "derived fixed transactions reusing all 76 key/scheme pairs from cryptography.json; Go SDK SignToTransaction / MultiSignToTransaction / SignAllToTransaction; EC/SM2 signatures sampled only by explicit -output; added policy/partial/duplicate/trailing-signature boundaries", Keys: keys}
	add := func(id string, chain uint32, policy string, groups []groupRecord, swiftValid, partial bool, mutation string) {
		client := sdk.NewOntologySdk()
		client.ChainId = chain
		tx := client.NewInvokeTransaction(500, 20000, []byte{0x51})
		tx.Nonce = uint32(len(result.Records) + 1)
		addresses := []common.Address{}
		for _, group := range groups {
			pubs := []keypair.PublicKey{}
			for _, id := range group.Keys {
				pubs = append(pubs, public(private[id]))
			}
			if len(pubs) == 1 {
				addresses = append(addresses, types.AddressFromPubKey(pubs[0]))
			} else {
				addr, err := types.AddressFromMultiPubKeys(pubs, group.Threshold)
				check(err)
				addresses = append(addresses, addr)
			}
		}
		check(client.SetSignerAddresses(tx, addresses...))
		if id == "two-accounts-chain0" || id == "two-accounts-chain1" {
			check(client.SignAllToTransaction(tx, account(groups[0].Signers[0], private), account(groups[1].Signers[0], private), account(groups[0].Signers[0], private)))
		} else {
			for _, group := range groups {
				pubs := []keypair.PublicKey{}
				for _, id := range group.Keys {
					pubs = append(pubs, public(private[id]))
				}
				for _, signer := range group.Signers {
					if len(pubs) == 1 {
						check(client.SignToTransaction(tx, account(signer, private)))
					} else {
						check(client.MultiSignToTransaction(tx, uint16(group.Threshold), pubs, account(signer, private)))
					}
				}
			}
		}

		if policy == "legacy" || mutation == "protocol-multiple-thresholds" {
			// Re-sign after removing the declaration list, preserving the legacy
			// wire rule rather than signing stale bytes from the enabled mode.
			if policy == "legacy" {
				tx.ExtraSigners = nil
			} else {
				broken, err := tx.IntoImmutable()
				check(err)
				if len(tx.Sigs) != 1 || valid(broken, chain, false) {
					panic("Go same-member threshold omission changed")
				}
			}
			tx.Sigs = nil
			hash := tx.Hash()
			if chain != 0 {
				immutable, err := tx.IntoImmutable()
				check(err)
				hash = immutable.SigHashForChain(chain)
			}
			for _, group := range groups {
				sig := types.Sig{M: uint16(group.Threshold)}
				for _, id := range group.Keys {
					sig.PubKeys = append(sig.PubKeys, public(private[id]))
				}
				for _, item := range group.Signers {
					signed, err := account(item, private).Sign(hash[:])
					check(err)
					sig.SigData = append(sig.SigData, signed)
				}
				tx.Sigs = append(tx.Sigs, sig)
			}
		}
		if mutation == "trailing-invalid" {
			tx.Sigs[0].SigData = append(tx.Sigs[0].SigData, make([]byte, 64))
		}
		if mutation == "duplicate-signature" {
			tx.Sigs[0].SigData = append(tx.Sigs[0].SigData, append([]byte{}, tx.Sigs[0].SigData[0]...))
		}
		rawText, err := client.GetTxData(tx)
		check(err)
		raw := decode(rawText)
		if mutation == "nonminimal" {
			invoke := common.NewZeroCopySink(nil)
			invoke.WriteByte(0x4d)
			invoke.WriteUint16(uint16(len(tx.Sigs[0].SigData[0])))
			invoke.WriteBytes(tx.Sigs[0].SigData[0])
			pub := keypair.SerializePublicKey(tx.Sigs[0].PubKeys[0])
			verify := append([]byte{0x4c, byte(len(pub))}, pub...)
			verify = append(verify, 0xac)
			raw = frame(unsigned(tx), invoke.Bytes(), verify)
		}
		parsed, err := types.TransactionFromRawBytes(raw)
		check(err)
		item := record{ID: id, Native: true, ChainID: chain, Policy: policy, Groups: groups, UnsignedHex: hex.EncodeToString(unsigned(tx)), TransactionHex: hex.EncodeToString(raw), HashHex: parsed.Hash().ToHexString(), SigningHashHex: hex.EncodeToString(hashBytes(parsed.SigHashForChain(chain))), SwiftValid: swiftValid, Partial: partial, Mutation: mutation}
		for _, group := range groups {
			for _, key := range group.Keys {
				item.Native = item.Native && native[key]
			}
		}
		item.GoValid = valid(parsed, chain, policy == "legacy")
		result.Records = append(result.Records, item)
	}
	for _, spec := range specifications(pairs) {
		add(spec.ID, spec.ChainID, spec.Policy, spec.Groups, spec.SwiftValid, spec.Partial, spec.Mutation)
	}

	return result
}
func verifyRecord(item record) *types.Transaction {
	parsed, err := types.TransactionFromRawBytes(decode(item.TransactionHex))
	check(err)
	if parsed.Hash().ToHexString() != item.HashHex || hex.EncodeToString(hashBytes(parsed.SigHashForChain(item.ChainID))) != item.SigningHashHex {
		panic("frozen hash mismatch")
	}
	if valid(parsed, item.ChainID, item.Policy == "legacy") != item.GoValid {
		panic("frozen Go verification outcome changed")
	}
	return parsed
}
func verifySpecifications(frozen fixture, pairs []signerRecord, private map[string]keypair.PrivateKey) {
	expected := specifications(pairs)
	if len(expected) != len(frozen.Records) {
		panic("incomplete signing specification")
	}
	native := map[string]bool{}
	for _, key := range frozen.Keys {
		native[key.ID] = key.Native
	}
	for index, item := range frozen.Records {
		spec := expected[index]
		if item.ID != spec.ID || item.ChainID != spec.ChainID || item.Policy != spec.Policy || !reflect.DeepEqual(item.Groups, spec.Groups) || item.SwiftValid != spec.SwiftValid || item.Partial != spec.Partial || item.Mutation != spec.Mutation || item.GoValid == spec.Partial {
			panic("frozen case specification changed")
		}
		client := sdk.NewOntologySdk()
		tx := client.NewInvokeTransaction(500, 20000, []byte{0x51})
		tx.Nonce = uint32(index + 1)
		addresses := []common.Address{}
		isNative := true
		for _, group := range spec.Groups {
			pubs := []keypair.PublicKey{}
			for _, id := range group.Keys {
				pubs = append(pubs, public(private[id]))
				isNative = isNative && native[id]
			}
			if len(pubs) == 1 {
				addresses = append(addresses, types.AddressFromPubKey(pubs[0]))
			} else {
				address, err := types.AddressFromMultiPubKeys(pubs, group.Threshold)
				check(err)
				addresses = append(addresses, address)
			}
		}
		check(client.SetSignerAddresses(tx, addresses...))
		if spec.Policy == "legacy" {
			tx.ExtraSigners = nil
		}
		if item.Native != isNative || item.UnsignedHex != hex.EncodeToString(unsigned(tx)) {
			panic("frozen unsigned preimage changed")
		}
		parsed := verifyRecord(item)
		if len(parsed.Sigs) != len(spec.Groups) {
			panic("frozen witness count changed")
		}
		hash := parsed.SigHashForChain(spec.ChainID)
		for groupIndex, group := range spec.Groups {
			sig := parsed.Sigs[groupIndex]
			expectedKeys := []keypair.PublicKey{}
			for _, id := range group.Keys {
				expectedKeys = append(expectedKeys, public(private[id]))
			}
			count := len(group.Signers)
			if groupIndex == 0 && (spec.Mutation == "trailing-invalid" || spec.Mutation == "duplicate-signature") {
				count++
			}
			if int(sig.M) != group.Threshold || !sdkutilsEqual(sig.PubKeys, expectedKeys) || len(sig.SigData) != count {
				panic("frozen witness metadata changed")
			}
			for signatureIndex, signer := range group.Signers {
				signature, err := cryptoSig.Deserialize(sig.SigData[signatureIndex])
				check(err)
				if byte(signature.Scheme) != signer.Scheme || !cryptoSig.Verify(public(private[signer.KeyID]), hash[:], signature) {
					panic("frozen signer key/scheme/order changed")
				}
			}
			if groupIndex == 0 && spec.Mutation == "trailing-invalid" && !bytes.Equal(sig.SigData[count-1], make([]byte, 64)) {
				panic("trailing invalid boundary changed")
			}
			if groupIndex == 0 && spec.Mutation == "duplicate-signature" && !bytes.Equal(sig.SigData[0], sig.SigData[count-1]) {
				panic("duplicate signature boundary changed")
			}
		}
	}
}
func main() {
	destination := flag.String("output", "", "explicitly sample new Go signatures")
	verify := flag.String("verify", "", "verify frozen fixture without signing")
	swift := flag.String("verify-swift", "", "verify actual Swift output")
	flag.Parse()
	if *destination != "" {
		data := export()
		raw, err := json.MarshalIndent(data, "", "  ")
		check(err)
		check(os.WriteFile(*destination, append(raw, '\n'), 0644))
		return
	}
	raw, err := os.ReadFile("../../Tests/OntMigrationTests/Fixtures/transaction-signing.json")
	check(err)
	var frozen fixture
	check(json.Unmarshal(raw, &frozen))
	keys, pairs, private := keysAndPairs()
	if frozen.Revision != "7be3a87f67896f1f18a0c404107896d244d00f4a" || !reflect.DeepEqual(frozen.Keys, keys) || len(pairs) != 76 || len(frozen.Records) != 169 {
		panic("incomplete frozen coverage")
	}
	verifySpecifications(frozen, pairs, private)
	if *verify != "" {
		data, err := os.ReadFile(*verify)
		check(err)
		var actual fixture
		check(json.Unmarshal(data, &actual))
		if !reflect.DeepEqual(actual, frozen) {
			panic("frozen fixture changed")
		}
		fmt.Println("Go verified 169 frozen transaction signature cases without resampling")
		return
	}
	if *swift == "" {
		panic("specify -output, -verify or -verify-swift")
	}
	raw, err = os.ReadFile(*swift)
	check(err)
	var actual output
	check(json.Unmarshal(raw, &actual))
	if actual.Group != "native" && actual.Group != "extra" {
		panic("invalid Swift output group")
	}
	expected := map[string]record{}
	for _, item := range frozen.Records {
		if item.SwiftValid && item.Native == (actual.Group == "native") {
			expected[item.ID] = item
		}
	}
	if len(actual.Records) != len(expected) {
		panic("incomplete Swift output")
	}
	for _, item := range actual.Records {
		original, ok := expected[item.ID]
		if !ok {
			panic("unknown/duplicate Swift record")
		}
		delete(expected, item.ID)
		if item.DecodedHex != original.TransactionHex {
			panic("Swift lost imported witness bytes")
		}
		parsed, err := types.TransactionFromRawBytes(decode(item.SignedHex))
		check(err)
		if parsed.Hash().ToHexString() != original.HashHex || !valid(parsed, original.ChainID, original.Policy == "legacy") {
			panic("Go rejected actual Swift signature authorization")
		}
		// Bind every signature's order/scheme/key, not just the first m accepted by Go.
		if len(parsed.Sigs) != len(original.Groups) {
			panic("Swift witness count mismatch")
		}
		hash := parsed.SigHashForChain(original.ChainID)
		for index, group := range original.Groups {
			sig := parsed.Sigs[index]
			if int(sig.M) != group.Threshold || len(sig.SigData) != len(group.Signers) {
				panic("Swift threshold/signature count mismatch")
			}
			expectedKeys := []keypair.PublicKey{}
			for _, id := range group.Keys {
				expectedKeys = append(expectedKeys, public(private[id]))
			}
			if !sdkutilsEqual(sig.PubKeys, expectedKeys) {
				panic("Swift witness keys differ")
			}
			for j, signer := range group.Signers {
				signature, err := cryptoSig.Deserialize(sig.SigData[j])
				check(err)
				if byte(signature.Scheme) != signer.Scheme || !cryptoSig.Verify(public(private[signer.KeyID]), hash[:], signature) {
					panic("Swift signature key/scheme/order mismatch")
				}
			}
		}
	}
	fmt.Printf("Go accepted all %d %s Swift signed transactions and preserved imported bytes\n", len(actual.Records), actual.Group)
}
func sdkutilsEqual(a, b []keypair.PublicKey) bool {
	if len(a) != len(b) {
		return false
	}
	a = keypair.SortPublicKeys(a)
	b = keypair.SortPublicKeys(b)
	for i := range a {
		if !bytes.Equal(keypair.SerializePublicKey(a[i]), keypair.SerializePublicKey(b[i])) {
			return false
		}
	}
	return true
}
