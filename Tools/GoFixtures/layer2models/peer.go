package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/http/httptest"
	"os"
	"os/signal"
	"strings"
	"syscall"

	"github.com/gorilla/websocket"
	sdk "github.com/ontio/ontology-go-sdk"
)

func serveLoopback(ready, modelsPath, proofsPath string) {
	var models fixture
	load(modelsPath, &models)
	var proofs struct {
		Records []struct{ Proof, Root, Key, Value string }
	}
	load(proofsPath, &proofs)
	if models.Revision != revision || len(proofs.Records) == 0 {
		panic("unexpected loopback fixtures")
	}
	membership := proofs.Records[0]
	valid, e := sdk.NewLayer2Sdk().VerifyLayer2StoreProof(raw(membership.Key), raw(membership.Value), raw(membership.Proof), raw(membership.Root))
	must(e)
	if !valid {
		panic("invalid controlled proof")
	}
	var block json.RawMessage
	for _, r := range models.Requests {
		if r.Operation == "height" {
			block = json.RawMessage(r.Response)
			break
		}
	}
	if block == nil {
		panic("no frozen Layer2 block")
	}
	proof := json.RawMessage(js(map[string]interface{}{"Type": "iavl", "Proof": membership.Proof, "Value": membership.Value, "Height": 9001, "untrustedRoot": strings.Repeat("00", 32)}))
	dispatch := func(method string, params []interface{}) (json.RawMessage, bool) {
		if method == "getblock" && len(params) == 1 {
			if params[0] == json.Number("9001") || params[0] == strings.Repeat("01", 32) {
				return block, true
			}
		}
		if method == "getstoreproof" && len(params) == 1 && params[0] == membership.Key {
			return proof, true
		}
		return json.RawMessage("null"), false
	}
	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		if r.URL.Path == "/ws" {
			conn, e := (&websocket.Upgrader{}).Upgrade(w, r, nil)
			if e != nil {
				return
			}
			defer conn.Close()
			conn.SetReadLimit(1024 * 1024)
			for {
				_, data, e := conn.ReadMessage()
				if e != nil {
					return
				}
				var body map[string]interface{}
				decoder := json.NewDecoder(bytes.NewReader(data))
				decoder.UseNumber()
				if decoder.Decode(&body) != nil {
					return
				}
				var params []interface{}
				method := ""
				switch body["Action"] {
				case "getblockbyheight":
					method = "getblock"
					params = []interface{}{body["Height"]}
				case "getblockbyhash":
					method = "getblock"
					params = []interface{}{body["Hash"]}
				case "getstoreproof":
					method = "getstoreproof"
					params = []interface{}{body["Key"]}
				}
				result, ok := dispatch(method, params)
				code := 0
				if !ok {
					code = 9
				}
				log.Printf("LAYER2_REQUEST %s", js(map[string]interface{}{"transport": "ws", "request": body, "accepted": ok}))
				if conn.WriteJSON(map[string]interface{}{"Id": body["Id"], "Action": body["Action"], "Result": result, "Error": code, "Desc": "loopback", "Version": "1.0.0"}) != nil {
					return
				}
			}
		}
		var result json.RawMessage
		ok := false
		if r.Method == http.MethodPost && r.URL.Path == "/rpc" {
			var body struct {
				ID     interface{}   `json:"id"`
				Method string        `json:"method"`
				Params []interface{} `json:"params"`
			}
			decoder := json.NewDecoder(io.LimitReader(r.Body, 1024*1024))
			decoder.UseNumber()
			if decoder.Decode(&body) != nil {
				http.Error(w, "bad request", 400)
				return
			}
			result, ok = dispatch(body.Method, body.Params)
			code := 0
			if !ok {
				code = 9
			}
			log.Printf("LAYER2_REQUEST %s", js(map[string]interface{}{"transport": "rpc", "method": body.Method, "params": body.Params, "accepted": ok}))
			fmt.Fprintf(w, `{"id":%s,"result":%s,"error":%d}`, js(body.ID), result, code)
			return
		}
		if r.Method == http.MethodGet {
			switch r.URL.Path {
			case "/api/v1/block/details/height/9001", "/api/v1/block/details/hash/" + strings.Repeat("01", 32):
				if r.URL.Query().Get("raw") == "1" {
					result = block
					ok = true
				}
			case "/api/v1/storeproof/" + membership.Key:
				result = proof
				ok = true
			}
		}
		if result == nil {
			result = json.RawMessage("null")
		}
		code := 0
		if !ok {
			code = 9
		}
		log.Printf("LAYER2_REQUEST %s", js(map[string]interface{}{"transport": "rest", "path": r.URL.RequestURI(), "accepted": ok}))
		fmt.Fprintf(w, `{"Result":%s,"Error":%d,"Desc":"loopback","Version":"1.0.0"}`, result, code)
	})
	server := httptest.NewServer(handler)
	defer server.Close()
	must(os.WriteFile(ready, []byte(js(map[string]string{"httpURL": server.URL, "webSocketURL": "ws" + strings.TrimPrefix(server.URL, "http") + "/ws"})), 0600))
	stop := make(chan os.Signal, 1)
	signal.Notify(stop, os.Interrupt, syscall.SIGTERM)
	defer signal.Stop(stop)
	<-stop
}
