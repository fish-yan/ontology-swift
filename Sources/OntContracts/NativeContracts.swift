import BigInt
import Foundation
import OntClient
import OntCore
import OntCrypto

public struct NativeContract: Sendable {
    public let node: NodeClient
    public let parameterLimits: ContractParameterLimits?
    public init(node: NodeClient, parameterLimits: ContractParameterLimits? = nil) {
        self.node = node
        self.parameterLimits = parameterLimits
    }

    public var ontID: ONTIDContract { ONTIDContract(node: node, parameterLimits: parameterLimits) }
    public var globalParameters: GlobalParametersContract {
        GlobalParametersContract(node: node, parameterLimits: parameterLimits)
    }

    public var authorization: AuthorizationContract {
        AuthorizationContract(node: node, parameterLimits: parameterLimits)
    }
    public var governance: GovernanceContract { GovernanceContract(node: node, parameterLimits: parameterLimits) }
    public var ont: NativeTokenContract { token(.ont) }
    public var ong: NativeTokenContract { token(.ong) }
    public func token(
        _ asset: NativeAsset, format: NativeTransferFormat = .v1,
        contractVersion: UInt8 = NativeContractProtocol.defaultVersion
    ) -> NativeTokenContract {
        NativeTokenContract(
            asset: asset, format: format, node: node, contractVersion: contractVersion, parameterLimits: parameterLimits
        )
    }

    public func invocation(
        contract: Address, version: UInt8 = 0, method: Data, parameters: [NeoVMParameter],
        gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        try .invokeNative(
            contract: contract, version: version, method: method, parameters: parameters,
            gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce, limits: parameterLimits)
    }

    public func preExecute(
        contract: Address, version: UInt8 = 0, method: Data, parameters: [NeoVMParameter], nonce: UInt32? = nil
    ) async throws -> PreExecutionResult {
        try Task.checkCancellation()
        return try await node.preExecute(
            invocation(
                contract: contract, version: version, method: method,
                parameters: parameters, gasPrice: 0, gasLimit: 0, nonce: nonce))
    }

    public func invoke(
        contract: Address, version: UInt8 = 0, method: Data, parameters: [NeoVMParameter],
        gasPrice: UInt64, gasLimit: UInt64, signers: [any TransactionSigner], nonce: UInt32? = nil,
        policy: ExtraSignerPolicy = .declared
    ) async throws -> Hash256 {
        try Task.checkCancellation()
        let draft = try invocation(
            contract: contract, version: version, method: method, parameters: parameters,
            gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
        let signed = try await draft.signAll(using: signers, domain: node.signingDomain, policy: policy)
        return try await node.broadcast(signed)
    }
}

public enum NativeTokenError: Error, Sendable, Equatable {
    case invalidAmount
    case resultOutOfRange
    case missingResult
    case executionFailed(state: UInt8)
    case requiresONG
}

public struct NativeTokenTransfer: Sendable, Equatable {
    public let from: Address
    public let to: Address
    public let amount: BigInt
    public init(from: Address, to: Address, amount: BigInt) {
        self.from = from
        self.to = to
        self.amount = amount
    }
}

/// V1 UInt64 and V2 signed big-integer ABI share one service without duplicated wrappers.
/// Amounts use contract base units; no decimal scaling or floating-point conversion.
public struct NativeTokenContract: Sendable {
    public let asset: NativeAsset
    public let format: NativeTransferFormat
    public let contractVersion: UInt8
    public let native: NativeContract

    public init(
        asset: NativeAsset, format: NativeTransferFormat = .v1, node: NodeClient,
        contractVersion: UInt8 = 0, parameterLimits: ContractParameterLimits? = nil
    ) {
        self.asset = asset
        self.format = format
        self.contractVersion = contractVersion
        native = NativeContract(node: node, parameterLimits: parameterLimits)
    }

