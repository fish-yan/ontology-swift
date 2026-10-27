import Foundation
import OntSDK
import Testing

@Test func credentialServiceNativeSignaturesAndCreationMatchGoAcrossAllSupportedSchemes() async throws {
    try await verifyCredentialSigningCorpus(
        group: "native", context: CryptoContext(), environment: "ONT_CREDENTIAL_SIGNATURES_NATIVE")
}

private func nativeCredentialService(
    limits: JSONLimits? = nil, maximumProofs: Int = 1024
) throws -> (CredentialService, CredentialSigningVectors, OpaqueCredentialSigner) {
    let fixture = try CredentialSigningVectors.load()
    let vector = try #require(fixture.keys.first { $0.id == "P256" })
    let key = try PrivateKey(serialized: Hex.decode(vector.serializedPrivateHex))
    let directory = try CredentialKeyDirectory(
        resolver: SigningCredentialKeys(key: vector, identities: [fixture.identity, fixture.holder]))
    let service = try CredentialService(
        node: NodeClient(backend: CredentialUnusedNode()), recordContract: Address(hex: fixture.contract),
        keys: directory,
        clock: FixedCredentialClock(seconds: 1_700_000_000),
        identifiers: FixedCredentialIdentifier(value: "urn:uuid:00000000-0000-4000-8000-000000000001"),
        limits: limits, maximumProofs: maximumProofs)
    return (service, fixture, OpaqueCredentialSigner(privateKey: key, scheme: .sha256ECDSA))
}

private actor DefaultCredentialNode: NodeQueryClient {
    let response: JSONValue
    private(set) var requests = 0
    init(_ response: JSONValue) { self.response = response }
    func query(_ query: NodeQuery) throws -> JSONValue { throw NodeClientError.invalidResult }
    func submit(serializedTransaction: Data, preExecute: Bool) throws -> JSONValue {
        #expect(preExecute)
        #expect(try TransactionDocument(serialized: serializedTransaction).witnessLayouts.isEmpty)
        requests += 1
        return response
    }
}

@Test func credentialServiceDefaultDirectoryUsesOnlyONTIDPreExecution() async throws {
    let fixture = try CredentialSigningVectors.load()
    let vector = try #require(fixture.keys.first { $0.id == "P256" })
    let resolver = SigningCredentialKeys(key: vector, identities: [fixture.identity])
    let records = try resolver.publicKeys(for: fixture.identity)
    let bytes = try JSONValue.array(records.map(\.jsonValue)).encoded()
    let response = JSONValue.object([
        "State": .number(JSONNumber(integer: 1)), "Gas": .number(JSONNumber(integer: 0)),
        "Result": .string(Hex.encode(bytes)),
    ])
    let backend = DefaultCredentialNode(response)
    let service = try CredentialService(
        node: NodeClient(backend: backend), recordContract: Address(hex: fixture.contract),
        clock: FixedCredentialClock(seconds: 1_700_000_000))
    let key = try PrivateKey(serialized: Hex.decode(vector.serializedPrivateHex))
    let signer = OpaqueCredentialSigner(privateKey: key, scheme: .sha256ECDSA)
    let request = try await service.createSigningRequest(
        subject: .boolean(false), identity: fixture.identity, signer: signer)
    #expect(try await service.verifySigningRequest(request).identity == fixture.identity)
    #expect(await backend.requests == 2)
}

@Test func credentialServiceRejectsTamperingAndExcludesUnknownFieldsFromAuthentication() async throws {
    let (service, fixture, _) = try nativeCredentialService()
    let record = try #require(
        fixture.records.first { $0.keyID == "P256" && $0.scheme == 1 && $0.kind == "vc" && $0.replay })
    let credential = try VerifiableCredential(json: Data(record.original.utf8))
    var original = try #require(credential.jsonValue.objectValue)
    original["credentialSubject"] = .object(["name": .string("tampered")])
    let changed = try VerifiableCredential(jsonValue: .object(original))
    await #expect(throws: CredentialSignatureError.invalidSignature) {
        try await service.verifyIssuerSignature(changed)
    }
    original = try #require(credential.jsonValue.objectValue)
    original["future"] = .string("not authenticated")
    var proof = try #require(original["proof"]?.objectValue)
    proof["futureProof"] = .boolean(true)
    original["proof"] = .object(proof)
    let extended = try VerifiableCredential(jsonValue: .object(original))
    let receipt = try await service.verifyIssuerSignature(extended)
    #expect(receipt.authenticatedJSON.objectValue?["future"] == nil)
    #expect(receipt.authenticatedJSON.objectValue?["proof"]?.objectValue?["futureProof"] == nil)
    #expect(receipt.authenticatedJSON.objectValue?["proof"]?.objectValue?["hex"] == nil)
    #expect(extended.jsonValue.objectValue?["future"] == .string("not authenticated"))
    #expect(credential.jsonValue.objectValue?["future"] == nil)
}

