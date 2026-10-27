import Foundation
import OntClient
import OntContracts
import OntCore
import OntCrypto

public protocol CredentialClock: Sendable {
    func unixSeconds() throws -> Int64
}

public struct SystemCredentialClock: CredentialClock {
    public init() {}
    public func unixSeconds() -> Int64 { Int64(Date().timeIntervalSince1970.rounded(.down)) }
}

public protocol CredentialIdentifierGenerator: Sendable {
    func nextID() throws -> String
}

public struct UUIDCredentialIdentifierGenerator: CredentialIdentifierGenerator {
    public init() {}
    public func nextID() -> String { CredentialProtocol.uuidPrefix + UUID().uuidString.lowercased() }
}

public struct CredentialIssuanceOptions: Sendable {
    public var contexts: [String]
    public var types: [String]
    public var expiration: Int64
    public var challenge: String
    public var domain: JSONValue?

    public init(
        contexts: [String] = [], types: [String] = [], expiration: Int64 = 0, challenge: String = "",
        domain: JSONValue? = nil
    ) {
        self.contexts = contexts
        self.types = types
        self.expiration = expiration
        self.challenge = challenge
        self.domain = domain
    }
}

public struct CredentialPresentationSigner: Sendable {
    public let identity: String
    public let signer: any TransactionSigner
    public let challenge: String
    public let domain: JSONValue?

    public init(identity: String, signer: any TransactionSigner, challenge: String = "", domain: JSONValue? = nil) {
        self.identity = identity
        self.signer = signer
        self.challenge = challenge
        self.domain = domain
    }
}

public enum CredentialSignatureError: Error, Sendable, Equatable {
    case invalidSignature
    case algorithmMismatch
    case invalidJWTType
    case signerMismatch
}

/// Signature authentication only. Dates, an issuer whitelist and chain status
/// require separate checks. Unknown schema extensions are not authenticated.
public struct CredentialSignatureVerification: Sendable {
    public let identity: String
    public let verificationMethod: String
    public let keyIndex: UInt32
    public let signatureScheme: SignatureScheme
    /// Exactly the known fields in the signed JSON preimage; JWT uses header/payload.
    public let authenticatedJSON: JSONValue
}

/// Immutable services over an explicitly selected node and key directory.
/// Creation never broadcasts and signers need not expose a private key.
public struct CredentialService: Sendable {
    public let node: NodeClient
    public let recordContract: Address
    public let keys: CredentialKeyDirectory
    public let parameterLimits: ContractParameterLimits?
    let limits: JSONLimits
    private let clock: any CredentialClock
    private let identifiers: any CredentialIdentifierGenerator
    private let maximumProofs: Int

    public init(
        node: NodeClient, recordContract: Address, keys: CredentialKeyDirectory? = nil,
        context: CryptoContext = CryptoContext(), clock: any CredentialClock = SystemCredentialClock(),
        identifiers: any CredentialIdentifierGenerator = UUIDCredentialIdentifierGenerator(),
        limits: JSONLimits? = nil, maximumProofs: Int = 1024, parameterLimits: ContractParameterLimits? = nil
    ) throws {
        guard maximumProofs >= 0 else { throw CredentialKeyError.limitExceeded }
        self.node = node
        self.recordContract = recordContract
        self.parameterLimits = parameterLimits
        self.limits = try limits ?? JSONLimits()
        self.keys =
            try keys
            ?? CredentialKeyDirectory(
                resolver: ONTIDCredentialKeyResolver(
                    contract: ONTIDContract(node: node, parameterLimits: parameterLimits), limits: limits),
                context: context, limits: limits)
        self.clock = clock
        self.identifiers = identifiers
        self.maximumProofs = maximumProofs
    }

    public func createSigningRequest(subject: JSONValue?, identity: String, signer: any TransactionSigner) async throws
        -> CredentialSigningRequest
    {
        try Task.checkCancellation()
        let created = try CredentialUTCDate.format(clock.unixSeconds())
        _ = try CredentialSigningRequest(subject: subject, ontID: identity).encoded(limits: limits)
        let signing = try await signingKey(identity: identity, signer: signer)
        let proof = try makeProof(key: signing.key, created: created)
        let draft = try CredentialSigningRequest(subject: subject, ontID: identity, proof: proof)
        let signature = try await sign(draft.signingData(limits: limits), using: signer, signing: signing)
        let result = try CredentialSigningRequest(subject: subject, ontID: identity, proof: proof.withHex(signature))
        _ = try result.protocolEncoded(limits: limits)
        return result
    }

