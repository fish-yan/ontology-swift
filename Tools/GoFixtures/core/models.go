package main

import (
	"encoding/json"
	"strings"

	sdkutils "github.com/ontio/ontology-go-sdk/utils"
)

// Fixed response inputs; only parsing helpers run, never RPC or node calls.
func chainResultVectors() []map[string]any {
	hash := strings.Repeat("01", 32)
	groups := []struct {
		family string
		inputs []string
	}{
		{"event", []string{
			`{"TxHash":"` + hash + `","State":1,"GasConsumed":18446744073709551615,"Notify":[{"ContractAddress":"0x1234","States":["transfer",9007199254740993,{"fraction":1.234567890123456789}],"extension":7},null],"extension":{"large":123456789012345678901234567890}}`,
			`{}`, `null`, `{"state":null,"gasconsumed":null,"notify":[]}`, `{"ſtate":1,"GaſConſumed":5,"Notify":[{"ContractAddreß":"ignored","ContractAddreſſ":"correct"}]}`, `{"State":256}`, `{"GasConsumed":-1}`, `{"GasConsumed":18446744073709551616}`, `{"Notify":[5]}`,
		}},
		{"eventList", []string{`[]`, `null`, `[null,{"TxHash":"abc","Notify":[]}]`, `[{"Notify":[{"States":[9007199254740993]}]}]`, `{}`}},
		{"log", []string{`{"TxHash":"abc","ContractAddress":"arbitrary","Message":"本体\nlog","extra":true}`, `{}`, `null`, `{"Message":false}`}},
		{"blockHashes", []string{`{"Hash":"` + hash + `","Height":4294967295,"Transactions":["` + strings.Repeat("ab", 32) + `"],"extra":null}`, `{"Hash":"` + hash + `","Transactions":null}`, `{}`, `{"Hash":"bad"}`, `{"Hash":"` + hash + `","Height":-1}`}},
		{"mempoolState", []string{`{"State":[{"Height":4294967295,"Type":-1,"ErrCode":9223372036854775807,"extra":"x"},null]}`, `{}`, `null`, `{"State":[]}`, `{"State":[{"Height":-1}]}`, `{"State":[{"Type":1.5}]}`}},
		{"mempoolCount", []string{`[0,4294967295]`, `[null,3]`, `[1]`, `[]`, `null`, `{}`, `[1,-1]`, `[1,4294967296]`}},
		{"merkleProof", []string{`{"Type":"merkle","TransactionsRoot":"abc","BlockHeight":4294967295,"CurBlockRoot":"def","CurBlockHeight":2,"TargetHashes":["a",null,"b"],"future":9007199254740993}`, `{}`, `null`, `{"BlockHeight":-1}`, `{"TargetHashes":[5]}`}},
		{"crossStatesProof", []string{`{"Type":"cross","AuditPath":"abcd","extension":true}`, `{}`, `null`, `{"AuditPath":3}`}},
	}
	output := []map[string]any{}
	for _, group := range groups {
		for _, input := range group.inputs {
			var result any
			var err error
			switch group.family {
			case "event":
				result, err = sdkutils.GetSmartContractEvent([]byte(input))
			case "eventList":
				result, err = sdkutils.GetSmartContactEvents([]byte(input))
			case "log":
				result, err = sdkutils.GetSmartContractEventLog([]byte(input))
			case "blockHashes":
				result, err = sdkutils.GetBlockTxHashes([]byte(input))
			case "mempoolState":
				result, err = sdkutils.GetMemPoolTxState([]byte(input))
			case "mempoolCount":
				result, err = sdkutils.GetMemPoolTxCount([]byte(input))
			case "merkleProof":
				result, err = sdkutils.GetMerkleProof([]byte(input))
			case "crossStatesProof":
				result, err = sdkutils.GetCrossStatesProof([]byte(input))
			}
			vector := map[string]any{"family": group.family, "json": input, "accepted": err == nil, "source": "fixed input parsed by pinned ontology-go-sdk/utils/api.go"}
			if err == nil {
				raw, marshalError := json.Marshal(result)
				check(marshalError)
				vector["goJSON"] = string(raw)
			}
			if group.family == "eventList" && strings.Contains(input, "9007199254740993") {
				vector["classification"] = "intentional precision difference: list helper uses float64, Swift retains original token"
			}
			output = append(output, vector)
		}
	}
	return output
}
