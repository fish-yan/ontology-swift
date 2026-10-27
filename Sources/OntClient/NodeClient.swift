import BigInt
import Foundation
import OntCore
import OntCrypto

public enum NodeClientError: Error, Sendable, Equatable {
    case invalidResult
    case incompatibleSigningDomain
    case unexpectedEthereumChainID
    case mismatchedTransactionHash(expected: Hash256, received: Hash256)
}

/// Submission may have reached the node. Query this hash before deciding to retry.
public struct BroadcastFailure: Error, Sendable {
    public let transactionHash: Hash256
    public let underlyingError: any Error
}

/// Explicit immutable backend selection replaces the mutable Go ClientMgr.
/// Construction and queries never broadcast a transaction implicitly.
public struct NodeClient: Sendable {
    public let backend: any NodeQueryClient
    public let signingDomain: TransactionSigningDomain
    public let expectedEthereumChainID: BigUInt?
    private let context: CryptoContext
    private let limits: DecodingLimits

    public init(
        backend: any NodeQueryClient, signingDomain: TransactionSigningDomain = .ontology,
        expectedEthereumChainID: BigUInt? = nil, context: CryptoContext = CryptoContext(), limits: DecodingLimits? = nil
    ) throws {
        self.backend = backend
        self.signingDomain = signingDomain
        self.expectedEthereumChainID = expectedEthereumChainID
        self.context = context
        self.limits = try limits ?? DecodingLimits()
    }

    public func version() async throws -> String { try scalarString(await query(.version)) }
    public func networkID() async throws -> UInt32 { try scalarUInt32(await query(.networkID)) }
    public func currentBlockHeight() async throws -> UInt32 {
        try scalarUInt32(await query(.currentBlockHeight))
    }
    public func currentBlockHash() async throws -> Hash256 {
        try Hash256(hex: scalarString(await query(.currentBlockHash)))
    }
    public func blockHash(height: UInt32) async throws -> Hash256 {
        try Hash256(hex: scalarString(await query(.blockHash(height: height))))
    }
    public func blockHeight(transaction hash: Hash256) async throws -> UInt32 {
        try scalarUInt32(await query(.blockHeight(transaction: hash)))
    }
    public func blockInfo(height: UInt32) async throws -> JSONValue {
        try await query(.blockInfo(height: height))
    }

    public func block(_ reference: BlockReference) async throws -> BlockDocument {
        let hex = try scalarString(await query(.block(reference)))
        return try BlockDocument(
            serialized: Hex.decode(hex, maximumBytes: limits.maximumInputBytes), context: context,
            expectedEthereumChainID: expectedEthereumChainID, limits: limits)
    }
    public func transaction(_ hash: Hash256) async throws -> TransactionDocument {
        let hex = try scalarString(await query(.transaction(hash)))
        return try TransactionDocument(
            hex: hex, context: context, expectedEthereumChainID: expectedEthereumChainID, limits: limits)
    }
    public func blockTransactions(height: UInt32) async throws -> BlockTransactionHashes {
        try BlockTransactionHashes(jsonValue: await query(.blockTransactions(height: height)))
    }
    public func storage(contract: Address, key: Data) async throws -> Data {
        try Hex.decode(
            scalarString(await query(.storage(contract: contract, key: key))),
            maximumBytes: limits.maximumByteStringBytes)
    }
    public func contract(_ address: Address) async throws -> ContractDeployment? {
        let hex = try scalarString(await query(.contract(address)))
        if hex.isEmpty { return nil }
        return try ContractDeployment(
            serialized: Hex.decode(hex, maximumBytes: limits.maximumInputBytes), limits: limits)
    }
    public func events(transaction hash: Hash256) async throws -> SmartContractEvent? {
        let value = try await query(.events(transaction: hash))
        return try value == .null ? nil : SmartContractEvent(jsonValue: value)
    }
    public func eventsInBlock(height: UInt32) async throws -> [SmartContractEvent?]? {
        let value = try await query(.eventsInBlock(height: height))
        if value == .null || value == .string("") { return nil }
        guard let events = value.arrayValue else { throw NodeClientError.invalidResult }
        return try events.map { $0 == .null ? nil : try SmartContractEvent(jsonValue: $0) }
    }
    public func merkleProof(transaction hash: Hash256) async throws -> MerkleProofResponse {
        try MerkleProofResponse(jsonValue: await query(.merkleProof(transaction: hash)))
    }
    public func crossStatesProof(height: UInt32, key: Data) async throws -> CrossStatesProofResponse {
        try CrossStatesProofResponse(jsonValue: await query(.crossStatesProof(height: height, key: key)))
    }
    public func crossStatesLeafHashes(height: JSONNumber) async throws -> CrossStateLeafHashes {
        try CrossStateLeafHashes(jsonValue: await query(.crossStatesLeafHashes(height: height)))
    }
    public func crossChainMessage(height: UInt32) async throws -> String {
        try scalarString(await query(.crossChainMessage(height: height)))
    }
    public func mempoolState(transaction hash: Hash256) async throws -> MempoolTransactionState {
        try MempoolTransactionState(jsonValue: await query(.mempoolState(transaction: hash)))
    }
    public func mempoolCount() async throws -> MempoolTransactionCount {
        try MempoolTransactionCount(jsonValue: await query(.mempoolCount))
    }