private actor MisreportingCredentialSigner: TransactionSigner {
    let publicKey: PublicKey
    let scheme: SignatureScheme
    private let signingKey: PrivateKey
    private let cancel: Bool
    init(publicKey: PublicKey, signingKey: PrivateKey, scheme: SignatureScheme, cancel: Bool = false) {
        self.publicKey = publicKey
        self.signingKey = signingKey
        self.scheme = scheme
        self.cancel = cancel
    }
    func sign(_ input: SigningInput) throws -> Signature {
        if cancel { withUnsafeCurrentTask { $0?.cancel() } }
        return try signingKey.sign(input, scheme: .sha256ECDSA)
    }
}

@Test func credentialServiceBindsOpaqueSignerKeySchemeAndCancellation() async throws {
    let (service, fixture, _) = try nativeCredentialService()
    let vector = try #require(fixture.keys.first { $0.id == "P256" })
    let first = try PrivateKey(serialized: Hex.decode(vector.serializedPrivateHex))
    let second = try PrivateKey(rawRepresentation: Data(repeating: 0, count: 31) + Data([2]))
    let wrongKey = MisreportingCredentialSigner(publicKey: first.publicKey, signingKey: second, scheme: .sha256ECDSA)
    await #expect(throws: CredentialSignatureError.invalidSignature) {
        try await service.createSigningRequest(subject: nil, identity: fixture.identity, signer: wrongKey)
    }
    let wrongScheme = MisreportingCredentialSigner(publicKey: first.publicKey, signingKey: first, scheme: .sha224ECDSA)
    await #expect(throws: CredentialSignatureError.signerMismatch) {
        try await service.createSigningRequest(subject: nil, identity: fixture.identity, signer: wrongScheme)
    }
    let cancelling = MisreportingCredentialSigner(
        publicKey: first.publicKey, signingKey: first, scheme: .sha256ECDSA, cancel: true)
    let task = Task {
        try await service.createSigningRequest(subject: nil, identity: fixture.identity, signer: cancelling)
    }
    await #expect(throws: CancellationError.self) { try await task.value }
}

@Test func credentialServiceRejectsExpiredCreationAndResourceLimitsBeforeSigning() async throws {
    let (service, fixture, signer) = try nativeCredentialService(maximumProofs: 1)
    let expired = CredentialIssuanceOptions(expiration: 1_699_999_999)
    await #expect(throws: CredentialValidationError.expired) {
        try await service.createCredential(
            subject: nil, issuer: .string(fixture.identity), signer: signer, options: expired)
    }
    await #expect(throws: CredentialValidationError.expired) {
        try await service.createJWTCredential(
            subject: nil, issuer: .string(fixture.identity), signer: signer, options: expired)
    }
    await #expect(throws: CredentialKeyError.limitExceeded) {
        try await service.createPresentation(
            credentials: [], holder: nil,
            signers: [
                .init(identity: fixture.identity, signer: signer), .init(identity: fixture.holder, signer: signer),
            ])
    }
    let (limited, _, _) = try nativeCredentialService(limits: JSONLimits(maximumBytes: 1))
    await #expect(throws: JSONValueError.limitExceeded) {
        try await limited.createSigningRequest(subject: .string("payload"), identity: fixture.identity, signer: signer)
    }
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await service.createSigningRequest(subject: nil, identity: fixture.identity, signer: signer)
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(await signer.messages.isEmpty)
}

@Test func credentialServiceStructuredIdentitiesNestedTokensAndEmptyProofsAreExplicit() async throws {
    let (service, fixture, signer) = try nativeCredentialService()
    let subject = try JSONValue(json: Data(fixture.subjectJSON.utf8))
    let issuer = JSONValue.object(["id": .string(fixture.identity), "name": .string("Issuer")])
    let json = try await service.createCredential(subject: subject, issuer: issuer, signer: signer)
    #expect(try await service.verifyIssuerSignature(json).identity == fixture.identity)
    let jwt = try await service.createJWTCredential(subject: subject, issuer: issuer, signer: signer)
    #expect(jwt.payload?.subject == subject.objectValue?["id"]?.stringValue)
    #expect(jwt.payload?.credential?.issuer == .object(["name": .string("Issuer")]))
    _ = try await service.verifyJWTSignature(jwt)
    let holder = JSONValue.object(["id": .string(fixture.holder), "name": .string("Holder")])
    let nested = try CredentialJWT(header: jwt.header, payload: jwt.payload, signatureText: "AQ==")
    let vp = try await service.createJWTPresentation(
        credentials: [nested.compactEncoded()], holder: holder, signer: signer, nonce: "n", audience: .boolean(false))
    #expect(vp.payload?.presentation?.types == ["VerifiablePresentation"])
    #expect(vp.payload?.issuer == fixture.holder && vp.payload?.audience == .boolean(false))
    _ = try await service.verifyJWTSignature(vp)
    // Creation authenticates the outer payload; it does not silently verify child tokens.
    await #expect(throws: (any Error).self) { try await service.verifyJWTSignature(nested) }
    let unsigned = try await service.createPresentation(credentials: [json], holder: holder, signers: [])
    #expect(unsigned.proofs.isEmpty)
    await #expect(throws: CredentialError.invalidProofIndex) {
        try await service.verifyPresentationProof(unsigned, at: 0)
    }
    let defaults = UUIDCredentialIdentifierGenerator()
    let id = defaults.nextID()
    #expect(id.hasPrefix("urn:uuid:") && UUID(uuidString: String(id.dropFirst(9))) != nil)
}
