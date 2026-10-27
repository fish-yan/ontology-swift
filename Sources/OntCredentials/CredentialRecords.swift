import BigInt
import Foundation
import OntClient
import OntContracts
import OntCore
import OntCrypto

public enum CredentialStatusError: Error, Sendable, Equatable {
    case missingStatus
    case unsupportedType
    case unexpectedContract(expected: Address, received: Address)
    case executionFailed(state: UInt8)
    case missingResult
    case notValid(BigInt)
    case signerMismatch
}

/// Arguments are independent of transaction witnesses and do not establish
/// permission to modify the contract. Raw construction never queries or signs.
public enum CredentialRecordOperation: Sendable, Equatable {
    case commit(id: String, issuer: String, keyIndex: UInt32, holder: String)
    case revoke(id: String, identity: String, keyIndex: UInt32)
    case remove(id: String, identity: String, keyIndex: UInt32)

    var parameters: [NeoVMParameter] {
        switch self {
        case .commit(let id, let issuer, let index, let holder):
            [.string("Commit"), .array([.string(id), .string(issuer), .integer(BigInt(index)), .string(holder)])]
        case .revoke(let id, let identity, let index):
            [.string("Revoke"), .array([.string(id), .string(identity), .integer(BigInt(index))])]
        case .remove(let id, let identity, let index):
            [.string("Remove"), .array([.string(id), .string(identity), .integer(BigInt(index))])]
        }
    }
}

public enum CredentialRecordAction: Sendable, Equatable {
    case commit(id: String, issuer: String, holder: String)
    case revoke(id: String, identity: String)
    case remove(id: String, identity: String)

    var identity: String {
        switch self {
        case .commit(_, let issuer, _): issuer
        case .revoke(_, let identity), .remove(_, let identity): identity
        }
    }

    func operation(keyIndex: UInt32) -> CredentialRecordOperation {
        switch self {
        case .commit(let id, let issuer, let holder):
            .commit(id: id, issuer: issuer, keyIndex: keyIndex, holder: holder)
        case .revoke(let id, let identity): .revoke(id: id, identity: identity, keyIndex: keyIndex)
        case .remove(let id, let identity): .remove(id: id, identity: identity, keyIndex: keyIndex)
        }
    }
}

public struct PreparedCredentialRecord: Sendable {
    public let contract: Address
    public let draft: TransactionDraft
    public let authorization: ResolvedCredentialKey
}

extension CredentialService {
    public func recordDraft(
        for operation: CredentialRecordOperation, gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        try NeoVMContract(node: node, parameterLimits: parameterLimits).invocation(
            contract: recordContract, parameters: operation.parameters, gasPrice: gasPrice, gasLimit: gasLimit,
            nonce: nonce)
    }