    public func preExecute(_ draft: TransactionDraft) async throws -> PreExecutionResult {
        try await preExecute(TransactionDocument(draft: draft, context: context))
    }
    public func preExecute(_ document: TransactionDocument) async throws -> PreExecutionResult {
        try checkEthereumChain(document.ethereum)
        return try await preExecute(serialized: document.serialized)
    }
    /// A validated signed transaction retains its provider and domain guarantees;
    /// submitting it does not require decoding keys through a second context.
    public func preExecute(_ transaction: SignedTransaction) async throws -> PreExecutionResult {
        guard transaction.domain == signingDomain else { throw NodeClientError.incompatibleSigningDomain }
        return try await preExecute(serialized: transaction.serialized)
    }
    private func preExecute(serialized: Data) async throws -> PreExecutionResult {
        try Task.checkCancellation()
        let result = try await backend.submit(serializedTransaction: serialized, preExecute: true)
        try Task.checkCancellation()
        return try PreExecutionResult(jsonValue: result)
    }

    public func broadcast(_ transaction: SignedTransaction) async throws -> Hash256 {
        guard transaction.domain == signingDomain else { throw NodeClientError.incompatibleSigningDomain }
        return try await submit(bytes: transaction.serialized, hash: transaction.hash)
    }
    public func broadcast(_ transaction: LegacyEthereumTransaction) async throws -> Hash256 {
        try checkEthereumChain(transaction)
        return try await submit(bytes: transaction.serialized, hash: transaction.hash)
    }
    /// Preserves Go's ability to submit unsigned/partial transactions explicitly.
    /// A structurally parsed document does not establish signature authorization.
    public func broadcastUnverified(_ document: TransactionDocument) async throws -> Hash256 {
        try checkEthereumChain(document.ethereum)
        return try await submit(bytes: document.serialized, hash: document.hash)
    }

    private func query(_ operation: NodeQuery) async throws -> JSONValue {
        try Task.checkCancellation()
        let value = try await backend.query(operation)
        try Task.checkCancellation()
        return value
    }

    private func submit(bytes: Data, hash: Hash256) async throws -> Hash256 {
        try Task.checkCancellation()
        do {
            let result = try await backend.submit(serializedTransaction: bytes, preExecute: false)
            try Task.checkCancellation()
            let received = try Hash256(hex: scalarString(result))
            guard received == hash else {
                throw NodeClientError.mismatchedTransactionHash(expected: hash, received: received)
            }
            return received
        } catch {
            throw BroadcastFailure(transactionHash: hash, underlyingError: error)
        }
    }
    private func checkEthereumChain(_ transaction: LegacyEthereumTransaction?) throws {
        if let transaction, let expectedEthereumChainID, transaction.chainID != expectedEthereumChainID {
            throw NodeClientError.unexpectedEthereumChainID
        }
    }
}

private func scalarString(_ value: JSONValue) throws -> String {
    if value == .null { return "" }
    guard let string = value.stringValue else { throw NodeClientError.invalidResult }
    return string
}
private func scalarUInt32(_ value: JSONValue) throws -> UInt32 { try value == .null ? 0 : value.integer(UInt32.self) }

public struct CrossStateLeafHashes: JSONModel, Equatable {
    public let height: UInt32
    public let hashes: [String]
    public let jsonValue: JSONValue
    public init(jsonValue: JSONValue) throws {
        let fields: [String: JSONValue]
        if jsonValue == .null {
            fields = [:]
        } else if let object = jsonValue.objectValue {
            fields = object
        } else {
            throw NodeClientError.invalidResult
        }
        func field(_ name: String) throws -> JSONValue? {
            // Go Unicode SimpleFold's extra equivalents for ASCII schema fields.
            func folded(_ text: String) -> [UInt32] {
                text.unicodeScalars.map {
                    switch $0.value {
                    case 97...122: $0.value - 32
                    case 0x17f: 83
                    case 0x212a: 75
                    default: $0.value
                    }
                }
            }
            let matches = fields.keys.filter { folded($0) == folded(name) }
            guard matches.count <= 1 else { throw JSONValueError.duplicateKey(name) }
            return matches.first.flatMap { fields[$0] }
        }
        height = try scalarUInt32(field("height") ?? .null)
        let values = try field("hashes") ?? .null
        if values == .null {
            hashes = []
        } else {
            guard let array = values.arrayValue else { throw NodeClientError.invalidResult }
            hashes = try array.map(scalarString)
        }
        self.jsonValue = jsonValue
    }
}
