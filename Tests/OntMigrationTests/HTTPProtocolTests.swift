import Foundation
import OntClient
import OntCore
import Testing

private struct ProtocolVectors: Codable {
    struct Constant: Codable, Equatable {
        let goName: String
        let kind: String
        let swiftCase: String
        let value: String
    }
    struct Record: Codable {
        let id: String
        let kind: String
        let inputJSON: String
        let swiftAccepted: Bool
        let projectionJSON: String?
    }
    let constants: [Constant]
    let records: [Record]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "http-protocol", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

private actor ProtocolTransport: HTTPTransport {
    private(set) var requests: [HTTPRequest] = []
    let remoteFailure: Bool
    init(remoteFailure: Bool = false) { self.remoteFailure = remoteFailure }
    func send(_ request: HTTPRequest) throws -> HTTPResponse {
        requests.append(request)
        let requestFields = try request.body.map { try RPCRequest(json: $0) }
        return HTTPResponse(
            statusCode: 200,
            body: try JSONValue.object([
                "ID": .string(requestFields?.id ?? ""),
                "Error": .number(JSONNumber(integer: remoteFailure ? 44004 : 0)),
                "deſc": .string("unicode"), "RESULT": .number(try JSONNumber("18446744073709551615")),
            ]).encoded())
    }
}

@Test func httpProtocolConstantsAndPublicEnvelopesMatchGo() async throws {
    let fixture = try ProtocolVectors.load()
    #expect(fixture.constants.count == 51 && fixture.records.count == 69)
    #expect(RPCMethod.allCases.count == 24 && RESTRoute.allCases.count == 24)
    let endpoint = try #require(URL(string: "http://127.0.0.1:12345/prefix?original=1"))
    let transport = ProtocolTransport()
    let rpc = try RPCClient(endpoint: endpoint, transport: transport)
    let rest = try RESTClient(endpoint: endpoint, transport: transport)
    var constants: [JSONValue] = []
    for value in fixture.constants {
        let actual: String
        switch value.kind {
        case "rpc":
            let method = try #require(RPCMethod(rawValue: value.value))
            #expect(String(describing: method) == value.swiftCase)
            #expect(
                try await rpc.call(method, parameters: [.null], requestID: "protocol-id").integer(UInt64.self)
                    == UInt64.max)
            let last = try #require(await transport.requests.last)
            let request = try RPCRequest(json: #require(last.body))
            #expect(
                request.version == NodeProtocol.rpcVersion && request.method == value.value
                    && request.parameters == [.null])
            actual = method.rawValue
        case "rest":
            let route = try #require(RESTRoute(rawValue: value.value))
            #expect(String(describing: route) == value.swiftCase)
            _ = try await rest.get(route)
            var last = try #require(await transport.requests.last)
            #expect(URLComponents(url: last.url, resolvingAgainstBaseURL: false)?.percentEncodedPath == value.value)
            #expect(URLComponents(url: last.url, resolvingAgainstBaseURL: false)?.percentEncodedQuery == "original=1")
            _ = try await rest.get(route, arguments: ["a/b?c#d%+"], query: ["key": "a b+"])
            last = try #require(await transport.requests.last)
            let expected = value.value + (value.value.hasSuffix("/") ? "" : "/") + "a%2Fb%3Fc%23d%25+"
            #expect(URLComponents(url: last.url, resolvingAgainstBaseURL: false)?.percentEncodedPath == expected)
            #expect(URLComponents(url: last.url, resolvingAgainstBaseURL: false)?.percentEncodedQuery == "key=a+b%2B")
            actual = route.rawValue
        case "action": actual = RPCMethod.sendTransaction.rawValue
        case "version": actual = value.swiftCase == "rpcVersion" ? NodeProtocol.rpcVersion : NodeProtocol.restVersion
        default: throw HTTPClientError.invalidEnvelope
        }
        #expect(actual == value.value)
        constants.append(
            .object([
                "goName": .string(value.goName), "kind": .string(value.kind), "swiftCase": .string(value.swiftCase),
                "value": .string(actual),
            ]))
    }
    var records: [JSONValue] = []
    for record in fixture.records {
        var output: [String: JSONValue] = ["id": .string(record.id), "accepted": .boolean(false)]
        do {
            let input = try JSONValue(json: Data(record.inputJSON.utf8))
            let model: any JSONModel
            let projection: JSONValue
            switch record.kind {
            case "rpcRequest":
                let value = try RPCRequest(jsonValue: input)
                model = value
                projection = value.protocolJSONValue
            case "rpcResponse":
                let value = try RPCResponse(jsonValue: input)
                model = value
                projection = value.protocolJSONValue
            case "restRequest":
                let value = try RESTRequest(jsonValue: input)
                model = value
                projection = value.protocolJSONValue
            case "restResponse":
                let value = try RESTResponse(jsonValue: input)
                model = value
                projection = value.protocolJSONValue
            default: throw HTTPClientError.invalidEnvelope
            }
            #expect(record.swiftAccepted, "\(record.id)")
            #expect(try projection == JSONValue(json: Data(#require(record.projectionJSON).utf8)), "\(record.id)")
            #expect(try JSONValue(json: model.encoded()) == input)
            output["accepted"] = .boolean(true)
            output["projectionJSON"] = .string(String(decoding: try projection.encoded(), as: UTF8.self))
            output["roundTripJSON"] = .string(String(decoding: try model.encoded(), as: UTF8.self))
        } catch { #expect(!record.swiftAccepted, "\(record.id): \(error)") }
        records.append(.object(output))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_HTTP_PROTOCOL_RECORDS"] {
        try JSONValue.object(["constants": .array(constants), "records": .array(records)]).encoded().write(
            to: URL(fileURLWithPath: path))
    }
}

@Test func publicEnvelopeConstructionKeepsPresenceAndNetworkRejections() async throws {
    let rpc = RPCRequest(id: "1", method: "custom", parameters: nil)
    #expect(rpc.parameters == nil && rpc.jsonValue.objectValue?["params"] == .null)
    #expect(try RPCRequest(json: rpc.encoded()).protocolJSONValue == rpc.protocolJSONValue)
    let request = RESTRequest(data: "ff")
    #expect(
        request.action == "sendrawtransaction" && request.typeCode == 0 && request.version == NodeProtocol.restVersion)
    let missing = try RPCResponse(json: Data("{}".utf8))
    let null = try RPCResponse(json: Data(#"{"result":null}"#.utf8))
    #expect(missing.result == nil && null.result == .null)
    #expect(RPCResponse(errorCode: .min, message: "x", result: .boolean(false)).errorCode == .min)
    #expect(
        try RESTResponse(
            json: RESTResponse(action: "x", version: "v", errorCode: .max, message: "desc", result: .array([]))
                .encoded()
        ).errorCode == .max)
    let endpoint = try #require(URL(string: "http://127.0.0.1:12345"))
    let backend = ProtocolTransport(remoteFailure: true)
    let client = try RPCClient(endpoint: endpoint, transport: backend)
    do {
        _ = try await client.call(.version)
        Issue.record("Remote error accepted")
    } catch let error as HTTPClientError {
        guard case .remote(let code, let message, let result) = error else { throw error }
        #expect(code == 44004 && message == "unicode")
        #expect(try JSONValue(json: result).integer(UInt64.self) == UInt64.max)
    }
    #expect(await backend.requests.count == 1)
}
