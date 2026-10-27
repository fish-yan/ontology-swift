import Foundation
import OntSDK
import Testing

private struct CredentialModelVectors: Decodable {
    struct Record: Decodable {
        let id: String
        let kind: String
        let inputJSON: String
        let goAccepted: Bool
        let swiftAccepted: Bool
        let protocolJSON: String?
        let signingJSON: String?
        let goSigningAccepted: Bool
        let goSigningPanicked: Bool
        let perProofSigningJSON: [String]?
        let source: String
    }
    let goSDKRevision: String
    let records: [Record]
    static func data() throws -> Data {
        let url = try #require(
            Bundle.module.url(forResource: "credential-models", withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }
    static func load() throws -> Self { try JSONDecoder().decode(Self.self, from: data()) }
}

private func credentialModel(_ kind: String, input: JSONValue) throws -> any CredentialJSONModel {
    switch kind {
    case "status": try CredentialStatus(jsonValue: input)
    case "proof": try CredentialProof(jsonValue: input)
    case "request": try CredentialSigningRequest(jsonValue: input)
    case "credential": try VerifiableCredential(jsonValue: input)
    case "presentation": try VerifiablePresentation(jsonValue: input)
    case "key": try CredentialVerificationKey(jsonValue: input)
    case "identity": try CredentialIdentity(jsonValue: input)
    default: throw CredentialError.invalidModel
    }
}

@Test func credentialModelEncodingsAndSigningPreimagesMatchGoWithoutMutation() throws {
    let fixture = try CredentialModelVectors.load()
    #expect(fixture.goSDKRevision == OntBaseline.goSDKRevision)
    #expect(fixture.records.count == 105)
    #expect(fixture.records.filter { $0.source.hasPrefix("original commented TestVerifyJSONCred") }.count == 2)
    #expect(fixture.records.filter(\.goSigningPanicked).count > 0)
    var outputs: [JSONValue] = []
    for record in fixture.records {
        var output: [String: JSONValue] = [
            "id": .string(record.id), "accepted": .boolean(false), "signingAccepted": .boolean(false),
        ]
        do {
            let original = try JSONValue(json: Data(record.inputJSON.utf8))
            let model = try credentialModel(record.kind, input: original)
            #expect(record.swiftAccepted, "\(record.id): \(record.kind)")
            let bytes = try model.protocolEncoded(limits: nil)
            let text = String(decoding: bytes, as: UTF8.self)
            #expect(text == record.protocolJSON, "Go bytes \(record.id)")
            #expect(try model.protocolJSONValue == JSONValue(json: bytes))
            #expect(try JSONValue(json: model.encoded()) == original)
            output["accepted"] = .boolean(true)
            output["protocolJSON"] = .string(text)
            output["roundTripJSON"] = .string(String(decoding: try model.encoded(), as: UTF8.self))
            let signing: Data?
            do {
                switch model {
                case let value as CredentialSigningRequest: signing = try value.signingData()
                case let value as VerifiableCredential: signing = try value.signingData()
                case let value as VerifiablePresentation: signing = try value.signingData()
                default: signing = nil
                }
                if let signing {
                    #expect(record.goSigningAccepted, "signing accepted \(record.id)")
                    let text = String(decoding: signing, as: UTF8.self)
                    #expect(text == record.signingJSON, "signing bytes \(record.id)")
                    output["signingAccepted"] = .boolean(true)
                    output["signingJSON"] = .string(text)
                } else {
                    #expect(!record.goSigningAccepted)
                }
            } catch { #expect(!record.goSigningAccepted, "signing \(record.id): \(error)") }
            if let presentation = model as? VerifiablePresentation {
                var perProof: [String] = []
                for index in presentation.proofs.indices where presentation.proofs[index] != nil {
                    perProof.append(String(decoding: try presentation.signingData(forProofAt: index), as: UTF8.self))
                }
                #expect(perProof == record.perProofSigningJSON ?? [], "per proof \(record.id)")
                if !perProof.isEmpty { output["perProofSigningJSON"] = .array(perProof.map(JSONValue.string)) }
            }
            #expect(try JSONValue(json: model.encoded()) == original, "input unchanged \(record.id)")
        } catch { #expect(!record.swiftAccepted, "\(record.id): \(error)") }
        outputs.append(.object(output))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_CREDENTIAL_MODEL_RECORDS"] {
        try JSONValue.array(outputs).encoded().write(to: URL(fileURLWithPath: path))
    }
}

@Test func credentialConstantsAndSignatureTypeMapsMatchPinnedGo() throws {
    let value = try JSONValue(json: CredentialModelVectors.data())
    let expected = try #require(value.objectValue?["constants"]?.objectValue)
    let actual: [String: JSONValue] = [
        "CREDENTIAL_STATUS_TYPE": .string(CredentialStatusType.attestContract.rawValue),
        "PROOF_PURPOSE": .string(CredentialProofPurpose.assertionMethod.rawValue),
        "UUID_PREFIX": .string(CredentialProtocol.uuidPrefix),
        "DefaultContext": .array(CredentialProtocol.defaultContexts.map(JSONValue.string)),
        "DefaultCredentialType": .array(CredentialProtocol.defaultCredentialTypes.map(JSONValue.string)),
        "DefaultPresentationType": .array(CredentialProtocol.defaultPresentationTypes.map(JSONValue.string)),
        "HEADER_TYPE": .string(CredentialProtocol.jwtHeaderType),
        "JWTSignType": .object(CredentialProtocol.jwtSignTypes.mapValues(JSONValue.string)),
        "JsonSignType": .object(CredentialProtocol.jsonSignTypes.mapValues(JSONValue.string)),
    ]
    #expect(actual == expected)
    #expect(CredentialStatusType(rawValue: "future").rawValue == "future")
    #expect(CredentialProofPurpose(rawValue: "future").rawValue == "future")
}

@Test func credentialTypedConstructionRetainsInterfaceZeroValuesAndSignatureFields() throws {
    let proof = try CredentialProof(
        signatureType: "EcdsaSecp256r1VerificationKey2019", domain: .string(""), purpose: .assertionMethod,
        signatureHex: "ab", jws: "AA==")
    #expect(proof.protocolJSONValue.objectValue?["domain"] == .string(""))
    let value = try VerifiableCredential(
        id: "fixed", issuer: .string("did:ont:issuer"), subject: .boolean(false), proof: proof)
    let before = try value.encoded()
    let preimage = try JSONValue(json: value.signingData())
    #expect(preimage.objectValue?["credentialSubject"] == .boolean(false))
    #expect(preimage.objectValue?["proof"]?.objectValue?["hex"] == nil)
    #expect(preimage.objectValue?["proof"]?.objectValue?["jws"] == .string("AA=="))
    #expect(try value.encoded() == before)
    #expect(
        try CredentialStatus(id: "a", type: .attestContract).protocolJSONValue.objectValue?["type"]
            == .string("AttestContract"))
    #expect(try CredentialSigningRequest(proof: proof).signingData().isEmpty == false)
    #expect(try CredentialVerificationKey(id: "i", type: "t", publicKeyHex: "p").id == "i")
    #expect(try CredentialIdentity(id: "did:ont:issuer").id == "did:ont:issuer")
}

@Test func credentialSigningRejectsMissingProofAndEncoderAppliesResourceBounds() throws {
    #expect(throws: CredentialError.missingProof) { try CredentialSigningRequest().signingData() }
    #expect(throws: CredentialError.missingProof) { try VerifiableCredential().signingData() }
    #expect(throws: CredentialError.missingProof) { try VerifiablePresentation(proofs: [nil]).signingData() }
    #expect(throws: CredentialError.invalidProofIndex) { try VerifiablePresentation().signingData(forProofAt: -1) }
    #expect(throws: CredentialError.invalidProofIndex) { try VerifiablePresentation().signingData(forProofAt: 0) }
    let proof = try CredentialProof(domain: .array([.object(["x": .string("<>&")])]))
    for limits in [
        try JSONLimits(maximumBytes: 1), try JSONLimits(maximumDepth: 1), try JSONLimits(maximumValues: 1),
        try JSONLimits(maximumStringBytes: 1),
    ] {
        #expect(throws: JSONValueError.limitExceeded) { try proof.protocolEncoded(limits: limits) }
    }
}
