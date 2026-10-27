import Foundation
import OntSDK
import Testing

private struct CredentialKeyVectors: Decodable {
    struct Record: Decodable {
        let id: String
        let group: String
        let identity: String
        let listJSON: String
        let responseJSON: String
        let verificationMethod: String
        let targetPublicHex: String
        let unsignedHex: String
        let swiftListAccepted: Bool
        let swiftByIDAccepted: Bool
        let swiftByPublicAccepted: Bool
        let expectedIndex: UInt32
        let expectedPublicIndex: UInt32
        let expectedPublicHex: String?
        let listProtocolJSON: String?
    }
    struct Trust: Decodable {
        let id: String
        let issuerJSON: String
        let allowed: [String]?
        let swiftAccepted: Bool
    }
    let goSDKRevision: String
    let records: [Record]
    let trust: [Trust]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "credential-keys", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

private actor CredentialKeyNode: NodeQueryClient {
    let response: JSONValue
    private(set) var requests: [Data] = []
    init(_ response: JSONValue) { self.response = response }
    func query(_ query: NodeQuery) throws -> JSONValue { throw NodeClientError.invalidResult }
    func submit(serializedTransaction: Data, preExecute: Bool) throws -> JSONValue {
        #expect(preExecute)
        requests.append(serializedTransaction)
        return response
    }
}

@Test func credentialKeysMatchGoQueriesAndCorrectRawEncodingAndIndexGaps() async throws {
    let fixture = try CredentialKeyVectors.load()
    #expect(fixture.goSDKRevision == OntBaseline.goSDKRevision)
    #expect(fixture.records.count == 53 && fixture.trust.count == 9)
    var outputs: [JSONValue] = []
    let records = fixture.records.filter { $0.group == "native" }
    #expect(records.count == 46)
    for record in records {
        let backend = CredentialKeyNode(try JSONValue(json: Data(record.responseJSON.utf8)))
        let node = try NodeClient(backend: backend)
        let directory = try CredentialKeyDirectory(
            resolver: ONTIDCredentialKeyResolver(contract: ONTIDContract(node: node)))
        let target = try PublicKey(serialized: Hex.decode(record.targetPublicHex))
        var output: [String: JSONValue] = [
            "id": .string(record.id), "listAccepted": .boolean(false), "byIDAccepted": .boolean(false),
            "byPublicAccepted": .boolean(false), "index": .number(JSONNumber(integer: 0)),
            "publicIndex": .number(JSONNumber(integer: 0)),
        ]
        do {
            let keys = try await directory.records(for: record.identity)
            #expect(record.swiftListAccepted, "list \(record.id)")
            let strings = try keys.map { String(decoding: try $0.protocolEncoded(), as: UTF8.self) }
            let projection = "[" + strings.joined(separator: ",") + "]"
            #expect(projection == record.listProtocolJSON)
            let original = try JSONValue(json: Data(record.listJSON.utf8))
            if original != .null { #expect(JSONValue.array(keys.map(\.jsonValue)) == original) }
            output["listAccepted"] = .boolean(true)
            output["listProtocolJSON"] = .string(projection)
        } catch { #expect(!record.swiftListAccepted, "list \(record.id): \(error)") }
        do {
            let key = try await directory.key(for: record.identity, verificationMethod: record.verificationMethod)
            #expect(record.swiftByIDAccepted, "by id \(record.id)")
            #expect(
                key.index == record.expectedIndex && Hex.encode(key.publicKey.serialized) == record.expectedPublicHex)
            output["byIDAccepted"] = .boolean(true)
            output["index"] = .number(JSONNumber(integer: .init(key.index)))
            output["publicHex"] = .string(Hex.encode(key.publicKey.serialized))
        } catch { #expect(!record.swiftByIDAccepted, "by id \(record.id): \(error)") }
        do {
            let key = try await directory.key(for: record.identity, publicKey: target)
            #expect(record.swiftByPublicAccepted, "by public \(record.id)")
            #expect(key.index == record.expectedPublicIndex && key.publicKey == target)
            output["byPublicAccepted"] = .boolean(true)
            output["publicIndex"] = .number(JSONNumber(integer: .init(key.index)))
        } catch { #expect(!record.swiftByPublicAccepted, "by public \(record.id): \(error)") }
        let requests = await backend.requests
        #expect(requests.count == 3)
        let unsigned = try requests.map { request in
            var normalized = request
            normalized.replaceSubrange(2..<6, with: [77, 0, 0, 0])
            let document = try TransactionDocument(serialized: normalized)
            #expect(document.witnessLayouts.isEmpty)
            let envelope = try #require(document.standard)
            let hex = Hex.encode(envelope.draft.unsignedBytes)
            #expect(hex == record.unsignedHex)
            return JSONValue.string(hex)
        }
        output["unsignedHex"] = .array(unsigned)
        outputs.append(.object(output))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_CREDENTIAL_KEYS_NATIVE"] {
        try JSONValue.array(outputs).encoded().write(to: URL(fileURLWithPath: path))
    }
}

@Test func credentialIssuerTrustMatchesGoWithObjectIdentityAndEmptyIdentityFixes() throws {
    let fixture = try CredentialKeyVectors.load()
    for record in fixture.trust {
        let issuer = try JSONValue(json: Data(record.issuerJSON.utf8))
        let credential = try VerifiableCredential(issuer: issuer)
        let claims = try CredentialJWTClaims(
            issuer: issuer.stringValue ?? issuer.objectValue?["id"]?.stringValue ?? "")
        let jwt = try CredentialJWT(header: CredentialJWTHeader(), payload: claims)
        do {
            try credential.validateIssuer(allowed: record.allowed ?? [])
            #expect(record.swiftAccepted, "JSON trust \(record.id)")
        } catch { #expect(!record.swiftAccepted, "JSON trust \(record.id): \(error)") }
        do {
            try jwt.validateIssuer(allowed: record.allowed ?? [])
            #expect(record.swiftAccepted, "JWT trust \(record.id)")
        } catch { #expect(!record.swiftAccepted, "JWT trust \(record.id): \(error)") }
    }
    let missing = try CredentialJWT()
    #expect(throws: CredentialValidationError.missingPayload) { try missing.validateIssuer(allowed: ["id"]) }
    let decomposed = try VerifiableCredential(issuer: .string("did:ont:e\u{301}"))
    #expect(throws: CredentialValidationError.untrustedIssuer) { try decomposed.validateIssuer(allowed: ["did:ont:é"]) }
}

private actor CredentialKeyStub: CredentialKeyResolver {
    let records: [CredentialVerificationKey]
    var cancelsBeforeReturn: Bool
    private(set) var requests = 0
    init(_ records: [CredentialVerificationKey], cancelsBeforeReturn: Bool = false) {
        self.records = records
        self.cancelsBeforeReturn = cancelsBeforeReturn
    }
    func publicKeys(for identity: String) -> [CredentialVerificationKey] {
        requests += 1
        if cancelsBeforeReturn { withUnsafeCurrentTask { $0?.cancel() } }
        return records
    }
}

@Test func credentialKeyDirectoryRejectsBoundsDuplicatesAndAmbiguousBindings() async throws {
    let key = try PrivateKey(rawRepresentation: Data(repeating: 0, count: 31) + Data([1])).publicKey
    let first = try CredentialVerificationKey(
        id: "did:ont:test#keys-2", type: "EcdsaSecp256r1VerificationKey2019", publicKeyHex: Hex.encode(key.serialized))
    let second = try CredentialVerificationKey(
        id: "did:ont:test#keys-5", type: first.type, publicKeyHex: first.publicKeyHex)
    let stub = CredentialKeyStub([first, second])
    let directory = try CredentialKeyDirectory(resolver: stub)
    await #expect(throws: CredentialKeyError.invalidIdentity) { try await directory.records(for: "") }
    await #expect(throws: CredentialKeyError.invalidIdentity) { try await directory.records(for: "did:ont:test#key") }
    #expect(await stub.requests == 0)
    await #expect(throws: CredentialKeyError.ambiguousPublicKey) {
        try await directory.key(for: "did:ont:test", publicKey: key)
    }
    #expect(try await directory.key(for: "did:ont:test", verificationMethod: first.id).index == 2)
    let limited = try CredentialKeyDirectory(resolver: stub, maximumKeys: 1)
    await #expect(throws: CredentialKeyError.limitExceeded) { try await limited.records(for: "did:ont:test") }
    let duplicate = try CredentialKeyDirectory(resolver: CredentialKeyStub([first, first]))
    await #expect(throws: CredentialKeyError.duplicateVerificationMethod) {
        try await duplicate.records(for: "did:ont:test")
    }
    let bytesLimited = try CredentialKeyDirectory(resolver: stub, limits: JSONLimits(maximumBytes: 1))
    await #expect(throws: JSONValueError.limitExceeded) { try await bytesLimited.records(for: "did:ont:test") }
}

@Test func credentialKeyDirectoryHonorsCancellationBeforeAndAfterResolver() async throws {
    let stub = CredentialKeyStub([])
    let directory = try CredentialKeyDirectory(resolver: stub)
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await directory.records(for: "did:ont:test")
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(await stub.requests == 0)
    let after = try CredentialKeyDirectory(resolver: CredentialKeyStub([], cancelsBeforeReturn: true))
    let afterTask = Task { try await after.records(for: "did:ont:test") }
    await #expect(throws: CancellationError.self) { try await afterTask.value }
}
