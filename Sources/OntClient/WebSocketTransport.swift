import Foundation
import OntCore

/// One connection and one reader. Implementations must honor cancellation;
/// close must release suspended send/receive operations. No automatic retries.
public protocol WebSocketConnection: Sendable {
    var isConnected: Bool { get async }
    func send(_ message: Data) async throws
    func receive() async throws -> Data
    func close() async
}
public protocol WebSocketConnector: Sendable {
    func connect(to endpoint: URL, maximumMessageBytes: Int) async throws -> any WebSocketConnection
}

public struct URLSessionWebSocketConnector: WebSocketConnector {
    public let connectionTimeout: TimeInterval
    public init(connectionTimeout: TimeInterval = 10) throws {
        guard connectionTimeout.isFinite, connectionTimeout > 0 else { throw WebSocketError.invalidConfiguration }
        self.connectionTimeout = connectionTimeout
    }
    public func connect(to endpoint: URL, maximumMessageBytes: Int) async throws -> any WebSocketConnection {
        try validateWebSocketEndpoint(endpoint)
        guard maximumMessageBytes > 0 else { throw WebSocketError.invalidConfiguration }
        try Task.checkCancellation()
        let opened = WebSocketOpening()
        let delegate = WebSocketDelegate(opening: opened)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = connectionTimeout
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = maximumMessageBytes
        let connection = URLSessionWebSocketConnection(
            session: session, task: task, opening: opened, maximumMessageBytes: maximumMessageBytes)
        task.resume()
        do {
            try await opened.wait()
            try Task.checkCancellation()
            return connection
        } catch {
            await connection.close()
            throw error
        }
    }
}

private actor WebSocketOpening {
    private var outcome: Result<Void, any Error>?
    private(set) var isOpen = false
    private var continuation: CheckedContinuation<Void, any Error>?
    func finish(_ result: Result<Void, any Error>) {
        switch result {
        case .success: if outcome == nil { isOpen = true }
        case .failure: isOpen = false
        }
        guard outcome == nil else { return }
        outcome = result
        continuation?.resume(with: result)
        continuation = nil
    }
    func wait() async throws {
        try Task.checkCancellation()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if let outcome { continuation.resume(with: outcome) } else { self.continuation = continuation }
            }
        } onCancel: {
            Task { await self.finish(.failure(CancellationError())) }
        }
    }
}

private final class WebSocketDelegate: NSObject, URLSessionWebSocketDelegate {
    let opening: WebSocketOpening
    init(opening: WebSocketOpening) { self.opening = opening }
    func urlSession(
        _ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?
    ) {
        Task { await opening.finish(.success(())) }
    }
    func urlSession(
        _ session: URLSession, webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?
    ) {
        Task { await opening.finish(.failure(WebSocketError.closed)) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        Task { await opening.finish(.failure(error ?? WebSocketError.closed)) }
    }
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

private actor URLSessionWebSocketConnection: WebSocketConnection {
    let session: URLSession
    let task: URLSessionWebSocketTask
    let opening: WebSocketOpening
    let maximumMessageBytes: Int
    private var closed = false
    var isConnected: Bool {
        get async {
            let opened = await opening.isOpen
            return !closed && opened
        }
    }
    init(session: URLSession, task: URLSessionWebSocketTask, opening: WebSocketOpening, maximumMessageBytes: Int) {
        self.session = session
        self.task = task
        self.opening = opening
        self.maximumMessageBytes = maximumMessageBytes
    }
    deinit {
        task.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }
    func send(_ message: Data) async throws {
        try Task.checkCancellation()
        guard !closed else { throw WebSocketError.closed }
        guard let string = String(data: message, encoding: .utf8) else { throw EncodingError.invalidUTF8 }
        do {
            let task = task
            try await withTaskCancellationHandler {
                try await task.send(.string(string))
            } onCancel: {
                task.cancel(with: .goingAway, reason: nil)
            }
            try Task.checkCancellation()
            guard !closed else { throw WebSocketError.closed }
        } catch {
            await close()
            throw error
        }
    }
    func receive() async throws -> Data {
        try Task.checkCancellation()
        guard !closed else { throw WebSocketError.closed }
        do {
            let task = task
            let message = try await withTaskCancellationHandler {
                try await task.receive()
            } onCancel: {
                task.cancel(with: .goingAway, reason: nil)
            }
            try Task.checkCancellation()
            guard !closed else { throw WebSocketError.closed }
            let data: Data
            switch message {
            case .data(let bytes): data = bytes
            case .string(let string): data = Data(string.utf8)
            @unknown default: throw WebSocketError.invalidEnvelope
            }
            guard data.count <= maximumMessageBytes else { throw WebSocketError.responseTooLarge }
            return data
        } catch {
            await close()
            throw error
        }
    }
    func close() async {
        guard !closed else { return }
        closed = true
        task.cancel(with: .normalClosure, reason: nil)
        session.invalidateAndCancel()
        await opening.finish(.failure(WebSocketError.closed))
    }
}

func validateWebSocketEndpoint(_ endpoint: URL) throws {
    guard let scheme = endpoint.scheme?.lowercased(), ["ws", "wss"].contains(scheme),
        let host = endpoint.host, !host.isEmpty, endpoint.user == nil, endpoint.password == nil,
        endpoint.fragment == nil
    else { throw WebSocketError.invalidEndpoint }
}