    /// Resolves the actual key suffix before constructing the transaction.
    public func prepareRecordTransaction(
        for action: CredentialRecordAction, publicKey: PublicKey, gasPrice: UInt64, gasLimit: UInt64,
        nonce: UInt32? = nil
    ) async throws -> PreparedCredentialRecord {
        try Task.checkCancellation()
        let key = try await keys.key(for: action.identity, publicKey: publicKey)
        let draft = try recordDraft(
            for: action.operation(keyIndex: key.index), gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
        try Task.checkCancellation()
        return PreparedCredentialRecord(contract: recordContract, draft: draft, authorization: key)
    }

    public func prepareRevocation(
        of credential: VerifiableCredential, by holder: String, publicKey: PublicKey,
        gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil
    ) async throws -> PreparedCredentialRecord {
        try validateRecordStatus(credential.status)
        return try await prepareRecordTransaction(
            for: .revoke(id: credential.id, identity: holder), publicKey: publicKey, gasPrice: gasPrice,
            gasLimit: gasLimit, nonce: nonce)
    }

    public func prepareRevocation(
        of credential: CredentialJWT, by holder: String, publicKey: PublicKey,
        gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil
    ) async throws -> PreparedCredentialRecord {
        guard let payload = credential.payload, let vc = payload.credential else { throw CredentialError.invalidJWT }
        try validateRecordStatus(vc.status)
        return try await prepareRecordTransaction(
            for: .revoke(id: payload.id, identity: holder), publicKey: publicKey, gasPrice: gasPrice,
            gasLimit: gasLimit, nonce: nonce)
    }

    public func prepareRemoval(
        of credential: VerifiableCredential, by identity: String, publicKey: PublicKey,
        gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil
    ) async throws -> PreparedCredentialRecord {
        try validateRecordStatus(credential.status)
        return try await prepareRecordTransaction(
            for: .remove(id: credential.id, identity: identity), publicKey: publicKey, gasPrice: gasPrice,
            gasLimit: gasLimit, nonce: nonce)
    }

    public func prepareRemoval(
        of credential: CredentialJWT, by identity: String, publicKey: PublicKey,
        gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil
    ) async throws -> PreparedCredentialRecord {
        guard let payload = credential.payload, let vc = payload.credential else { throw CredentialError.invalidJWT }
        try validateRecordStatus(vc.status)
        return try await prepareRecordTransaction(
            for: .remove(id: payload.id, identity: identity), publicKey: publicKey, gasPrice: gasPrice,
            gasLimit: gasLimit, nonce: nonce)
    }

    public func signRecordTransaction(
        _ transaction: PreparedCredentialRecord, using signer: any TransactionSigner,
        payer: (any TransactionSigner)? = nil
    ) async throws -> SignedTransaction {
        try Task.checkCancellation()
        guard transaction.contract == recordContract else {
            throw CredentialStatusError.unexpectedContract(expected: recordContract, received: transaction.contract)
        }
        guard try await signer.publicKey == transaction.authorization.publicKey else {
            throw CredentialStatusError.signerMismatch
        }
        let authorizer = try await CredentialRecordSigner(
            publicKey: transaction.authorization.publicKey, scheme: signer.scheme, delegate: signer)
        var signers: [any TransactionSigner] = []
        if let payer {
            let snapshot = try await CredentialRecordSigner(
                publicKey: payer.publicKey, scheme: payer.scheme, delegate: payer)
            signers.append(snapshot)
        }
        signers.append(authorizer)
        return try await transaction.draft.signAll(using: signers, domain: node.signingDomain)
    }

    /// Explicit broadcast only; failures retain the local hash through NodeClient.
    public func broadcastRecordTransaction(
        _ transaction: PreparedCredentialRecord, using signer: any TransactionSigner,
        payer: (any TransactionSigner)? = nil
    ) async throws -> Hash256 {
        let signed = try await signRecordTransaction(transaction, using: signer, payer: payer)
        return try await node.broadcast(signed)
    }

    public func statusDraft(for id: String, nonce: UInt32? = nil) throws -> TransactionDraft {
        try NeoVMContract(node: node, parameterLimits: parameterLimits).invocation(
            contract: recordContract, parameters: [.string("GetStatus"), .array([.string(id)])], gasPrice: 0,
            gasLimit: 0, nonce: nonce)
    }

    /// Exact NeoVM integer. This is the selected node's response, not a state proof.
    public func status(for id: String, nonce: UInt32? = nil) async throws -> BigInt {
        try Task.checkCancellation()
        let response = try await node.preExecute(statusDraft(for: id, nonce: nonce))
        guard response.state == 1 else { throw CredentialStatusError.executionFailed(state: response.state) }
        guard let result = response.result else { throw CredentialStatusError.missingResult }
        return try result.integer()
    }

    public func verifyStatus(_ credential: VerifiableCredential, nonce: UInt32? = nil) async throws {
        _ = try credential.encoded(limits: limits)
        try validateRecordStatus(credential.status)
        let value = try await status(for: credential.id, nonce: nonce)
        guard value == 1 else { throw CredentialStatusError.notValid(value) }
    }

    public func verifyStatus(_ credential: CredentialJWT, nonce: UInt32? = nil) async throws {
        _ = try credential.encoded(limits: limits)
        guard let payload = credential.payload, let vc = payload.credential else { throw CredentialError.invalidJWT }
        try validateRecordStatus(vc.status)
        let value = try await status(for: payload.id, nonce: nonce)
        guard value == 1 else { throw CredentialStatusError.notValid(value) }
    }

    private func validateRecordStatus(_ status: CredentialStatus?) throws {
        guard let status else { throw CredentialStatusError.missingStatus }
        guard status.type == .attestContract else { throw CredentialStatusError.unsupportedType }
        let address = try Address(hex: status.id)
        guard address == recordContract else {
            throw CredentialStatusError.unexpectedContract(expected: recordContract, received: address)
        }
    }
}

private struct CredentialRecordSigner: TransactionSigner {
    let publicKey: PublicKey
    let scheme: SignatureScheme
    let delegate: any TransactionSigner
    func sign(_ input: SigningInput) async throws -> Signature { try await delegate.sign(input) }
}
