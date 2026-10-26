import Foundation
import OntClient
import OntCore
import Testing

@Test(.enabled(if: ProcessInfo.processInfo.environment["ONT_HTTP_TEST_URL"] != nil))
func urlSessionTransportExercisesActualLoopbackHTTP() async throws {
    let base = try #require(ProcessInfo.processInfo.environment["ONT_HTTP_TEST_URL"])
    let transport = try URLSessionHTTPTransport(limits: HTTPClientLimits(timeout: 5, maximumResponseBytes: 1024))
    let client = try RPCClient(endpoint: #require(URL(string: base + "/rpc")), transport: transport)
    #expect(try await client.call(method: "getversion").integer(UInt64.self) == UInt64.max)
    let redirect = try RPCClient(endpoint: #require(URL(string: base + "/redirect")), transport: transport)
    await #expect(throws: HTTPClientError.httpStatus(307)) {
        try await redirect.call(method: "sendrawtransaction", parameters: [.string("test-only")])
    }
    let failure = try RPCClient(endpoint: #require(URL(string: base + "/status")), transport: transport)
    await #expect(throws: HTTPClientError.httpStatus(503)) {
        try await failure.call(method: "sendrawtransaction", parameters: [.string("test-only")])
    }
    for path in ["large", "stream-large"] {
        let bounded = try RPCClient(endpoint: #require(URL(string: base + "/" + path)), transport: transport)
        await #expect(throws: HTTPClientError.responseTooLarge) { try await bounded.call(method: "getversion") }
    }
    let timeoutLimits = try HTTPClientLimits(timeout: 0.1)
    let slow = try RPCClient(endpoint: #require(URL(string: base + "/delay")), limits: timeoutLimits)
    do {
        _ = try await slow.call(method: "getversion")
        Issue.record("Slow loopback server unexpectedly beat the resource timeout")
    } catch let error as URLError { #expect(error.code == .timedOut) }
    let stats = try await transport.send(HTTPRequest(url: #require(URL(string: base + "/stats")), method: .get))
    let fields = try #require(JSONValue(json: stats.body).objectValue)
    #expect(try fields["/rpc"]?.integer(UInt32.self) == 1)
    #expect(try fields["/redirect"]?.integer(UInt32.self) == 1)
    #expect(try fields["/status"]?.integer(UInt32.self) == 1)
    #expect(try fields["/delay"]?.integer(UInt32.self) == 1)
}
