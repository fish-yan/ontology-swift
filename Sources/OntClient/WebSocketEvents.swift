import Foundation
import OntCore
import OntCrypto

public enum WebSocketEventCategory: String, CaseIterable, Sendable {
    case block = "Block"
    case blockTransactions = "BlockTxHash"
    case notify = "Notify"
    case log = "Log"
}

public struct WebSocketEvent: Sendable, Equatable {
    public enum Payload: Sendable, Equatable {
        case rawBlock(BlockDocument)
        case jsonBlock(JSONValue)
        case blockTransactions(BlockTransactionHashes)
        case notify(SmartContractEvent?)
        case log(ContractLog?)
    }
    public let action: WebSocketPushAction
    public let payload: Payload
    public let response: WebSocketResponse
    public var category: WebSocketEventCategory {
        switch action {
        case .rawBlock, .jsonBlock: .block
        case .blockTransactions: .blockTransactions
        case .notify: .notify
        case .log: .log
        }
    }

    /// Structural decoding only. A received block does not authenticate consensus.
    public init(response: WebSocketResponse, context: CryptoContext = CryptoContext(), limits: DecodingLimits? = nil)
        throws
    {
        guard response.id.isEmpty else { throw WebSocketError.invalidEnvelope }
        guard response.errorCode == WebSocketProtocol.successCode else {
            throw WebSocketError.remote(
                code: response.errorCode, description: response.description, result: response.result)
        }
        guard let action = WebSocketPushAction(rawValue: response.action) else {
            throw WebSocketError.unknownPushAction(response.action)
        }
        guard let result = response.result else { throw WebSocketError.missingResult }
        switch action {
        case .rawBlock:
            let limits = try limits ?? DecodingLimits()
            guard let hex = result.stringValue else { throw WebSocketError.invalidEnvelope }
            payload = .rawBlock(
                try BlockDocument(
                    serialized: Hex.decode(hex, maximumBytes: limits.maximumInputBytes), context: context,
                    limits: limits))
        case .jsonBlock:
            guard result.objectValue != nil else { throw WebSocketError.invalidEnvelope }
            payload = .jsonBlock(result)
        case .blockTransactions:
            payload = .blockTransactions(try BlockTransactionHashes(jsonValue: result))
        case .notify:
            payload = .notify(try result == .null ? nil : SmartContractEvent(jsonValue: result))
        case .log:
            payload = .log(try result == .null ? nil : ContractLog(jsonValue: result))
        }
        self.action = action
        self.response = response
    }
}

public enum WebSocketLifecycleEvent: Sendable {
    case stateChanged(WebSocketConnectionState)
    case failure(any Error)
    case subscriptionsRestored
    case reconnectScheduled(attempt: Int, delay: Duration)
    case reconnectExhausted(attempts: Int)
}

/// Each stream has its own bounded buffer. Overflow terminates that observer
/// with an error; it does not drop an event silently or block the socket reader.
struct WebSocketStreams<Element: Sendable>: Sendable {
    private struct Observer: Sendable {
        let continuation: AsyncThrowingStream<Element, any Error>.Continuation
        let accepts: @Sendable (Element) -> Bool
    }
    private var observers: [UUID: Observer] = [:]
    var count: Int { observers.count }
    mutating func make(
        capacity: Int, initial: Element? = nil, accepts: @escaping @Sendable (Element) -> Bool = { _ in true },
        terminated: @escaping @Sendable (UUID) -> Void
    ) -> AsyncThrowingStream<Element, any Error> {
        let id = UUID()
        let pair = AsyncThrowingStream<Element, any Error>.makeStream(bufferingPolicy: .bufferingOldest(capacity))
        pair.continuation.onTermination = { _ in terminated(id) }
        observers[id] = Observer(continuation: pair.continuation, accepts: accepts)
        if let initial { pair.continuation.yield(initial) }
        return pair.stream
    }
    mutating func yield(_ value: Element) {
        for (id, observer) in observers where observer.accepts(value) {
            switch observer.continuation.yield(value) {
            case .enqueued: break
            case .dropped:
                observers.removeValue(forKey: id)
                observer.continuation.finish(throwing: WebSocketError.streamOverflow)
            case .terminated: observers.removeValue(forKey: id)
            @unknown default:
                observers.removeValue(forKey: id)
                observer.continuation.finish(throwing: WebSocketError.streamOverflow)
            }
        }
    }
    mutating func remove(_ id: UUID) { observers.removeValue(forKey: id) }
    mutating func finish() {
        let current = Array(observers.values)
        observers.removeAll()
        for observer in current { observer.continuation.finish() }
    }
}

public enum WebSocketSubscriptionTopic: Sendable {
    case events
    case rawBlocks
    case jsonBlocks
    case blockTransactions
}
