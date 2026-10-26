import Foundation
import OntCrypto
import OntCryptoExtra
import Testing

@Test func completeAccountDataAndFactoriesMatchGo() async throws {
    let context = CryptoContext(additionalProviders: [OpenSSLProvider()])
    var fixture = try AccountVectors.load()
    #expect(fixture.records.count == 19)
    try await fixture.verify(context: context, includeExtensions: true)
    let generated = try await GeneratedAccount.make(context: context, includeExtensions: true)
    #expect(generated.count == 11)
    let signatures = try await AccountVectors.signedRecords(context: context, group: "extra")
    if let path = ProcessInfo.processInfo.environment["ONT_ACCOUNT_EXTRA_SIGNATURES"] {
        try signatures.write(to: URL(fileURLWithPath: path), options: .atomic)
    }
    if let path = ProcessInfo.processInfo.environment["ONT_ACCOUNT_RECORDS"] {
        try JSONEncoder().encode(fixture).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
    if let path = ProcessInfo.processInfo.environment["ONT_GENERATED_ACCOUNTS"] {
        try JSONEncoder().encode(generated).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}
