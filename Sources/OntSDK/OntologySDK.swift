import Foundation

/// Immutable network/service composition. Wallet repositories are explicitly
/// shared so copying or reconfiguring an SDK cannot create competing storage owners.
public struct OntologySDK: Sendable {
    public let node: NodeClient
    public let wallets: WalletRepository?
    public let parameterLimits: ContractParameterLimits?

    public init(node: NodeClient, wallets: WalletRepository? = nil, parameterLimits: ContractParameterLimits? = nil) {
        self.node = node
        self.wallets = wallets
        self.parameterLimits = parameterLimits
    }

    public init(
        rpcEndpoint: URL, transport: (any HTTPTransport)? = nil, limits: HTTPClientLimits? = nil,
        wallets: WalletRepository? = nil, parameterLimits: ContractParameterLimits? = nil,
        context: CryptoContext = CryptoContext()
    ) throws {
        try self.init(
            node: NodeClient(
                backend: RPCClient(endpoint: rpcEndpoint, transport: transport, limits: limits), context: context),
            wallets: wallets, parameterLimits: parameterLimits)
    }

    public init(
        restEndpoint: URL, transport: (any HTTPTransport)? = nil, limits: HTTPClientLimits? = nil,
        wallets: WalletRepository? = nil, parameterLimits: ContractParameterLimits? = nil,
        context: CryptoContext = CryptoContext()
    ) throws {
        try self.init(
            node: NodeClient(
                backend: RESTClient(endpoint: restEndpoint, transport: transport, limits: limits), context: context),
            wallets: wallets, parameterLimits: parameterLimits)
    }

    public init(
        webSocketEndpoint: URL, connector: (any WebSocketConnector)? = nil, limits: WebSocketLimits? = nil,
        wallets: WalletRepository? = nil, parameterLimits: ContractParameterLimits? = nil,
        context: CryptoContext = CryptoContext()
    ) throws {
        try self.init(
            node: NodeClient(
                backend: WebSocketSession(
                    endpoint: webSocketEndpoint, connector: connector, limits: limits, context: context),
                context: context),
            wallets: wallets, parameterLimits: parameterLimits)
    }

    public var rpcClient: RPCClient? { node.backend as? RPCClient }
    public var restClient: RESTClient? { node.backend as? RESTClient }
    public var webSocketClient: WebSocketSession? { node.backend as? WebSocketSession }
    public var native: NativeContract { NativeContract(node: node, parameterLimits: parameterLimits) }
    public var neoVM: NeoVMContract { NeoVMContract(node: node, parameterLimits: parameterLimits) }
    public var wasmVM: WasmVMContract { WasmVMContract(node: node, parameterLimits: parameterLimits) }
    public var ont: NativeTokenContract { nativeToken(.ont) }
    public var ong: NativeTokenContract { nativeToken(.ong) }
    public var ontID: ONTIDContract { native.ontID }
    public var authorization: AuthorizationContract { native.authorization }
    public var governance: GovernanceContract { native.governance }
    public var globalParameters: GlobalParametersContract { native.globalParameters }

    public func nativeToken(_ asset: NativeAsset, format: NativeTransferFormat = .v1, contractVersion: UInt8 = 0)
        -> NativeTokenContract
    {
        native.token(asset, format: format, contractVersion: contractVersion)
    }
    public func oep4(at address: Address) -> OEP4Contract {
        OEP4Contract(address: address, node: node, parameterLimits: parameterLimits)
    }
    public func using(_ node: NodeClient) -> Self {
        Self(node: node, wallets: wallets, parameterLimits: parameterLimits)
    }

    public func broadcast(_ transaction: SignedTransaction) async throws -> Hash256 {
        try await node.broadcast(transaction)
    }
    public func broadcast(_ transaction: LegacyEthereumTransaction) async throws -> Hash256 {
        try await node.broadcast(transaction)
    }
    public func broadcastUnverified(_ transaction: TransactionDocument) async throws -> Hash256 {
        try await node.broadcastUnverified(transaction)
    }
    public func preExecute(_ draft: TransactionDraft) async throws -> PreExecutionResult {
        try await node.preExecute(draft)
    }
    public func preExecute(_ transaction: TransactionDocument) async throws -> PreExecutionResult {
        try await node.preExecute(transaction)
    }
    public func preExecute(_ transaction: SignedTransaction) async throws -> PreExecutionResult {
        try await node.preExecute(transaction)
    }
    public func waitForBlocks(_ options: BlockWaitOptions, clock: any NodeClock = ContinuousNodeClock()) async throws
        -> UInt32
    {
        try await node.waitForBlocks(options, clock: clock)
    }
}
