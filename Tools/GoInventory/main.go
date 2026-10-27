// Package main inventories the pinned Go source without importing or running it.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"go/ast"
	"go/parser"
	"go/token"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

type entry struct {
	File     string `json:"file"`
	Line     int    `json:"line"`
	Kind     string `json:"kind"`
	Name     string `json:"name"`
	Stage    int    `json:"stage"`
	Status   string `json:"status"`
	SwiftAPI string `json:"swiftAPI,omitempty"`
	Test     string `json:"test,omitempty"`
}

// Apply the reviewed implementation map so regenerating the AST inventory does
// not silently reset implemented APIs to pending. The map itself is not proof
// of compatibility; named tests and validation records supply that evidence.
func applyCoverage(api []entry, path string) {
	data, err := os.ReadFile(path)
	if os.IsNotExist(err) {
		return
	}
	if err != nil {
		panic(err)
	}
	var coverage struct {
		ImplementedSDKAPIs []struct {
			File  string `json:"file"`
			Name  string `json:"name"`
			Swift string `json:"swift"`
			Test  string `json:"test"`
		} `json:"implementedSDKAPIs"`
	}
	if err := json.Unmarshal(data, &coverage); err != nil {
		panic(err)
	}
	seen := map[string]bool{}
	for _, mapped := range coverage.ImplementedSDKAPIs {
		key := mapped.File + ":" + mapped.Name
		if seen[key] || mapped.Swift == "" || mapped.Test == "" {
			panic("invalid coverage mapping: " + key)
		}
		seen[key] = true
		found := false
		for index := range api {
			if api[index].File == mapped.File && api[index].Name == mapped.Name {
				api[index].Status = "implemented"
				api[index].SwiftAPI = mapped.Swift
				api[index].Test = mapped.Test
				found = true
			}
		}
		if !found {
			panic("coverage API absent from source: " + key)
		}
	}
}

func stage(path string) int {
	switch {
	case strings.Contains(path, "layer2") || strings.Contains(path, "store_proof"):
		return 9
	case strings.HasPrefix(path, "cred"):
		return 8
	case strings.Contains(path, "websocket") || path == "client/ws.go":
		return 7
	case path == "native_contract.go":
		return 6
	case path == "wallet.go" || path == "identity.go":
		return 3
	case path == "account.go" || strings.HasPrefix(path, "bip44/"):
		return 2
	case path == "ont_sdk.go":
		return 4
	case strings.HasPrefix(path, "client/") || strings.HasPrefix(path, "oep4/") || strings.Contains(path, "contract.go"):
		return 5
	default:
		return 1
	}
}