    public func createCredential(
        subject: JSONValue?, issuer: JSONValue, signer: any TransactionSigner,
        options: CredentialIssuanceOptions = CredentialIssuanceOptions()
    ) async throws -> VerifiableCredential {
        try Task.checkCancellation()
        let now = try clock.unixSeconds()
        let created = try CredentialUTCDate.format(now)
        try validateExpiration(options.expiration, now: now)
        let expiration = try options.expiration == 0 ? "" : CredentialUTCDate.format(options.expiration)
        let id = try nextID()
        let status = try CredentialStatus(id: recordContract.hex, type: .attestContract)
        let draft = try VerifiableCredential(
            contexts: CredentialProtocol.defaultContexts + options.contexts, id: id,
            types: CredentialProtocol.defaultCredentialTypes + options.types, issuer: issuer,
            issuanceDate: created, expirationDate: expiration, subject: subject, status: status)
        _ = try draft.encoded(limits: limits)
        let signing = try await signingKey(identity: identity(issuer), signer: signer)
        let proof = try makeProof(
            key: signing.key, created: created, challenge: options.challenge, domain: options.domain)
        let unsigned = try draft.withProof(proof)
        let signature = try await sign(unsigned.signingData(limits: limits), using: signer, signing: signing)
        let result = try draft.withProof(proof.withHex(signature))
        _ = try result.protocolEncoded(limits: limits)
        return result
    }

    public func createPresentation(
        credentials: [VerifiableCredential], holder: JSONValue?, signers: [CredentialPresentationSigner],
        contexts: [String] = [], types: [String] = []
    ) async throws -> VerifiablePresentation {
        try Task.checkCancellation()
        guard signers.count <= maximumProofs else { throw CredentialKeyError.limitExceeded }
        let created = try CredentialUTCDate.format(clock.unixSeconds())
        let draft = try VerifiablePresentation(
            contexts: CredentialProtocol.defaultContexts + contexts, id: nextID(),
            types: CredentialProtocol.defaultPresentationTypes + types, credentials: credentials, holder: holder)
        _ = try draft.encoded(limits: limits)
        var proofs: [CredentialProof] = []
        for entry in signers {
            let signing = try await signingKey(identity: entry.identity, signer: entry.signer)
            let proof = try makeProof(
                key: signing.key, created: created, challenge: entry.challenge, domain: entry.domain)
            let singleton = try draft.withProofs([proof])
            let signature = try await sign(
                singleton.signingData(forProofAt: 0, limits: limits), using: entry.signer, signing: signing)
            proofs.append(try proof.withHex(signature))
        }
        let result = try draft.withProofs(proofs)
        _ = try result.protocolEncoded(limits: limits)
        try Task.checkCancellation()
        return result
    }

    public func createJWTCredential(
        subject: JSONValue?, issuer: JSONValue, signer: any TransactionSigner,
        options: CredentialIssuanceOptions = CredentialIssuanceOptions()
    ) async throws -> CredentialJWT {
        try Task.checkCancellation()
        let now = try clock.unixSeconds()
        let created = try CredentialUTCDate.format(now)
        try validateExpiration(options.expiration, now: now)
        let issuer = try CredentialIdentityProjection.split(issuer)
        let subject = try CredentialIdentityProjection.split(subject)
        let proof = try CredentialProof(
            created: created, challenge: options.challenge, domain: options.domain, purpose: .assertionMethod)
        let vc = try CredentialJWTVC(
            contexts: CredentialProtocol.defaultContexts + options.contexts,
            types: CredentialProtocol.defaultCredentialTypes + options.types, issuer: issuer.object,
            subject: subject.object, status: CredentialStatus(id: recordContract.hex, type: .attestContract),
            proof: proof)
        let claims = try CredentialJWTClaims(
            issuer: issuer.id, subject: subject.id, expiration: options.expiration, notBefore: now, issuedAt: now,
            id: nextID(), credential: vc)
        _ = try claims.encoded(limits: limits)
        let signing = try await signingKey(identity: issuer.id, signer: signer)
        let header = try CredentialJWTHeader(
            proofType: signing.key.record.type, verificationMethod: signing.key.record.id)
        return try await signJWT(CredentialJWT(header: header, payload: claims), using: signer, signing: signing)
    }

