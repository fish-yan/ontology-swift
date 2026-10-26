import Foundation
import OntCore

/// Immutable endpoint and policy; only ID allocation has actor-isolated state.
public struct RPCClient: Sendable {
    public let endpoint: URL
    private let transport: any HTTPTransport
    private let limits: HTTPClientLimits
    private let identifiers = RPCIdentifiers()

    public init(endpoint: URL, transport: (any HTTPTransport)? = nil, limits: HTTPClientLimits? = nil) throws {
        try validateHTTPEndpoint(endpoint)
        let limits = try limits ?? HTTPClientLimits()
        self.endpoint = endpoint
        self.limits = limits
        self.transport = try transport ?? URLSessionHTTPTransport(limits: limits)
    }

    public func call(method: String, parameters: [JSONValue] = [], requestID: String? = nil) async throws -> JSONValue {
        try Task.checkCancellation()
        guard !method.isEmpty else { throw HTTPClientError.invalidEnvelope }
        let id: String
        if let requestID { id = requestID } else { id = await identifiers.next() }
        let body = try RPCRequest(id: id, method: method, parameters: parameters).encoded(
            limits: jsonLimits(bytes: limits.maximumRequestBytes))
        guard body.count <= limits.maximumRequestBytes else { throw HTTPClientError.requestTooLarge }
        try Task.checkCancellation()
        let response = try await transport.send(
            HTTPRequest(url: endpoint, method: .post, body: body, timeout: limits.timeout))
        let envelope = try decodeNodeResponse(response, limits: limits)
        guard let returnedID = try nodeField("id", in: envelope), returnedID == .string(id) else {
            throw HTTPClientError.mismatchedRequestID
        }
        let decoded = try RPCResponse(jsonValue: .object(envelope))
        return try nodeResult(code: decoded.errorCode, message: decoded.message, result: decoded.result, limits: limits)
    }
}

public struct RESTClient: Sendable {
    public let endpoint: URL
    private let transport: any HTTPTransport
    private let limits: HTTPClientLimits

    public init(endpoint: URL, transport: (any HTTPTransport)? = nil, limits: HTTPClientLimits? = nil) throws {
        try validateHTTPEndpoint(endpoint)
        let limits = try limits ?? HTTPClientLimits()
        self.endpoint = endpoint
        self.limits = limits
        self.transport = try transport ?? URLSessionHTTPTransport(limits: limits)
    }

    /// Path is separated into segments so user data cannot inject query/fragment syntax.
    public func get(path: [String], query: [String: String]? = nil) async throws -> JSONValue {
        try await perform(method: .get, path: path, query: query, body: nil)
    }

    /// Matches Go RestfulReq's capitalized field names, including Type: 0.
    public func submit(serializedTransaction: Data, preExecute: Bool) async throws -> JSONValue {
        guard serializedTransaction.count <= 1024 * 1024 else { throw HTTPClientError.requestTooLarge }
        let body = try RESTRequest(data: Hex.encode(serializedTransaction)).encoded(
            limits: jsonLimits(bytes: limits.maximumRequestBytes))
        return try await perform(
            method: .post, path: ["api", "v1", "transaction"], query: preExecute ? ["preExec": "1"] : nil, body: body)
    }

    private func perform(method: HTTPRequest.Method, path: [String], query: [String: String]?, body: Data?) async throws
        -> JSONValue
    {
        try Task.checkCancellation()
        guard (body?.count ?? 0) <= limits.maximumRequestBytes else { throw HTTPClientError.requestTooLarge }
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw HTTPClientError.invalidEndpoint
        }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#%")
        let segments = try path.map { segment -> String in
            guard let escaped = segment.addingPercentEncoding(withAllowedCharacters: allowed) else {
                throw HTTPClientError.invalidEndpoint
            }
            return escaped
        }
        components.percentEncodedPath = "/" + segments.joined(separator: "/")
        components.fragment = nil
        if let query {
            let unreserved = CharacterSet(
                charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
            let encode: (String) throws -> String = { value in
                guard let escaped = value.addingPercentEncoding(withAllowedCharacters: unreserved) else {
                    throw HTTPClientError.invalidEndpoint
                }
                return escaped.replacingOccurrences(of: "%20", with: "+")
            }
            let encoded = try query.keys.sorted().map { try encode($0) + "=" + encode(query[$0] ?? "") }.joined(
                separator: "&")
            components.percentEncodedQuery = encoded.isEmpty ? nil : encoded
        }
        guard let url = components.url else { throw HTTPClientError.invalidEndpoint }
        try Task.checkCancellation()
        let response = try await transport.send(
            HTTPRequest(url: url, method: method, body: body, timeout: limits.timeout))
        let fields = try decodeNodeResponse(response, limits: limits)
        let decoded = try RESTResponse(jsonValue: .object(fields))
        return try nodeResult(code: decoded.errorCode, message: decoded.message, result: decoded.result, limits: limits)
    }
}

private actor RPCIdentifiers {
    private var value: UInt64 = 0
    private let prefix = UUID().uuidString
    func next() -> String {
        value &+= 1
        return "\(prefix)-\(value)"
    }
}

private func jsonLimits(bytes: Int) throws -> JSONLimits {
    try JSONLimits(maximumBytes: bytes, maximumStringBytes: bytes)
}

private func decodeNodeResponse(_ response: HTTPResponse, limits: HTTPClientLimits) throws -> [String: JSONValue] {
    try Task.checkCancellation()
    guard (200...299).contains(response.statusCode) else { throw HTTPClientError.httpStatus(response.statusCode) }
    guard response.body.count <= limits.maximumResponseBytes else { throw HTTPClientError.responseTooLarge }
    guard
        case .object(let fields) = try JSONValue(
            json: response.body, limits: jsonLimits(bytes: limits.maximumResponseBytes))
    else {
        throw HTTPClientError.invalidEnvelope
    }
    return fields
}

/// Go matches response struct fields case-insensitively. Reject ambiguous aliases.
private func nodeField(_ name: String, in fields: [String: JSONValue]) throws -> JSONValue? {
    try HTTPEnvelopeFields(.object(fields)).value(name)
}

private func nodeResult(code: Int64, message: String, result: JSONValue?, limits: HTTPClientLimits) throws -> JSONValue
{
    guard code == 0 else {
        throw HTTPClientError.remote(
            code: code, description: message,
            result: try (result ?? .null).encoded(limits: jsonLimits(bytes: limits.maximumResponseBytes)))
    }
    guard let result else { throw HTTPClientError.invalidEnvelope }
    return result
}
