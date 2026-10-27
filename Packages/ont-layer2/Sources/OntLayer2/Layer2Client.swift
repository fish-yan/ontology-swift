import Foundation
import OntClient
import OntCore
import OntCrypto
import OntSDK

/// Uses the existing RPC/REST/WebSocket protocols with Layer2 block decoding.
/// Querying a response never promotes its state root to a trust anchor.
public struct Layer2Client: Sendable {
    public let node: NodeClient
    private let context: CryptoContext
    private let limits: DecodingLimits

    public init(node: NodeClient, context: CryptoContext = CryptoContext(), limits: DecodingLimits? = nil) throws {
        self.node = node
        self.context = context
        self.limits = try limits ?? DecodingLimits()
    }

    public func block(_ reference: BlockReference) async throws -> Layer2Block {
        guard let hex = try await query(.block(reference)).stringValue else { throw JSONValueError.unexpectedType }
        let block = try Layer2Block(
            serialized: Hex.decode(hex, maximumBytes: limits.maximumInputBytes), context: context, limits: limits)
        if let expected = node.expectedEthereumChainID {
            for transaction in block.transactions {
                if let ethereum = transaction.ethereum, ethereum.chainID != expected {
                    throw NodeClientError.unexpectedEthereumChainID
                }
            }
        }
        return block
    }

    public func storeProof(key: Data) async throws -> Layer2ProofResponse {
        guard key.count <= limits.maximumByteStringBytes else { throw EncodingError.limitExceeded }
        return try await Layer2ProofResponse(jsonValue: query(.storeProof(key: key)))
    }

    public func verifyStoreProof(key: Data, value: Data, serializedProof: Data, trustedStateRoot: Data) throws {
        try Layer2StoreProof(serialized: serializedProof, limits: limits).verify(
            key: key, value: value, trustedStateRoot: trustedStateRoot, limits: limits)
    }

    private func query(_ query: NodeQuery) async throws -> JSONValue {
        try Task.checkCancellation()
        let result = try await node.backend.query(query)
        try Task.checkCancellation()
        return result
    }
}

/// Composition replaces Go's embedded inheritance. All ordinary contracts,
/// wallets, network and signing services remain available through `sdk`.
public struct Layer2SDK: Sendable {
    public static let systemID: UInt32 = TransactionSigningDomain.layer2.rawValue
    public let sdk: OntologySDK
    public let layer2: Layer2Client
    public var node: NodeClient { sdk.node }

    public init(sdk: OntologySDK, context: CryptoContext = CryptoContext(), limits: DecodingLimits? = nil) throws {
        guard sdk.node.signingDomain == .layer2 else { throw NodeClientError.incompatibleSigningDomain }
        self.sdk = sdk
        layer2 = try Layer2Client(node: sdk.node, context: context, limits: limits)
    }

    public init(
        backend: any NodeQueryClient, wallets: WalletRepository? = nil, parameterLimits: ContractParameterLimits? = nil,
        context: CryptoContext = CryptoContext(), limits: DecodingLimits? = nil
    ) throws {
        let node = try NodeClient(backend: backend, signingDomain: .layer2, context: context, limits: limits)
        try self.init(
            sdk: OntologySDK(node: node, wallets: wallets, parameterLimits: parameterLimits), context: context,
            limits: limits)
    }
}
