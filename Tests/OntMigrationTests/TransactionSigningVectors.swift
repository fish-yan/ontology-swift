import Foundation
import OntClient
import OntCore
import OntCrypto
import Testing

struct TransactionSigningVectors: Decodable {
    struct Key: Decodable {
        let id: String
        let native: Bool
        let serializedPrivateHex: String
        let serializedPublicHex: String
    }
    struct Signer: Decodable {
        let keyID: String
        let scheme: UInt8
    }
    struct Group: Decodable {
        let keys: [String]
        let threshold: Int
        let signers: [Signer]
    }
    struct Record: Decodable {
        let id: String
        let native: Bool
        let chainID: UInt32
        let policy: String
        let groups: [Group]
        let unsignedHex: String
        let transactionHex: String
        let hashHex: String
        let signingHashHex: String
        let goValid: Bool
        let swiftValid: Bool
        let partial: Bool
    }
    struct OutputRecord: Encodable {
        let id: String
        let decodedHex: String
        let signedHex: String
    }
    struct Output: Encodable {
        let group: String
        let records: [OutputRecord]
    }
    let goSDKRevision: String
    let source: String
    let keys: [Key]
    let records: [Record]

    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "transaction-signing", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    func verify(context: CryptoContext, group: String) async throws {
        #expect(records.count == 169 && keys.count == 25)
        #expect(goSDKRevision == "7be3a87f67896f1f18a0c404107896d244d00f4a")
        var privateKeys: [String: PrivateKey] = [:]
        for key in keys where key.native || group == "extra" {
            let imported = try PrivateKey(serialized: Hex.decode(key.serializedPrivateHex), context: context)
            #expect(Hex.encode(imported.publicKey.serialized) == key.serializedPublicHex)
            privateKeys[key.id] = imported
        }
        var outputs: [OutputRecord] = []
        for vector in records where vector.native == (group == "native") {
            let domain = try #require(TransactionSigningDomain(rawValue: vector.chainID))
            let policy: ExtraSignerPolicy = vector.policy == "legacy" ? .legacy : .declared
            let raw = try Hex.decode(vector.transactionHex)
            if vector.partial {
                let partial = try PartiallySignedTransaction(
                    serialized: raw, domain: domain, policy: policy, context: context)
                #expect(throws: TransactionError.insufficientSignatures(required: 2, actual: 1)) {
                    try partial.finalized()
                }
                #expect(partial.envelope.serialized == raw && !vector.goValid)
                continue
            }
            if !vector.swiftValid {
                #expect(vector.goValid)
                #expect(throws: (any Error).self) {
                    try SignedTransaction(serialized: raw, domain: domain, policy: policy, context: context)
                }
                continue
            }
            let parsed = try SignedTransaction(serialized: raw, domain: domain, policy: policy, context: context)
            #expect(parsed.serialized == raw)
            #expect(parsed.hash.hex == vector.hashHex)
            #expect(Hex.encode(parsed.draft.unsignedBytes) == vector.unsignedHex)
            #expect(
                try Hex.encode(parsed.draft.signingHash(chainID: domain.rawValue).wireBytes) == vector.signingHashHex)
            #expect(parsed.witnesses.count == vector.groups.count)
            var pending = try PartiallySignedTransaction(draft: parsed.draft, domain: domain, policy: policy)
            var singleSigners: [Account] = []
            for description in vector.groups {
                let publicKeys = try description.keys.map { try #require(privateKeys[$0]).publicKey }
                let verification =
                    try publicKeys.count == 1
                    ? VerificationProgram(publicKey: publicKeys[0])
                    : VerificationProgram(publicKeys: publicKeys, threshold: description.threshold)
                for signer in description.signers {
                    let key = try #require(privateKeys[signer.keyID])
                    let scheme = try #require(SignatureScheme(rawValue: signer.scheme))
                    let account = try Account(privateKey: key, scheme: scheme)
                    pending = try await pending.addingSignature(using: account, for: verification)
                    if publicKeys.count == 1 { singleSigners.append(account) }
                }
            }
            var signed = try pending.finalized()
            if vector.groups.allSatisfy({ $0.keys.count == 1 }), policy == .declared {
                var signers: [any TransactionSigner] = singleSigners
                if singleSigners.count > 1 { signers.append(singleSigners[0]) }
                signed = try await parsed.draft.signAll(using: signers, domain: domain, policy: policy)
            }
            #expect(signed.hash == parsed.hash)
            #expect(
                try SignedTransaction(serialized: signed.serialized, domain: domain, policy: policy, context: context)
                    == signed)
            outputs.append(
                OutputRecord(
                    id: vector.id, decodedHex: Hex.encode(parsed.serialized), signedHex: Hex.encode(signed.serialized)))
        }
        #expect(outputs.count == (group == "native" ? 106 : 60))
        if let path = ProcessInfo.processInfo.environment[
            group == "native" ? "ONT_TRANSACTION_SIGNATURES_NATIVE" : "ONT_TRANSACTION_SIGNATURES_EXTRA"]
        {
            try JSONEncoder().encode(Output(group: group, records: outputs)).write(
                to: URL(fileURLWithPath: path), options: .atomic)
        }
    }
}
