// Local-only Demo UI peer. It never forwards requests to a real blockchain.
package main

import (
	"bytes"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"math/big"
	"net"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"

	"github.com/ontio/ontology-crypto/keypair"
	sdk "github.com/ontio/ontology-go-sdk"
	"github.com/ontio/ontology/common"
	"github.com/ontio/ontology/core/payload"
	"github.com/ontio/ontology/core/types"
	"github.com/ontio/ontology/core/validation"
)

type metrics struct {
	ONTIDQueries            int      `json:"ontidQueries"`
	Registrations           int      `json:"registrations"`
	RegistrationPreExecutes int      `json:"registrationPreExecutes"`
	Queries                 int      `json:"queries"`
	Balances                int      `json:"balances"`
	Decimals                int      `json:"decimals"`
	PreExecutes             int      `json:"preExecutes"`
	Broadcasts              int      `json:"broadcasts"`
	Forbidden               int      `json:"forbiddenBroadcasts"`
	Verified                int      `json:"goVerifiedTransactions"`
	HashQueries             int      `json:"hashQueries"`
	Hashes                  []string `json:"hashes"`
}

type peer struct {
	sync.Mutex
	Token, Records string
	Armed          bool
	Metrics        metrics
	Transactions   map[string]string
	Registered     map[string]string
}

func (p *peer) save() {
	b, _ := json.MarshalIndent(p.Metrics, "", "  ")
	_ = os.WriteFile(p.Records, append(b, '\n'), 0600)
}

func queryCode(tx *types.Transaction) (kind string, value string, ok bool) {
	invoke, ok := tx.Payload.(*payload.InvokeCode)
	if !ok {
		return "", "", false
	}
	if tx.GasPrice != 0 || tx.GasLimit != 0 || tx.Payer != (common.Address{}) || len(tx.Sigs) != 0 || len(tx.ExtraSigners) != 0 {
		return "", "", false
	}
	for _, asset := range []struct {
		address  common.Address
		amount   int64
		decimals int64
	}{{sdk.ONT_CONTRACT_ADDRESS, 42, 0}, {sdk.ONG_CONTRACT_ADDRESS, 1500000000, 9}} {
		for _, method := range []string{"decimals", "balanceOf"} {
			params := []interface{}{}
			number := asset.decimals
			if method == "balanceOf" {
				if len(invoke.Code) < 21 || invoke.Code[0] != 20 {
					continue
				}
				params = []interface{}{invoke.Code[1:21]}
				number = asset.amount
			}
			expected, err := sdk.NewOntologySdk().Native.NewNativeInvokeTransaction(0, 0, 0, asset.address, method, params)
			if err != nil || !bytes.Equal(invoke.Code, expected.Payload.(*payload.InvokeCode).Code) {
				continue
			}
			encoded := common.BigIntToNeoBytes(big.NewInt(number))
			return method, hex.EncodeToString(encoded), true
		}
	}
	return "", "", false
}

// Extract a direct push only as a candidate, then require complete Go script equality.
func identityCandidate(code []byte) string {
	for i := 1; i+8 <= len(code); i++ {
		n := int(code[i-1])
		if n < 8 || n > 75 || i+n > len(code) {
			continue
		}
		if bytes.HasPrefix(code[i:i+n], []byte("did:ont:")) {
			return string(code[i : i+n])
		}
	}
	return ""
}

