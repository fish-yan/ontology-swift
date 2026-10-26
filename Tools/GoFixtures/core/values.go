package main

import (
	"encoding/hex"
	"encoding/json"
	"fmt"
	"strings"

	sdkcommon "github.com/ontio/ontology-go-sdk/common"
	sdkutils "github.com/ontio/ontology-go-sdk/utils"
)

func transferVectors() []map[string]any {
	output := []map[string]any{}
	for _, family := range []string{"info", "infoV2", "delegatedInfo", "delegatedInfoV2", "state", "stateV2", "delegatedState", "delegatedStateV2"} {
		from, to, sender := `"source"`, `"target"`, `"sender"`
		invalidParty := `[1]`
		if strings.Contains(strings.ToLower(family), "state") {
			from, to, sender = `[1,2]`, `[3]`, `[4]`
			invalidParty = `"not an array"`
		}
		prefix := `{"From":` + from + `,"To":` + to + `,"Sender":` + sender + `,"unknown":true,"Value":`
		inputs := []string{prefix + `18446744073709551615}`, prefix + `340282366920938463463374607431768211455}`, prefix + `null}`, prefix + `-1}`, prefix + `"1"}`, prefix + `1e2}`, `{}`, `null`, `{"From":` + invalidParty + `}`, `{"From":[0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,"ignored"]}`}
		for _, input := range inputs {
			var result any
			switch family {
			case "info":
				result = new(sdkcommon.StateInfo)
			case "infoV2":
				result = new(sdkcommon.StateInfoV2)
			case "delegatedInfo":
				result = new(sdkcommon.TransferFromInfo)
			case "delegatedInfoV2":
				result = new(sdkcommon.TransferFromInfoV2)
			case "state":
				result = new(sdkcommon.TransferState)
			case "stateV2":
				result = new(sdkcommon.TransferStateV2)
			case "delegatedState":
				result = new(sdkcommon.TransferFrom)
			case "delegatedStateV2":
				result = new(sdkcommon.TransferFromStateV2)
			}
			err := json.Unmarshal([]byte(input), result)
			vector := map[string]any{"family": family, "json": input, "accepted": err == nil, "source": "fixed input decoded and marshaled by SDK common transfer structs"}
			if err == nil {
				raw, e := json.Marshal(result)
				check(e)
				vector["goJSON"] = string(raw)
			}
			output = append(output, vector)
		}
	}
	return output
}

func responseValueVectors() []map[string]any {
	output := []map[string]any{}
	for _, family := range []string{"version", "uint32", "uint64", "int64", "hash", "storage", "crossChainMessage"} {
		for _, input := range []string{`null`, `0`, `-0`, `-1`, `1.0`, `1e2`, `4294967295`, `4294967296`, `18446744073709551615`, `18446744073709551616`, `-9223372036854775808`, `9223372036854775807`, `""`, `"Ontology"`, `"aabb"`, `"` + strings.Repeat("01", 32) + `"`, `true`, `[]`} {
			var result any
			var err error
			switch family {
			case "version":
				result, err = sdkutils.GetVersion([]byte(input))
			case "uint32":
				result, err = sdkutils.GetUint32([]byte(input))
			case "uint64":
				result, err = sdkutils.GetUint64([]byte(input))
			case "int64":
				result, err = sdkutils.GetInt([]byte(input))
			case "hash":
				value, e := sdkutils.GetUint256([]byte(input))
				err = e
				result = value.ToHexString()
			case "storage":
				value, e := sdkutils.GetStorage([]byte(input))
				err = e
				result = hex.EncodeToString(value)
			case "crossChainMessage":
				result, err = sdkutils.GetCrossChainMsg([]byte(input))
			}
			vector := map[string]any{"family": family, "json": input, "accepted": err == nil, "source": "fixed input evaluated by SDK scalar query parsing helpers"}
			if err == nil {
				vector["expected"] = fmt.Sprint(result)
			}
			output = append(output, vector)
		}
	}
	return output
}

func parameterVectors() []map[string]any {
	output := []map[string]any{}
	for _, input := range []string{`{"Key":"key","Value":"123","extra":true}`, `{}`, `null`, `{"key":null,"VALUE":null}`, `{"Key":1}`} {
		var value sdkcommon.GlobalParam
		err := json.Unmarshal([]byte(input), &value)
		record := map[string]any{"json": input, "accepted": err == nil}
		if err == nil {
			record["key"] = value.Key
			record["value"] = value.Value
		}
		output = append(output, record)
	}
	return output
}

func assetVectors() []map[string]any {
	output := []map[string]any{}
	for _, symbol := range []string{"ONT", "ont", "oNt", "ONG", "ong", "btc", " ONT", ""} {
		address, err := sdkutils.GetAssetAddress(symbol)
		record := map[string]any{"symbol": symbol, "accepted": err == nil}
		if err == nil {
			record["wireHex"] = hex.EncodeToString(address[:])
		}
		output = append(output, record)
	}
	return output
}

func hashStringVectors() []map[string]any {
	output := []map[string]any{}
	for _, input := range []string{`{}`, `null`, `{"Hash":"bad","Height":1,"Transactions":[null,"x"],"extra":true}`, `{"Hash":"` + strings.Repeat("01", 32) + `","Transactions":[]}`, `{"Hash":1}`, `{"Height":-1}`} {
		var value sdkcommon.BlockTxHashesStr
		err := json.Unmarshal([]byte(input), &value)
		record := map[string]any{"json": input, "accepted": err == nil}
		if err == nil {
			raw, e := json.Marshal(value)
			check(e)
			record["goJSON"] = string(raw)
		}
		output = append(output, record)
	}
	return output
}