    public func createJWTPresentation(
        credentials: [String], holder: JSONValue, signer: any TransactionSigner, contexts: [String] = [],
        types: [String] = [], nonce: String = "", audience: JSONValue? = nil
    ) async throws -> CredentialJWT {
        try Task.checkCancellation()
        let created = try CredentialUTCDate.format(clock.unixSeconds())
        let holder = try CredentialIdentityProjection.split(holder)
        let vp = try CredentialJWTVP(
            contexts: CredentialProtocol.defaultContexts + contexts,
            types: CredentialProtocol.defaultPresentationTypes + types, credentials: credentials,
            holder: holder.object, proof: CredentialProof(created: created, purpose: .assertionMethod))
        let claims = try CredentialJWTClaims(
            issuer: holder.id, audience: audience, id: nextID(), nonce: nonce, presentation: vp)
        _ = try claims.encoded(limits: limits)
        for token in credentials {
            try Task.checkCancellation()
            _ = try CredentialJWT(compact: token, limits: limits)
        }
        let signing = try await signingKey(identity: holder.id, signer: signer)
        let header = try CredentialJWTHeader(
            proofType: signing.key.record.type, verificationMethod: signing.key.record.id)
        return try await signJWT(CredentialJWT(header: header, payload: claims), using: signer, signing: signing)
    }

    public func verifySigningRequest(_ request: CredentialSigningRequest) async throws
        -> CredentialSignatureVerification
    {
        guard let proof = request.proof else { throw CredentialError.missingProof }
        _ = try request.encoded(limits: limits)
        return try await verifyJSON(
            identity: request.ontID, proof: proof, message: request.signingData(limits: limits))
    }

    public func verifyIssuerSignature(_ credential: VerifiableCredential) async throws
        -> CredentialSignatureVerification
    {
        guard let proof = credential.proof else { throw CredentialError.missingProof }
        _ = try credential.encoded(limits: limits)
        return try await verifyJSON(
            identity: identity(credential.issuer), proof: proof, message: credential.signingData(limits: limits))
    }

    public func verifyPresentationProof(_ presentation: VerifiablePresentation, at index: Int) async throws
        -> CredentialSignatureVerification
    {
        guard presentation.proofs.indices.contains(index) else { throw CredentialError.invalidProofIndex }
        guard let proof = presentation.proofs[index] else { throw CredentialError.missingProof }
        _ = try presentation.encoded(limits: limits)
        let identity = String(
            proof.verificationMethod.split(separator: "#", omittingEmptySubsequences: false).first ?? "")
        return try await verifyJSON(
            identity: identity, proof: proof, message: presentation.signingData(forProofAt: index, limits: limits))
    }

    public func verifyJWTSignature(_ jwt: CredentialJWT) async throws -> CredentialSignatureVerification {
        try Task.checkCancellation()
        guard let header = jwt.header, let payload = jwt.payload else { throw CredentialError.invalidJWT }
        guard header.type == CredentialProtocol.jwtHeaderType else { throw CredentialSignatureError.invalidJWTType }
        _ = try jwt.encoded(limits: limits)
        let message = try jwt.signingData(limits: limits)
        let signature = try Signature(serialized: jwt.signatureBytes(maximumCharacters: 11_100))
        let key = try await keys.key(for: payload.issuer, verificationMethod: header.keyID)
        guard CredentialProtocol.jwtSignTypes[key.record.type] == header.algorithm else {
            throw CredentialSignatureError.algorithmMismatch
        }
        try check(signature: signature, message: message, key: key)
        return CredentialSignatureVerification(
            identity: payload.issuer, verificationMethod: key.record.id, keyIndex: key.index,
            signatureScheme: signature.scheme,
            authenticatedJSON: .object(["header": header.protocolJSONValue, "payload": payload.protocolJSONValue]))
    }