func registration(tx *types.Transaction) (string, string, bool) {
	invoke, ok := tx.Payload.(*payload.InvokeCode)
	if !ok {
		return "", "", false
	}
	id := identityCandidate(invoke.Code)
	if id == "" {
		return "", "", false
	}
	for i := 0; i+34 <= len(invoke.Code); i++ {
		if invoke.Code[i] != 33 {
			continue
		}
		key, err := keypair.DeserializePublicKey(invoke.Code[i+1 : i+34])
		if err != nil {
			continue
		}
		expected, err := sdk.NewOntologySdk().Native.OntId.NewRegIDWithPublicKeyTransaction(tx.GasPrice, tx.GasLimit, id, key)
		if err != nil || !bytes.Equal(invoke.Code, expected.Payload.(*payload.InvokeCode).Code) {
			continue
		}
		if len(tx.Sigs) > 0 && (len(tx.Sigs) != 1 || len(tx.Sigs[0].PubKeys) != 1 ||
			!bytes.Equal(keypair.SerializePublicKey(tx.Sigs[0].PubKeys[0]), keypair.SerializePublicKey(key)) || types.AddressFromPubKey(key) != tx.Payer) {
			continue
		}
		return id, hex.EncodeToString(keypair.SerializePublicKey(key)), true
	}
	return "", "", false
}

func documentQuery(tx *types.Transaction) (string, bool) {
	invoke, ok := tx.Payload.(*payload.InvokeCode)
	if !ok {
		return "", false
	}
	if tx.GasPrice != 0 || tx.GasLimit != 0 || tx.Payer != (common.Address{}) || len(tx.Sigs) != 0 || len(tx.ExtraSigners) != 0 {
		return "", false
	}
	id := identityCandidate(invoke.Code)
	if id == "" {
		return "", false
	}
	expected, err := sdk.NewOntologySdk().Native.NewNativeInvokeTransaction(0, 0, 0, sdk.ONT_ID_CONTRACT_ADDRESS, "getDocumentJson", []interface{}{id})
	return id, err == nil && bytes.Equal(invoke.Code, expected.Payload.(*payload.InvokeCode).Code)
}

