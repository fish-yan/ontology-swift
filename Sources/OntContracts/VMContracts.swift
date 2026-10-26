import Foundation
import OntClient
import OntCore
import OntCrypto

/// Pure construction is separate from explicitly requested pre-execution or broadcast.
public struct NeoVMContract: Sendable {
    public let node: NodeClient
    public let parameterLimits: ContractParameterLimits?

    public init(node: NodeClient, parameterLimits: ContractParameterLimits? = nil) {
        self.node = node
        self.parameterLimits = parameterLimits
    }

    public func invocation(
        contract: Address, parameters: [NeoVMParameter], gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        try .invokeNeo(
            contract: contract, parameters: parameters, gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce,
            limits: parameterLimits)
    }

    /// The upstream needStorage argument has no effect on deployment encoding.
    public func deployment(
        code: Data, metadata: DeploymentMetadata, gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        try deploymentDraft(
            code: code, machine: .neo, metadata: metadata, gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
    }

    public func preExecute(
        contract: Address, parameters: [NeoVMParameter], nonce: UInt32? = nil
    ) async throws -> PreExecutionResult {
        try Task.checkCancellation()
        return try await node.preExecute(
            invocation(contract: contract, parameters: parameters, gasPrice: 0, gasLimit: 0, nonce: nonce))
    }

    /// Signers are ordered: the first supplies the payer; the rest become ExtraSigners.
    public func invoke(
        contract: Address, parameters: [NeoVMParameter], gasPrice: UInt64, gasLimit: UInt64,
        signers: [any TransactionSigner], nonce: UInt32? = nil, policy: ExtraSignerPolicy = .declared
    ) async throws -> Hash256 {
        try Task.checkCancellation()
        let draft = try invocation(
            contract: contract, parameters: parameters, gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
        return try await broadcast(draft, using: signers, node: node, policy: policy)
    }

    public func deploy(
        code: Data, metadata: DeploymentMetadata, gasPrice: UInt64, gasLimit: UInt64,
        signer: any TransactionSigner, nonce: UInt32? = nil
    ) async throws -> Hash256 {
        try Task.checkCancellation()
        let draft = try deployment(code: code, metadata: metadata, gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
        return try await broadcast(draft, using: [signer], node: node, policy: .declared)
    }
}

public struct WasmVMContract: Sendable {
    public let node: NodeClient
    public let parameterLimits: ContractParameterLimits?

    public init(node: NodeClient, parameterLimits: ContractParameterLimits? = nil) {
        self.node = node
        self.parameterLimits = parameterLimits
    }

    /// Method bytes are preserved, including non-UTF8 names accepted by Go strings.
    public func invocation(
        contract: Address, method: Data, parameters: [WasmVMParameter], gasPrice: UInt64, gasLimit: UInt64,
        nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        try .invokeWasm(
            contract: contract, method: method, parameters: parameters, gasPrice: gasPrice, gasLimit: gasLimit,
            nonce: nonce, limits: parameterLimits)
    }

    public func deployment(
        code: Data, metadata: DeploymentMetadata, gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        try deploymentDraft(
            code: code, machine: .wasm, metadata: metadata, gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
    }

    public func preExecute(
        contract: Address, method: Data, parameters: [WasmVMParameter], nonce: UInt32? = nil
    ) async throws -> PreExecutionResult {
        try Task.checkCancellation()
        return try await node.preExecute(
            invocation(
                contract: contract, method: method, parameters: parameters, gasPrice: 0, gasLimit: 0, nonce: nonce))
    }

    public func invoke(
        contract: Address, method: Data, parameters: [WasmVMParameter], gasPrice: UInt64, gasLimit: UInt64,
        signers: [any TransactionSigner], nonce: UInt32? = nil, policy: ExtraSignerPolicy = .declared
    ) async throws -> Hash256 {
        try Task.checkCancellation()
        let draft = try invocation(
            contract: contract, method: method, parameters: parameters, gasPrice: gasPrice, gasLimit: gasLimit,
            nonce: nonce)
        return try await broadcast(draft, using: signers, node: node, policy: policy)
    }

    public func deploy(
        code: Data, metadata: DeploymentMetadata, gasPrice: UInt64, gasLimit: UInt64,
        signer: any TransactionSigner, nonce: UInt32? = nil
    ) async throws -> Hash256 {
        try Task.checkCancellation()
        let draft = try deployment(code: code, metadata: metadata, gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
        return try await broadcast(draft, using: [signer], node: node, policy: .declared)
    }
}

private func deploymentDraft(
    code: Data, machine: DeploymentVM, metadata: DeploymentMetadata, gasPrice: UInt64, gasLimit: UInt64,
    nonce: UInt32?
) throws -> TransactionDraft {
    try TransactionDraft(
        payload: .deploy(ContractDeployment(code: code, virtualMachine: machine, metadata: metadata)),
        nonce: nonce ?? UInt32.random(in: .min ... .max), gasPrice: gasPrice, gasLimit: gasLimit)
}

private func broadcast(
    _ draft: TransactionDraft, using signers: [any TransactionSigner], node: NodeClient, policy: ExtraSignerPolicy
) async throws -> Hash256 {
    let signed = try await draft.signAll(using: signers, domain: node.signingDomain, policy: policy)
    return try await node.broadcast(signed)
}
