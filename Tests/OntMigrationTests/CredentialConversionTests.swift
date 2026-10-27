import Foundation
import OntSDK
import Testing

@testable import OntCredentials

private struct CredentialConversionVectors: Decodable {
    struct Record: Decodable {
        let id: String
        let kind: String
        let input: String
        let proof: String?
        let source: String
        let goAccepted: Bool
        let goPanicked: Bool
        let goMutatedInput: Bool
        let goOutput: String?
        let swiftAccepted: Bool
        let expected: String?
        let correctedDifference: Bool
    }
    struct Date: Decodable {
        let seconds: Int64
        let go: String
        let swiftAccepted: Bool
    }
    let goSDKRevision: String
    let records: [Record]
    let dates: [Date]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "credential-conversion", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

@Test func credentialConversionMatchesPinnedGoAndDocumentedIdentityCorrections() throws {
    let fixture = try CredentialConversionVectors.load()
    #expect(fixture.goSDKRevision == OntBaseline.goSDKRevision)
    #expect(fixture.records.count == 95 && fixture.dates.count == 83)
    #expect(fixture.records.filter { $0.source.hasPrefix("original commented") }.count == 4)
    #expect(fixture.records.contains { $0.goPanicked })
    #expect(fixture.records.contains { $0.goMutatedInput })
    #expect(fixture.records.filter(\.correctedDifference).count == 30)
    var records: [JSONValue] = []
    for record in fixture.records {
        var result: [String: JSONValue] = ["id": .string(record.id), "accepted": .boolean(false)]
        do {
            let output: String
            switch record.kind {
            case "jsonVC":
                let credential = try VerifiableCredential(json: Data(record.input.utf8))
                let original = credential.jsonValue
                output = try credential.convertedToJWT().compactEncoded()
                #expect(credential.jsonValue == original)
            case "jsonVP":
                let presentation = try VerifiablePresentation(json: Data(record.input.utf8))
                let proof = try CredentialProof(json: Data((record.proof ?? "null").utf8))
                let original = presentation.jsonValue
                let originalProof = proof.jsonValue
                output = try presentation.convertedToJWT(using: proof).compactEncoded()
                #expect(presentation.jsonValue == original && proof.jsonValue == originalProof)
            case "jwtVC":
                let jwt = try CredentialJWT(compact: record.input)
                let original = jwt.jsonValue
                output = String(decoding: try jwt.convertedToJSONCredential().protocolEncoded(), as: UTF8.self)
                #expect(jwt.jsonValue == original)
            case "jwtVP":
                let jwt = try CredentialJWT(compact: record.input)
                let original = jwt.jsonValue
                output = String(decoding: try jwt.convertedToJSONPresentation().protocolEncoded(), as: UTF8.self)
                #expect(jwt.jsonValue == original)
            default: throw CredentialError.invalidModel
            }
            #expect(record.swiftAccepted, "accepted \(record.id)")
            #expect(output == record.expected, "conversion \(record.id): \(record.source)")
            if !record.correctedDifference { #expect(record.goAccepted && output == record.goOutput) }
            result["accepted"] = .boolean(true)
            result["output"] = .string(output)
        } catch { #expect(!record.swiftAccepted, "conversion \(record.id): \(error)") }
        records.append(.object(result))
    }
    var dates: [JSONValue] = []
    for record in fixture.dates {
        var result: [String: JSONValue] = [
            "seconds": .number(JSONNumber(integer: .init(record.seconds))), "accepted": .boolean(false),
        ]
        do {
            let formatted = try CredentialUTCDate.format(record.seconds)
            #expect(record.swiftAccepted && formatted == record.go)
            #expect(try CredentialUTCDate.parse(formatted) == record.seconds)
            result["accepted"] = .boolean(true)
            result["output"] = .string(formatted)
        } catch { #expect(!record.swiftAccepted) }
        dates.append(.object(result))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_CREDENTIAL_CONVERSION_RECORDS"] {
        try JSONValue.object(["records": .array(records), "dates": .array(dates)]).encoded().write(
            to: URL(fileURLWithPath: path))
    }
}

@Test func credentialConversionRetainsIdentifiersNumbersProofExtensionsAndOriginalValues() throws {
    let proof = try CredentialProof(
        jsonValue: .object([
            "TYPE": .string("EcdsaSecp256r1VerificationKey2019"), "VerificationMethod": .string("did:ont:i#keys-2"),
            "jws": .string("AQ=="), "hex": .string("02"), "futureProof": .boolean(true),
        ]))
    let subject = try JSONValue(json: Data(#"{"id":"did:ont:s","n":9007199254740993}"#.utf8))
    let credential = try VerifiableCredential(
        contexts: CredentialProtocol.defaultContexts, id: "id", types: CredentialProtocol.defaultCredentialTypes,
        issuer: .object(["id": .string("did:ont:i"), "name": .string("Issuer")]),
        issuanceDate: "2024-02-29T1:00:00,123Z", subject: subject, proof: proof)
    let original = try credential.encoded()
    let jwt = try credential.convertedToJWT()
    let claims = try #require(jwt.payload)
    #expect(claims.issuer == "did:ont:i" && claims.subject == "did:ont:s" && claims.expiration == 0)
    #expect(claims.credential?.proof?.signatureType == "" && claims.credential?.proof?.verificationMethod == "")
    #expect(claims.credential?.proof?.jsonValue.objectValue?["futureProof"] == .boolean(true))
    let restored = try jwt.convertedToJSONCredential()
    #expect(restored.issuer == credential.issuer && restored.subject == subject)
    #expect(restored.issuanceDate == "2024-02-29T01:00:00Z")
    #expect(restored.expirationDate == "1970-01-01T00:00:00Z")
    #expect(restored.proof?.jsonValue.objectValue?["futureProof"] == .boolean(true))
    #expect(restored.proof?.jws == "AQ==" && restored.proof?.signatureHex == "02")
    #expect(try credential.encoded() == original)
    #expect(proof.signatureType == "EcdsaSecp256r1VerificationKey2019")
}

@Test func credentialConversionPresentationSelectsOneProofAndPreservesAudienceAndNonce() throws {
    let first = try CredentialProof(
        signatureType: "Ed25519VerificationKey2018", challenge: "nonce", domain: .boolean(false),
        verificationMethod: "did:ont:holder#keys-3", jws: "AQ==")
    let second = try CredentialProof(signatureType: "other", jws: "other")
    let presentation = try VerifiablePresentation(
        contexts: CredentialProtocol.defaultContexts, id: "vp", types: CredentialProtocol.defaultPresentationTypes,
        holder: .object(["id": .string("did:ont:holder"), "name": .string("Holder")]), proofs: [first, second])
    let jwt = try presentation.convertedToJWT(using: first)
    #expect(jwt.payload?.audience == .boolean(false) && jwt.payload?.nonce == "nonce")
    let restored = try jwt.convertedToJSONPresentation()
    #expect(restored.holder == presentation.holder && restored.types == presentation.types)
    #expect(restored.proofs.count == 1 && restored.proofs.first??.challenge == "nonce")
    #expect(restored.proofs.first??.domain == .boolean(false))
    #expect(presentation.proofs.count == 2 && presentation.proofs[1] == second)
}

@Test func credentialConversionRejectsMissingProofUnknownAlgorithmsAndExcessResources() throws {
    let empty = try VerifiableCredential()
    #expect(throws: CredentialError.missingProof) { try empty.convertedToJWT() }
    let missingJWT = try CredentialJWT()
    #expect(throws: CredentialError.invalidJWT) { try missingJWT.convertedToJSONCredential() }
    let header = try CredentialJWTHeader(algorithm: "unknown", keyID: "key", type: "JWT")
    let claims = try CredentialJWTClaims(credential: CredentialJWTVC(proof: CredentialProof()))
    let unknown = try CredentialJWT(header: header, payload: claims)
    #expect(throws: CredentialError.unsupportedAlgorithm("unknown")) { try unknown.convertedToJSONCredential() }
    let valid = try CredentialProof(
        signatureType: "EcdsaSecp256r1VerificationKey2019", verificationMethod: "key", jws: "AQ==")
    let credential = try VerifiableCredential(issuanceDate: "1970-01-01T00:00:00Z", proof: valid)
    #expect(throws: JSONValueError.limitExceeded) { try credential.convertedToJWT(limits: JSONLimits(maximumBytes: 1)) }
    let presentation = try VerifiablePresentation(credentials: [nil])
    #expect(throws: CredentialError.invalidModel) { try presentation.convertedToJWT(using: valid) }
}