    public func transferDraft(
        from: Address, to: Address, amount: BigInt, gasPrice: UInt64, gasLimit: UInt64,
        nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        try multiTransferDraft(
            [NativeTokenTransfer(from: from, to: to, amount: amount)],
            gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
    }

    public func multiTransferDraft(
        _ transfers: [NativeTokenTransfer], gasPrice: UInt64, gasLimit: UInt64,
        nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        try draft(
            method: "transfer", parameters: [.array(transfers.map { try state($0) })],
            gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
    }

    public func transferFromDraft(
        sender: Address, from: Address, to: Address, amount: BigInt,
        gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        let transfer = try state(NativeTokenTransfer(from: from, to: to, amount: amount))
        return try draft(
            method: "transferFrom", parameters: [.structure([.address(sender), transfer])],
            gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
    }

    public func approveDraft(
        owner: Address, spender: Address, amount: BigInt, gasPrice: UInt64, gasLimit: UInt64,
        nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        try draft(
            method: "approve", parameters: [state(NativeTokenTransfer(from: owner, to: spender, amount: amount))],
            gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
    }

    public func withdrawalDraft(
        for owner: Address, amount: BigInt, gasPrice: UInt64, gasLimit: UInt64,
        nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        guard asset == .ong else { throw NativeTokenError.requiresONG }
        return try transferFromDraft(
            sender: owner, from: .ont, to: owner, amount: amount,
            gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
    }

    public func transfer(
        from owner: any TransactionSigner, to: Address, amount: BigInt,
        gasPrice: UInt64, gasLimit: UInt64, payer: (any TransactionSigner)? = nil,
        nonce: UInt32? = nil
    ) async throws -> Hash256 {
        try Task.checkCancellation()
        let from = try await owner.publicKey.address()
        let transaction = try transferDraft(
            from: from, to: to, amount: amount, gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
        return try await send(transaction, signers: payer.map { [$0, owner] } ?? [owner])
    }

    public func multiTransfer(
        _ transfers: [NativeTokenTransfer], gasPrice: UInt64, gasLimit: UInt64,
        signers: [any TransactionSigner], nonce: UInt32? = nil
    ) async throws -> Hash256 {
        try Task.checkCancellation()
        return try await send(
            multiTransferDraft(transfers, gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce), signers: signers)
    }

    public func transferFrom(
        sender: any TransactionSigner, from: Address, to: Address, amount: BigInt,
        gasPrice: UInt64, gasLimit: UInt64, payer: (any TransactionSigner)? = nil,
        nonce: UInt32? = nil
    ) async throws -> Hash256 {
        try Task.checkCancellation()
        let senderAddress = try await sender.publicKey.address()
        let transaction = try transferFromDraft(
            sender: senderAddress, from: from, to: to, amount: amount,
            gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
        return try await send(transaction, signers: payer.map { [$0, sender] } ?? [sender])
    }

    public func approve(
        owner: any TransactionSigner, spender: Address, amount: BigInt,
        gasPrice: UInt64, gasLimit: UInt64, payer: (any TransactionSigner)? = nil,
        nonce: UInt32? = nil
    ) async throws -> Hash256 {
        try Task.checkCancellation()
        let ownerAddress = try await owner.publicKey.address()
        let transaction = try approveDraft(
            owner: ownerAddress, spender: spender, amount: amount,
            gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
        return try await send(transaction, signers: payer.map { [$0, owner] } ?? [owner])
    }

    public func withdrawONG(
        account: any TransactionSigner, amount: BigInt, gasPrice: UInt64, gasLimit: UInt64,
        payer: (any TransactionSigner)? = nil, nonce: UInt32? = nil
    ) async throws -> Hash256 {
        try Task.checkCancellation()
        let address = try await account.publicKey.address()
        let transaction = try withdrawalDraft(
            for: address, amount: amount, gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
        return try await send(transaction, signers: payer.map { [$0, account] } ?? [account])
    }

    public func balance(of owner: Address, nonce: UInt32? = nil) async throws -> BigInt {
        try await integer(method: "balanceOf", parameters: [.bytes(owner.wireBytes)], nonce: nonce)
    }
    public func allowance(owner: Address, spender: Address, nonce: UInt32? = nil) async throws -> BigInt {
        try await integer(
            method: "allowance", parameters: [.structure([.address(owner), .address(spender)])], nonce: nonce)
    }
    public func unboundONG(for owner: Address, nonce: UInt32? = nil) async throws -> BigInt {
        guard asset == .ong else { throw NativeTokenError.requiresONG }
        return try await allowance(owner: .ont, spender: owner, nonce: nonce)
    }
    public func totalSupply(nonce: UInt32? = nil) async throws -> BigInt {
        try await integer(method: "totalSupply", parameters: [], nonce: nonce)
    }
    public func decimals(nonce: UInt32? = nil) async throws -> UInt8 {
        let value = try await result(method: "decimals", parameters: [], nonce: nonce).integer()
        guard let byte = UInt8(exactly: value) else { throw NativeTokenError.resultOutOfRange }
        return byte
    }
    public func nameBytes(nonce: UInt32? = nil) async throws -> Data {
        try await result(method: "name", parameters: [], versioned: false, nonce: nonce).bytes()
    }
    public func symbolBytes(nonce: UInt32? = nil) async throws -> Data {
        try await result(method: "symbol", parameters: [], versioned: false, nonce: nonce).bytes()
    }
    public func name(nonce: UInt32? = nil) async throws -> String {
        guard let text = String(data: try await nameBytes(nonce: nonce), encoding: .utf8) else {
            throw OntCore.EncodingError.invalidUTF8
        }
        return text
    }
    public func symbol(nonce: UInt32? = nil) async throws -> String {
        guard let text = String(data: try await symbolBytes(nonce: nonce), encoding: .utf8) else {
            throw OntCore.EncodingError.invalidUTF8
        }
        return text
    }

    private func methodName(_ base: String, versioned: Bool = true) -> Data {
        Data((base + (versioned && format == .v2 ? "V2" : "")).utf8)
    }
    private func state(_ transfer: NativeTokenTransfer) throws -> NeoVMParameter {
        if format == .v1, UInt64(exactly: transfer.amount) == nil { throw NativeTokenError.invalidAmount }
        return .structure([.address(transfer.from), .address(transfer.to), .integer(transfer.amount)])
    }
    private func draft(
        method: String, parameters: [NeoVMParameter], gasPrice: UInt64, gasLimit: UInt64,
        nonce: UInt32?
    ) throws -> TransactionDraft {
        try native.invocation(
            contract: asset.address, version: contractVersion, method: methodName(method),
            parameters: parameters, gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
    }
    private func result(
        method: String, parameters: [NeoVMParameter], versioned: Bool = true,
        nonce: UInt32?
    ) async throws -> VMResult {
        let response = try await native.preExecute(
            contract: asset.address, version: contractVersion,
            method: methodName(method, versioned: versioned), parameters: parameters, nonce: nonce)
        guard response.state == 1 else { throw NativeTokenError.executionFailed(state: response.state) }
        guard let value = response.result else { throw NativeTokenError.missingResult }
        return value
    }
    private func integer(method: String, parameters: [NeoVMParameter], nonce: UInt32?) async throws -> BigInt {
        let value = try await result(method: method, parameters: parameters, nonce: nonce).integer()
        if format == .v1, UInt64(exactly: value) == nil { throw NativeTokenError.resultOutOfRange }
        return value
    }
    private func send(_ draft: TransactionDraft, signers: [any TransactionSigner]) async throws -> Hash256 {
        let transaction = try await draft.signAll(using: signers, domain: native.node.signingDomain)
        return try await native.node.broadcast(transaction)
    }
}
