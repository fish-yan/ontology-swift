import BigInt
import Foundation
import OntClient
import OntCore
import OntCrypto

public struct GovernanceFee: Sendable, Equatable {
    public let peerPublicKey: Data
    public let address: Address
    public let peerCost: UInt32
    public let stakeCost: UInt32
    public init(peerPublicKey: Data, address: Address, peerCost: UInt32, stakeCost: UInt32) {
        self.peerPublicKey = peerPublicKey
        self.address = address
        self.peerCost = peerCost
        self.stakeCost = stakeCost
    }
}

public struct GovernanceContract: Sendable {
    public let native: NativeContract
    public init(node: NodeClient, parameterLimits: ContractParameterLimits? = nil) {
        native = NativeContract(node: node, parameterLimits: parameterLimits)
    }
    public func transactionDraft(fee: GovernanceFee, gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil) throws
        -> TransactionDraft
    {
        try native.invocation(
            contract: .governance, version: NativeContractProtocol.defaultVersion,
            method: Data("setFeePercentage".utf8),
            parameters: [
                .structure([
                    .bytes(fee.peerPublicKey), .address(fee.address), .integer(BigInt(fee.peerCost)),
                    .integer(BigInt(fee.stakeCost)),
                ])
            ], gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
    }
    public func setFeePercentage(
        peerPublicKey: Data, peerCost: UInt32, stakeCost: UInt32,
        from signer: any TransactionSigner, gasPrice: UInt64, gasLimit: UInt64,
        payer: (any TransactionSigner)? = nil, nonce: UInt32? = nil
    ) async throws -> Hash256 {
        try Task.checkCancellation()
        let fee = try await GovernanceFee(
            peerPublicKey: peerPublicKey, address: signer.publicKey.address(), peerCost: peerCost, stakeCost: stakeCost)
        let draft = try transactionDraft(fee: fee, gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
        let signed = try await draft.signAll(
            using: payer.map { [$0, signer] } ?? [signer], domain: native.node.signingDomain)
        return try await native.node.broadcast(signed)
    }
}