    private struct SigningKey: Sendable {
        let key: ResolvedCredentialKey
        let scheme: SignatureScheme
    }

    private func signingKey(identity: String, signer: any TransactionSigner) async throws -> SigningKey {
        try Task.checkCancellation()
        let publicKey = try await signer.publicKey
        let scheme = try await signer.scheme
        let key = try await keys.key(for: identity, publicKey: publicKey)
        try Task.checkCancellation()
        return SigningKey(key: key, scheme: scheme)
    }

    private func makeProof(
        key: ResolvedCredentialKey, created: String, challenge: String = "", domain: JSONValue? = nil
    )
        throws -> CredentialProof
    {
        try CredentialProof(
            signatureType: key.record.type, created: created, challenge: challenge, domain: domain,
            purpose: .assertionMethod, verificationMethod: key.record.id)
    }

    private func sign(_ message: Data, using signer: any TransactionSigner, signing: SigningKey) async throws
        -> Signature
    {
        try Task.checkCancellation()
        let signature = try await signer.sign(.message(message))
        try Task.checkCancellation()
        guard signature.scheme == signing.scheme else { throw CredentialSignatureError.signerMismatch }
        try check(signature: signature, message: message, key: signing.key)
        return signature
    }

    private func signJWT(_ unsigned: CredentialJWT, using signer: any TransactionSigner, signing: SigningKey)
        async throws
        -> CredentialJWT
    {
        let signature = try await sign(unsigned.signingData(limits: limits), using: signer, signing: signing)
        let result = try CredentialJWT(
            header: unsigned.header, payload: unsigned.payload, signatureText: Base64.encode(signature.serialized))
        _ = try result.compactEncoded(limits: limits)
        return result
    }

    private func verifyJSON(identity: String, proof: CredentialProof, message: Data) async throws
        -> CredentialSignatureVerification
    {
        try Task.checkCancellation()
        let signature = try Signature(serialized: Hex.decode(proof.signatureHex, maximumBytes: 8325))
        let key = try await keys.key(for: identity, verificationMethod: proof.verificationMethod)
        guard key.record.type.utf8.elementsEqual(proof.signatureType.utf8) else {
            throw CredentialSignatureError.algorithmMismatch
        }
        try check(signature: signature, message: message, key: key)
        return try CredentialSignatureVerification(
            identity: identity, verificationMethod: key.record.id, keyIndex: key.index,
            signatureScheme: signature.scheme, authenticatedJSON: JSONValue(json: message, limits: limits))
    }

    private func check(signature: Signature, message: Data, key: ResolvedCredentialKey) throws {
        try Task.checkCancellation()
        guard try key.publicKey.verify(signature, for: .message(message)) else {
            throw CredentialSignatureError.invalidSignature
        }
        try Task.checkCancellation()
    }

    private func identity(_ value: JSONValue?) throws -> String { try CredentialIdentityProjection.split(value).id }

    private func nextID() throws -> String {
        let value = try identifiers.nextID()
        guard !value.isEmpty else { throw CredentialError.invalidModel }
        guard value.utf8.count <= limits.maximumStringBytes else { throw JSONValueError.limitExceeded }
        return value
    }

    private func validateExpiration(_ expiration: Int64, now: Int64) throws {
        guard expiration == 0 || expiration >= now else { throw CredentialValidationError.expired }
    }
}

extension CredentialProof {
    fileprivate func withHex(_ signature: Signature) throws -> Self {
        try Self(jsonValue: CredentialFields(jsonValue).replacing(["hex": .string(Hex.encode(signature.serialized))]))
    }
}

extension VerifiableCredential {
    fileprivate func withProof(_ proof: CredentialProof) throws -> Self {
        try Self(jsonValue: CredentialFields(jsonValue).replacing(["proof": proof.constructionJSONValue]))
    }
}

extension VerifiablePresentation {
    fileprivate func withProofs(_ proofs: [CredentialProof]) throws -> Self {
        try Self(
            jsonValue: CredentialFields(jsonValue).replacing(["proof": .array(proofs.map(\.constructionJSONValue))]))
    }
}