// File-based guesses are insufficient for shared utility files. Assign these
// declarations to the phase that supplies their complete production semantics;
// foundational wire support can exist earlier without claiming API completion.
func declarationStage(path, name string) int {
	// Reviewed by behavior, not the mixed ont_sdk.go filename. Wallet proxy
	// calls reuse the accepted repository semantics; these pending services
	// remain in the full inventory until their own planned phases complete.
	if path == "ont_sdk.go" {
		switch name {
		case "OntologySdk.CreateWallet", "OntologySdk.OpenWallet":
			return 3
		case "OntologySdk", "NewOntologySdk", "OntologySdk.SendTransaction":
			return 5
		case "OntologySdk.SetCredContractAddress":
			return 8
		case "Layer2Sdk", "NewLayer2Sdk":
			return 9
		}
	}

	// Generic offline invocation construction is phase 4; contract-specific
	// business methods and network operations retain their later phases.
	if (path == "native_contract.go" && name == "NativeContract.NewNativeInvokeTransaction") ||
		(path == "neovm_contract.go" && name == "NeoVMContract.NewNeoVMInvokeTransaction") ||
		(path == "wasmvm_contract.go" && name == "WasmVMContract.NewInvokeWasmVmTransaction") {
		return 4
	}
	// Shared client files also declare later transports and Layer2 verification.
	if path == "client/client.go" {
		if name == "Layer2ClientMgr" || name == "NewLayer2ClientMgr" || strings.HasPrefix(name, "Layer2ClientMgr.") {
			return 9
		}
		if name == "ClientMgr.NewWebSocketClient" || name == "ClientMgr.GetWebSocketClient" {
			return 7
		}
	}
	if path == "client/define.go" && (strings.HasPrefix(name, "WS") || strings.HasPrefix(name, "DEFAULT_WS_") || name == "DEFAULT_REQ_TIMEOUT") {
		return 7
	}
	// ONT/ONG and generic network helpers are phase 5, not ONT ID/native administration.
	if path == "native_contract.go" && (name == "Ont" || name == "Ong" || strings.HasPrefix(name, "Ont.") || strings.HasPrefix(name, "Ong.") || name == "NativeContract.InvokeNativeContract" || name == "NativeContract.PreExecInvokeNativeContract") {
		return 5
	}
	// DDO models and key status belong to the ONT ID contract phase, even
	// though the Go SDK declares them alongside encrypted wallet identities.
	if path == "identity.go" {
		switch name {
		case "KEY_STATUS_REVOKE", "KEY_STSTUS_IN_USE", "DDOOwner", "DDOOwner.GetIndex", "DDOAttribute", "DDO":
			return 6
		}
	}
	if path == "ont_sdk.go" && (name == "OntologySdk.GetMultiAddr" || name == "OntologySdk.GetAdddrByPubKey" || name == "OntologySdk.GenerateMnemonicCodesStr" || name == "OntologySdk.GetPrivateKeyFromMnemonicCodesStrBip44") {
		return 2
	}
	if path == "common/define.go" {
		if name == "LAYER2_SYSTEM_ID" || name == "Layer2StoreProof" {
			return 9
		}
		if strings.HasPrefix(name, "WS_SUBSCRIBE_ACTION_") {
			return 7
		}
	}
	if path == "utils/api.go" {
		switch name {
		case "GetLayer2Block", "GetLayer2StoreProof":
			return 9
		case "GetBlock", "GetTransaction", "GetSmartContract":
			return 4
		}
	}
	if path == "utils/utils.go" {
		switch name {
		case "GetContractAddress", "HasAlreadySig", "PubKeysEqual":
			return 2
		case "IsFileExist":
			return 3
		case "TransactionFromHexString":
			return 4
		}
	}
	return stage(path)
}
func main() {
	source := flag.String("source", "../ontology-go-sdk", "Go checkout")
	output := flag.String("output", "docs", "inventory directory")
	flag.Parse()
	var api, tests []entry
	set := token.NewFileSet()
	err := filepath.WalkDir(*source, func(path string, d os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.IsDir() {
			if strings.HasPrefix(d.Name(), ".") {
				return filepath.SkipDir
			}
			return nil
		}
		if !strings.HasSuffix(path, ".go") {
			return nil
		}
		relative, _ := filepath.Rel(*source, path)
		relative = filepath.ToSlash(relative)
		file, err := parser.ParseFile(set, path, nil, 0)
		if err != nil {
			return err
		}
		testFile := strings.HasSuffix(path, "_test.go")
		add := func(kind, name string, pos token.Pos) {
			e := entry{File: relative, Line: set.Position(pos).Line, Kind: kind, Name: name, Stage: declarationStage(relative, name), Status: "pending"}
			if testFile {
				tests = append(tests, e)
			} else {
				api = append(api, e)
			}
		}
		for _, declaration := range file.Decls {
			switch node := declaration.(type) {
			case *ast.FuncDecl:
				if testFile {
					if strings.HasPrefix(node.Name.Name, "Test") {
						add("test", node.Name.Name, node.Pos())
					}
					continue
				}
				if !node.Name.IsExported() {
					continue
				}
				name := node.Name.Name
				if node.Recv != nil {
					receiver := node.Recv.List[0].Type
					if pointer, ok := receiver.(*ast.StarExpr); ok {
						receiver = pointer.X
					}
					if id, ok := receiver.(*ast.Ident); ok {
						name = id.Name + "." + name
					}
				}
				add("function", name, node.Pos())
				if relative == "native_contract.go" && (strings.HasPrefix(name, "Ont.") || strings.HasPrefix(name, "Ong.")) {
					api[len(api)-1].Stage = 5
				}
			case *ast.GenDecl:
				if testFile {
					continue
				}
				for _, spec := range node.Specs {
					switch value := spec.(type) {
					case *ast.TypeSpec:
						if value.Name.IsExported() {
							add("type", value.Name.Name, value.Pos())
						}
					case *ast.ValueSpec:
						for _, name := range value.Names {
							if name.IsExported() {
								add(node.Tok.String(), name.Name, name.Pos())
							}
						}
					}
				}
			}
		}
		return nil
	})
	if err != nil {
		panic(err)
	}
	applyCoverage(api, filepath.Join(*output, "core-coverage.json"))
	applyCoverage(api, filepath.Join(*output, "crypto-coverage.json"))
	applyCoverage(api, filepath.Join(*output, "wallet-coverage.json"))
	applyCoverage(api, filepath.Join(*output, "transaction-coverage.json"))
	applyCoverage(api, filepath.Join(*output, "client-coverage.json"))
	applyCoverage(api, filepath.Join(*output, "identity-contract-coverage.json"))
	applyCoverage(api, filepath.Join(*output, "native-admin-coverage.json"))
	applyCoverage(api, filepath.Join(*output, "websocket-coverage.json"))
	applyCoverage(api, filepath.Join(*output, "credential-coverage.json"))
	applyCoverage(api, filepath.Join(*output, "layer2-coverage.json"))
	for _, item := range []struct {
		name string
		data []entry
	}{{"go-api.json", api}, {"go-tests.json", tests}} {
		sort.Slice(item.data, func(i, j int) bool {
			a, b := item.data[i], item.data[j]
			if a.File == b.File {
				return a.Line < b.Line
			}
			return a.File < b.File
		})
		encoded, err := json.MarshalIndent(item.data, "", "  ")
		if err != nil {
			panic(err)
		}
		if err = os.MkdirAll(*output, 0755); err != nil {
			panic(err)
		}
		if err = os.WriteFile(filepath.Join(*output, item.name), append(encoded, '\n'), 0644); err != nil {
			panic(err)
		}
	}
	implemented := 0
	for _, item := range api {
		if item.Status == "implemented" {
			implemented++
		}
	}
	fmt.Printf("Inventoried %d exported declarations (%d implemented) and %d upstream tests\n", len(api), implemented, len(tests))
}
