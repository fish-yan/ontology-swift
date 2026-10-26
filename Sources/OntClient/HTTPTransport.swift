import Foundation

public enum HTTPClientError: Error, Sendable, Equatable {
    case unsupportedOperation
    case invalidEndpoint
    case invalidConfiguration
    case requestTooLarge
    case responseTooLarge
    case invalidHTTPResponse
    case httpStatus(Int)
    case invalidEnvelope
    case mismatchedRequestID
    case remote(code: Int64, description: String, result: Data)
}

public struct HTTPClientLimits: Sendable {
    public let timeout: TimeInterval
    public let maximumRequestBytes: Int
    public let maximumResponseBytes: Int

    public init(
        timeout: TimeInterval = 300, maximumRequestBytes: Int = 4 * 1024 * 1024,
        maximumResponseBytes: Int = 40 * 1024 * 1024
    ) throws {
        guard timeout.isFinite, timeout > 0, maximumRequestBytes >= 0, maximumResponseBytes >= 0 else {
            throw HTTPClientError.invalidConfiguration
        }
        self.timeout = timeout
        self.maximumRequestBytes = maximumRequestBytes
        self.maximumResponseBytes = maximumResponseBytes
    }
}

public struct HTTPRequest: Sendable, Equatable {
    public enum Method: String, Sendable {
        case get = "GET"
        case post = "POST"
    }
    public let url: URL
    public let method: Method
    public let body: Data?
    public let timeout: TimeInterval

    public init(url: URL, method: Method, body: Data? = nil, timeout: TimeInterval = 300) throws {
        try validateHTTPEndpoint(url)
        guard timeout.isFinite, timeout > 0 else { throw HTTPClientError.invalidConfiguration }
        self.url = url
        self.method = method
        self.body = body
        self.timeout = timeout
    }
}

public struct HTTPResponse: Sendable, Equatable {
    public let statusCode: Int
    public let body: Data
    public init(statusCode: Int, body: Data) {
        self.statusCode = statusCode
        self.body = body
    }
}

/// Implementations must honor cancellation and perform one attempt only.
/// No automatic retry or redirect, especially for transaction submissions.
public protocol HTTPTransport: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

/// Bounded streaming avoids buffering an untrusted oversized body first.
public final class URLSessionHTTPTransport: HTTPTransport {
    private let session: URLSession
    private let limits: HTTPClientLimits

    public init(limits: HTTPClientLimits? = nil) throws {
        let limits = try limits ?? HTTPClientLimits()
        self.limits = limits
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = limits.timeout
        configuration.timeoutIntervalForResource = limits.timeout
        configuration.httpMaximumConnectionsPerHost = 5
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration, delegate: NoHTTPRedirects(), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        try Task.checkCancellation()
        guard (request.body?.count ?? 0) <= limits.maximumRequestBytes else { throw HTTPClientError.requestTooLarge }
        var native = URLRequest(
            url: request.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: request.timeout)
        native.httpMethod = request.method.rawValue
        native.httpBody = request.body
        native.setValue("application/json", forHTTPHeaderField: "Accept")
        if request.body != nil { native.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (bytes, response) = try await session.bytes(for: native)
        defer { bytes.task.cancel() }
        guard let response = response as? HTTPURLResponse else { throw HTTPClientError.invalidHTTPResponse }
        guard response.expectedContentLength < 0 || response.expectedContentLength <= limits.maximumResponseBytes else {
            throw HTTPClientError.responseTooLarge
        }
        var body = Data()
        for try await byte in bytes {
            guard body.count < limits.maximumResponseBytes else { throw HTTPClientError.responseTooLarge }
            body.append(byte)
        }
        try Task.checkCancellation()
        return HTTPResponse(statusCode: response.statusCode, body: body)
    }
}

private final class NoHTTPRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

func validateHTTPEndpoint(_ url: URL) throws {
    guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
        let host = url.host, !host.isEmpty, url.user == nil, url.password == nil
    else {
        throw HTTPClientError.invalidEndpoint
    }
}
