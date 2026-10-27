import Foundation
import OntSDK
import Testing

private struct CredentialJWTVectors: Decodable {
    struct Model: Decodable {
        let id: String
        let kind: String
        let inputJSON: String
        let swiftAccepted: Bool
        let protocolJSON: String?
        let signingData: String?
        let compact: String?
    }
    struct Token: Decodable {
        let id: String
        let input: String
        let source: String
        let goAccepted: Bool
        let swiftAccepted: Bool
        let goNormalized: String?
        let losslessNormalized: String?
        let losslessSigningData: String?
        let losslessProtocolJSON: String?
        let goNumberPrecisionOrSpellingDifference: Bool
    }
    let goSDKRevision: String
    let models: [Model]
    let tokens: [Token]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "credential-jwt", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

private func jwtModel(_ kind: String, input: JSONValue) throws -> any CredentialJSONModel {
    switch kind {
    case "header": try CredentialJWTHeader(jsonValue: input)
    case "vc": try CredentialJWTVC(jsonValue: input)
    case "vp": try CredentialJWTVP(jsonValue: input)
    case "payload": try CredentialJWTClaims(jsonValue: input)
    case "jwt": try CredentialJWT(jsonValue: input)
    case "components": try CredentialJWTComponents(jsonValue: input)
    default: throw CredentialError.invalidModel
    }
}

@Test func credentialJWTModelsAndLegacyCompactEncodingMatchGoWithLosslessNumbers() throws {
    let fixture = try CredentialJWTVectors.load()
    #expect(fixture.goSDKRevision == OntBaseline.goSDKRevision)
    #expect(fixture.models.count == 67 && fixture.tokens.count == 21)
    #expect(fixture.tokens.filter { $0.source.hasPrefix("original commented TestVerifyStringJWT") }.count == 2)
    var models: [JSONValue] = []
    for record in fixture.models {
        var output: [String: JSONValue] = ["id": .string(record.id), "accepted": .boolean(false)]
        do {
            let original = try JSONValue(json: Data(record.inputJSON.utf8))
            let model = try jwtModel(record.kind, input: original)
            #expect(record.swiftAccepted, "JWT model \(record.id)")
            let bytes = try model.protocolEncoded(limits: nil)
            #expect(String(decoding: bytes, as: UTF8.self) == record.protocolJSON, "JWT bytes \(record.id)")
            #expect(try JSONValue(json: model.encoded()) == original)
            output["accepted"] = .boolean(true)
            output["protocolJSON"] = .string(String(decoding: bytes, as: UTF8.self))
            output["roundTripJSON"] = .string(String(decoding: try model.encoded(), as: UTF8.self))
            if let jwt = model as? CredentialJWT {
                let signing = String(decoding: try jwt.signingData(), as: UTF8.self)
                let compact = try jwt.compactEncoded()
                #expect(signing == record.signingData && compact == record.compact)
                output["signingData"] = .string(signing)
                output["compact"] = .string(compact)
            }
        } catch { #expect(!record.swiftAccepted, "JWT model \(record.id): \(error)") }
        models.append(.object(output))
    }
    var tokens: [JSONValue] = []
    for record in fixture.tokens {
        var output: [String: JSONValue] = ["id": .string(record.id), "accepted": .boolean(false)]
        do {
            let jwt = try CredentialJWT(compact: record.input)
            #expect(record.swiftAccepted, "JWT token \(record.id)")
            let normalized = try jwt.compactEncoded()
            let signing = String(decoding: try jwt.signingData(), as: UTF8.self)
            let projection = String(decoding: try jwt.protocolEncoded(), as: UTF8.self)
            #expect(normalized == record.losslessNormalized, "JWT compact \(record.id)")
            #expect(signing == record.losslessSigningData && projection == record.losslessProtocolJSON)
            #expect(try CredentialJWT(compact: normalized).protocolJSONValue == jwt.protocolJSONValue)
            if record.goNumberPrecisionOrSpellingDifference {
                #expect(normalized != record.goNormalized)
            } else {
                #expect(normalized == record.goNormalized)
            }
            output["accepted"] = .boolean(true)
            output["protocolJSON"] = .string(projection)
            output["signingData"] = .string(signing)
            output["compact"] = .string(normalized)
        } catch { #expect(!record.swiftAccepted, "JWT token \(record.id): \(error)") }
        tokens.append(.object(output))
    }
    #expect(fixture.tokens.filter(\.goNumberPrecisionOrSpellingDifference).count == 1)
    if let path = ProcessInfo.processInfo.environment["ONT_CREDENTIAL_JWT_RECORDS"] {
        try JSONValue.object(["models": .array(models), "tokens": .array(tokens)]).encoded().write(
            to: URL(fileURLWithPath: path))
    }
}

@Test func credentialJWTHeaderConstructionRequiresKnownProofTypeAndKeyID() throws {
    for (proofType, algorithm) in CredentialProtocol.jwtSignTypes {
        let header = try CredentialJWTHeader(proofType: proofType, verificationMethod: "did:ont:issuer#keys-2")
        #expect(header.algorithm == algorithm && header.type == "JWT" && header.keyID == "did:ont:issuer#keys-2")
    }
    #expect(throws: CredentialError.unsupportedAlgorithm("future")) {
        try CredentialJWTHeader(proofType: "future", verificationMethod: "key")
    }
    #expect(throws: CredentialError.invalidJWT) { try CredentialJWTHeader(proofType: "", verificationMethod: "key") }
    #expect(throws: CredentialError.invalidJWT) {
        try CredentialJWTHeader(proofType: "EcdsaSecp256r1VerificationKey2019", verificationMethod: "")
    }
}

@Test func credentialJWTNullValueModelsRemainNonNilWhenAttachedAndParsingDoesNotVerify() throws {
    let header = try CredentialJWTHeader(jsonValue: .null)
    let claims = try CredentialJWTClaims(jsonValue: .null)
    let jwt = try CredentialJWT(header: header, payload: claims, signatureText: "not a signature")
    #expect(jwt.header != nil && jwt.payload != nil)
    #expect(try jwt.compactEncoded() == "e30=.e30=.not a signature")
    let decoded = try CredentialJWT(compact: jwt.compactEncoded())
    #expect(decoded.header != nil && decoded.payload != nil)
    #expect(throws: (any Error).self) { try decoded.signatureBytes() }
    let request = try CredentialSigningRequest(proof: CredentialProof(jsonValue: .null))
    #expect(request.proof != nil)
    #expect(String(decoding: try request.signingData(), as: UTF8.self) == #"{"proof":{}}"#)
    let components = try CredentialJWTComponents(header: header, payload: claims, signature: Data([0, 255]))
    #expect(components.signature == Data([0, 255]))
    #expect(components.protocolJSONValue.objectValue?["Signature"] == .string("AP8="))
    let empty = try CredentialJWT()
    #expect(try empty.compactEncoded() == "bnVsbA==.bnVsbA==.")
    let paddedNull = try CredentialJWT(compact: empty.compactEncoded())
    #expect(try paddedNull.compactEncoded() == "e30=.e30=.")
}

@Test func credentialJWTCompactAndBase64ResourceLimitsAreChecked() throws {
    let jwt = try CredentialJWT(header: CredentialJWTHeader(), payload: CredentialJWTClaims())
    #expect(try jwt.signingData(limits: JSONLimits(maximumBytes: 9)).count == 9)
    #expect(throws: JSONValueError.limitExceeded) { try jwt.compactEncoded(limits: JSONLimits(maximumBytes: 9)) }
    #expect(try jwt.compactEncoded(limits: JSONLimits(maximumBytes: 10)) == "e30=.e30=.")
    #expect(throws: JSONValueError.limitExceeded) {
        try CredentialJWT(compact: "e30=.e30=.", limits: JSONLimits(maximumBytes: 9))
    }
    #expect(throws: (any Error).self) { try CredentialJWT(compact: "e30.e30=.") }
    let signature = try CredentialJWT(signatureText: "AA==")
    #expect(try signature.signatureBytes() == Data([0]))
    #expect(throws: EncodingError.limitExceeded) { try signature.signatureBytes(maximumCharacters: 3) }
    #expect(throws: JSONValueError.limitExceeded) {
        try signature.compactEncoded(limits: JSONLimits(maximumBytes: 64, maximumStringBytes: 1))
    }
}
