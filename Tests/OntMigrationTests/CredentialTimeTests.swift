import Foundation
import OntSDK
import Testing

@testable import OntCredentials

private struct CredentialTimeVectors: Decodable {
    struct Parsed: Decodable {
        let input: String
        let accepted: Bool
        let seconds: Int64
    }
    struct Policy: Decodable {
        let id: String
        let kind: String
        let now: Int64
        let expirationDate: String?
        let issuanceDate: String?
        let expiration: Int64
        let notBefore: Int64
        let issuedAt: Int64
        let expirationAccepted: Bool
        let issuanceAccepted: Bool
    }
    let goSDKRevision: String
    let parsed: [Parsed]
    let policy: [Policy]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "credential-time", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

@Test func credentialTimeDateParsingAndFixedClockPoliciesMatchGo() throws {
    let fixture = try CredentialTimeVectors.load()
    #expect(fixture.goSDKRevision == OntBaseline.goSDKRevision)
    #expect(fixture.parsed.count == 101 && fixture.policy.count == 771)
    var parsed: [JSONValue] = []
    for record in fixture.parsed {
        var accepted = false
        var seconds: Int64 = 0
        do {
            seconds = try CredentialUTCDate.parse(record.input)
            accepted = true
        } catch {
            #expect(error as? CredentialValidationError == .invalidTimestamp(record.input))
        }
        #expect(accepted == record.accepted && seconds == record.seconds, "UTC: \(record.input)")
        parsed.append(
            .object([
                "input": .string(record.input), "accepted": .boolean(accepted),
                "seconds": .number(JSONNumber(integer: .init(seconds))),
            ]))
    }
    var policies: [JSONValue] = []
    for record in fixture.policy {
        let expiration: () throws -> Void
        let issuance: () throws -> Void
        switch record.kind {
        case "json":
            let credential = try VerifiableCredential(
                issuanceDate: record.issuanceDate ?? "", expirationDate: record.expirationDate ?? "")
            expiration = { try credential.validateExpiration(at: record.now) }
            issuance = { try credential.validateIssuance(at: record.now) }
        case "jwt":
            let claims = try CredentialJWTClaims(
                expiration: record.expiration, notBefore: record.notBefore, issuedAt: record.issuedAt)
            let jwt = try CredentialJWT(header: CredentialJWTHeader(), payload: claims)
            expiration = { try jwt.validateExpiration(at: record.now) }
            issuance = { try jwt.validateIssuance(at: record.now) }
        default: throw CredentialError.invalidModel
        }
        let expirationAccepted = Result(catching: expiration).isSuccess
        let issuanceAccepted = Result(catching: issuance).isSuccess
        #expect(expirationAccepted == record.expirationAccepted, "expiration \(record.id)")
        #expect(issuanceAccepted == record.issuanceAccepted, "issuance \(record.id)")
        policies.append(
            .object([
                "id": .string(record.id), "expirationAccepted": .boolean(expirationAccepted),
                "issuanceAccepted": .boolean(issuanceAccepted),
            ]))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_CREDENTIAL_TIME_RECORDS"] {
        try JSONValue.object(["parsed": .array(parsed), "policy": .array(policies)]).encoded().write(
            to: URL(fileURLWithPath: path))
    }
}

@Test func credentialTimeEqualityZeroAndErrorsRemainExplicit() throws {
    let credential = try VerifiableCredential(
        issuanceDate: "1969-12-31T23:59:59.9Z", expirationDate: "1970-01-01T00:00:00,1Z")
    try credential.validateIssuance(at: -1)
    try credential.validateExpiration(at: 0)
    #expect(throws: CredentialValidationError.notYetValid) { try credential.validateIssuance(at: -2) }
    #expect(throws: CredentialValidationError.expired) { try credential.validateExpiration(at: 1) }
    let empty = try VerifiableCredential()
    try empty.validateExpiration(at: .max)
    #expect(throws: CredentialValidationError.invalidTimestamp("")) { try empty.validateIssuance(at: 0) }
    let zeroClaims = try CredentialJWTClaims()
    try zeroClaims.validateExpiration(at: .max)
    try zeroClaims.validateIssuance(at: .min)
    let claims = try CredentialJWTClaims(expiration: .max, notBefore: .min, issuedAt: 1)
    try claims.validateExpiration(at: .max)
    try claims.validateIssuance(at: 1)
    #expect(throws: CredentialValidationError.notYetValid) { try claims.validateIssuance(at: 0) }
    let missing = try CredentialJWT()
    #expect(throws: CredentialValidationError.missingPayload) { try missing.validateExpiration(at: 0) }
    #expect(throws: CredentialValidationError.missingPayload) { try missing.validateIssuance(at: 0) }
    let original = credential.jsonValue
    try credential.validateExpiration(at: 0)
    #expect(credential.jsonValue == original)
}

extension Result where Success == Void {
    fileprivate var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }
}