func (p *peer) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	p.Lock()
	defer p.Unlock()
	defer p.save()
	w.Header().Set("Content-Type", "application/json")
	if r.URL.Path == p.Token+"/metrics" && r.Method == "GET" {
		_ = json.NewEncoder(w).Encode(p.Metrics)
		return
	}
	if r.URL.Path == p.Token+"/arm" && r.Method == "POST" {
		p.Armed = true
		_ = json.NewEncoder(w).Encode(map[string]bool{"armed": true})
		return
	}
	if r.URL.Path != p.Token || r.Method != "POST" {
		http.Error(w, "unsupported", 400)
		return
	}
	var request struct {
		Version string            `json:"jsonrpc"`
		ID      json.RawMessage   `json:"id"`
		Method  string            `json:"method"`
		Params  []json.RawMessage `json:"params"`
	}
	if json.NewDecoder(http.MaxBytesReader(w, r.Body, 2*1024*1024)).Decode(&request) != nil || request.Version != "2.0" {
		http.Error(w, "invalid", 400)
		return
	}
	var result any
	code := 0
	description := ""
	p.Metrics.Queries++
	switch request.Method {
	case "getversion":
		result = "Ontology Demo Local Peer"
	case "getnetworkid":
		result = 999
	case "getrawtransaction":
		var hash string
		if len(request.Params) == 1 {
			_ = json.Unmarshal(request.Params[0], &hash)
		}
		raw, ok := p.Transactions[hash]
		if !ok {
			code = 1
			description = "not found"
		} else {
			result = raw
			p.Metrics.HashQueries++
		}
	case "sendrawtransaction":
		var rawHex string
		if len(request.Params) < 1 || json.Unmarshal(request.Params[0], &rawHex) != nil {
			code = 1
			description = "missing raw"
			break
		}
		raw, err := hex.DecodeString(rawHex)
		if err != nil {
			code = 1
			description = "invalid hex"
			break
		}
		tx, err := types.TransactionFromRawBytes(raw)
		if err != nil || !bytes.Equal(tx.Raw, raw) {
			code = 1
			description = "Go transaction decode failed"
			break
		}
		if len(request.Params) == 2 && string(request.Params[1]) == "1" {
			if id, ok := documentQuery(tx); ok {
				p.Metrics.ONTIDQueries++
				value := ""
				if key, exists := p.Registered[id]; exists {
					document, _ := json.Marshal(map[string]any{"id": id, "publicKey": []any{map[string]string{"id": id + "#keys-1", "publicKeyHex": key}}})
					value = hex.EncodeToString(document)
				}
				result = map[string]any{"State": 1, "Gas": 0, "Result": value}
				break
			}
			if id, _, ok := registration(tx); ok {
				p.Metrics.RegistrationPreExecutes++
				state := 1
				if _, exists := p.Registered[id]; exists {
					state = 0
				}
				result = map[string]any{"State": state, "Gas": 20000, "Result": "01"}
				break
			}
			kind, value, ok := queryCode(tx)
			if ok {
				if kind == "balanceOf" {
					p.Metrics.Balances++
				} else {
					p.Metrics.Decimals++
				}
				result = map[string]any{"State": 1, "Gas": 0, "Result": value}
				break
			}
			invoke, ok := tx.Payload.(*payload.InvokeCode)
			if !ok || !bytes.Contains(invoke.Code, []byte("transfer")) {
				code = 1
				description = "unsupported pre-execution"
				break
			}
			if _, err := sdk.ParseNativeTxPayload(raw); err != nil {
				code = 1
				description = "Go payload decode failed"
				break
			}
			p.Metrics.PreExecutes++
			result = map[string]any{"State": 1, "Gas": 20000, "Result": "01"}
			break
		}
		if len(request.Params) != 1 {
			code = 1
			description = "unsupported params"
			break
		}
		if !p.Armed {
			p.Metrics.Forbidden++
			code = 1
			description = "broadcast not armed by UI test"
			break
		}
		p.Armed = false
		if validation.VerifyTransaction(tx, true) != 0 || len(tx.Sigs) != 1 || len(tx.ExtraSigners) != 0 {
			code = 1
			description = "Go signature verification failed"
			break
		}
		if id, key, ok := registration(tx); ok {
			if _, exists := p.Registered[id]; exists {
				code = 1
				description = "already registered in test peer"
				break
			}
			p.Registered[id] = key
			p.Metrics.Registrations++
		} else if _, err := sdk.ParseNativeTxPayload(raw); err != nil {
			code = 1
			description = "Go native payload decode failed"
			break
		}

		hash := tx.Hash().ToHexString()
		p.Metrics.Broadcasts++
		p.Metrics.Verified++
		p.Metrics.Hashes = append(p.Metrics.Hashes, hash)
		p.Transactions[hash] = rawHex
		result = hash
	default:
		code = 1
		description = "unsupported method"
	}
	_ = json.NewEncoder(w).Encode(map[string]any{"jsonrpc": "2.0", "id": request.ID, "error": code, "desc": description, "result": result})
}

func main() {
	ready := flag.String("ready", "", "new ready JSON path")
	records := flag.String("records", "", "metrics path")
	flag.Parse()
	if *ready == "" || *records == "" {
		panic("ready and records required")
	}
	token := make([]byte, 16)
	if _, err := rand.Read(token); err != nil {
		panic(err)
	}
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		panic(err)
	}
	p := &peer{Token: "/" + hex.EncodeToString(token), Records: *records, Transactions: map[string]string{}, Registered: map[string]string{}}
	url := "http://" + listener.Addr().String() + p.Token
	if !strings.HasPrefix(url, "http://127.0.0.1:") {
		panic("loopback required")
	}
	data, _ := json.Marshal(map[string]string{"url": url})
	if err = os.WriteFile(*ready, data, 0600); err != nil {
		panic(err)
	}
	p.save()
	fmt.Println("Controlled loopback Demo peer ready; never forwards transactions")
	server := http.Server{Handler: p, ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 10 * time.Second, WriteTimeout: 10 * time.Second}
	if err = server.Serve(listener); err != nil {
		panic(err)
	}
}
