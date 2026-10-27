import Foundation
import OntClient
import OntCore
import OntCredentials
import OntCrypto
import Testing

struct CredentialSigningVectors: Decodable {
    struct Key: Decodable {
        let id: String
        let serializedPrivateHex: String
        let publicHex: String
        let serializedPublicHex: String
        let type: String
    }
    struct Record: Decodable {
        let id: String
        let keyID: String
        let scheme: UInt8
        let group: String
        let kind: String
        let original: String
        let now: Int64
        let identifier: String
        let replay: Bool
        let creationMessages: [String]?
        let swiftVerified: Bool
    }
    let goSDKRevision: String
    let identity: String
    let holder: String
    let contract: String
    let subjectJSON: String
    let keys: [Key]
    let records: [Record]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "credential-signing", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

struct FixedCredentialClock: CredentialClock {
    let seconds: Int64
    func unixSeconds() -> Int64 { seconds }
}

struct FixedCredentialIdentifier: CredentialIdentifierGenerator {
    let value: String
    func nextID() -> String { value }
}

struct SigningCredentialKeys: CredentialKeyResolver {
    let key: CredentialSigningVectors.Key
    let identities: [String]
    func publicKeys(for identity: String) throws -> [CredentialVerificationKey] {
        guard identities.contains(where: { $0.utf8.elementsEqual(identity.utf8) }) else { return [] }
        return try [CredentialVerificationKey(id: identity + "#keys-5", type: key.type, publicKeyHex: key.publicHex)]
    }
}

struct CredentialUnusedNode: NodeQueryClient {
    func query(_ query: NodeQuery) throws -> JSONValue { throw NodeClientError.invalidResult }
    func submit(serializedTransaction: Data, preExecute: Bool) throws -> JSONValue {
        Issue.record("Credential signing must not submit a transaction when an explicit directory is provided")
        throw NodeClientError.invalidResult
    }
}

actor OpaqueCredentialSigner: TransactionSigner {
    let publicKey: PublicKey
    let scheme: SignatureScheme
    private let privateKey: PrivateKey
    private(set) var messages: [Data] = []
    init(privateKey: PrivateKey, scheme: SignatureScheme) {
        self.privateKey = privateKey
        publicKey = privateKey.publicKey
        self.scheme = scheme
    }
    func sign(_ input: SigningInput) throws -> Signature {
        guard case .message(let message) = input else { throw CryptoError.invalidDigest }
        messages.append(message)
        return try privateKey.sign(input, scheme: scheme)
    }
}

func verifyCredentialSigningCorpus(group: String, context: CryptoContext, environment: String) async throws {
    let fixture = try CredentialSigningVectors.load()
    #expect(fixture.goSDKRevision == "7be3a87f67896f1f18a0c404107896d244d00f4a")
    #expect(fixture.keys.count == 7 && fixture.records.count == 286)
    let records = fixture.records.filter { $0.group == group }
    #expect(records.count == (group == "native" ? 171 : 115))
    let subject = try JSONValue(json: Data(fixture.subjectJSON.utf8))
    let options = CredentialIssuanceOptions(
        contexts: ["context1", "context2"], types: ["RelationshipCredential"], expiration: 253_402_300_799,
        challenge: "challenge", domain: .string("ontology.example"))
    var outputs: [JSONValue] = []
    for record in records {
        let vector = try #require(fixture.keys.first { $0.id == record.keyID })
        let privateKey = try PrivateKey(serialized: Hex.decode(vector.serializedPrivateHex), context: context)
        let scheme = try #require(SignatureScheme(rawValue: record.scheme))
        let signer = OpaqueCredentialSigner(privateKey: privateKey, scheme: scheme)
        let directory = try CredentialKeyDirectory(
            resolver: SigningCredentialKeys(key: vector, identities: [fixture.identity, fixture.holder]),
            context: context)
        let service = try CredentialService(
            node: NodeClient(backend: CredentialUnusedNode()), recordContract: Address(hex: fixture.contract),
            keys: directory, clock: FixedCredentialClock(seconds: record.now),
            identifiers: FixedCredentialIdentifier(value: record.identifier))
        var output: [String: JSONValue] = ["id": .string(record.id), "verified": .boolean(false)]
        do {
            let receipts: [CredentialSignatureVerification]
            switch record.kind {
            case "request":
                receipts = try await [
                    service.verifySigningRequest(CredentialSigningRequest(json: Data(record.original.utf8)))
                ]
            case "vc":
                receipts = try await [
                    service.verifyIssuerSignature(VerifiableCredential(json: Data(record.original.utf8)))
                ]
            case "vp":
                let vp = try VerifiablePresentation(json: Data(record.original.utf8))
                var values: [CredentialSignatureVerification] = []
                for index in vp.proofs.indices {
                    values.append(try await service.verifyPresentationProof(vp, at: index))
                }
                receipts = values
            case "jwtVC", "jwtVP":
                receipts = try await [service.verifyJWTSignature(CredentialJWT(compact: record.original))]
            default: throw CredentialError.invalidModel
            }
            #expect(record.swiftVerified, "Go signature \(record.id)")
            for receipt in receipts {
                #expect(receipt.keyIndex == 5 && receipt.signatureScheme == scheme)
                #expect(receipt.verificationMethod == receipt.identity + "#keys-5")
                #expect(receipt.authenticatedJSON.objectValue != nil)
            }
            output["verified"] = .boolean(true)
        } catch { #expect(!record.swiftVerified, "Go signature \(record.id): \(error)") }
        if record.replay {
            let created: String
            switch record.kind {
            case "request":
                let request = try await service.createSigningRequest(
                    subject: subject, identity: fixture.identity, signer: signer)
                _ = try await service.verifySigningRequest(request)
                created = String(decoding: try request.protocolEncoded(), as: UTF8.self)
            case "vc":
                let credential = try await service.createCredential(
                    subject: subject, issuer: .string(fixture.identity), signer: signer, options: options)
                _ = try await service.verifyIssuerSignature(credential)
                created = String(decoding: try credential.protocolEncoded(), as: UTF8.self)
            case "vp":
                let vp = try await service.createPresentation(
                    credentials: [], holder: .string(fixture.holder),
                    signers: [
                        .init(
                            identity: fixture.identity, signer: signer, challenge: "first", domain: .string("domain-1")),
                        .init(identity: fixture.holder, signer: signer, challenge: "second", domain: .boolean(false)),
                    ],
                    contexts: ["context1", "context2"], types: ["RelationshipPresentation"])
                for index in vp.proofs.indices { _ = try await service.verifyPresentationProof(vp, at: index) }
                created = String(decoding: try vp.protocolEncoded(), as: UTF8.self)
            case "jwtVC":
                let jwt = try await service.createJWTCredential(
                    subject: subject, issuer: .string(fixture.identity), signer: signer, options: options)
                _ = try await service.verifyJWTSignature(jwt)
                created = try jwt.compactEncoded()
            case "jwtVP":
                let jwt = try await service.createJWTPresentation(
                    credentials: [], holder: .string(fixture.holder), signer: signer,
                    contexts: ["context1", "context2"],
                    types: ["RelationshipPresentation"], nonce: "nonce",
                    audience: .array([.string("aud-1"), .boolean(false)]))
                _ = try await service.verifyJWTSignature(jwt)
                created = try jwt.compactEncoded()
            default: throw CredentialError.invalidModel
            }
            let messages = await signer.messages
            #expect(
                messages.map { String(decoding: $0, as: UTF8.self) } == record.creationMessages,
                "creation preimages \(record.id)")
            output["output"] = .string(created)
        }
        outputs.append(.object(output))
    }
    if let path = ProcessInfo.processInfo.environment[environment] {
        try JSONValue.array(outputs).encoded().write(to: URL(fileURLWithPath: path))
    }
}
