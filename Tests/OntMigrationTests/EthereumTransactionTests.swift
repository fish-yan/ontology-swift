import BigInt
import Foundation
import OntClient
import OntCore
import OntCrypto
import Testing

private struct EthereumVectors: Decodable {
    struct Domain: Codable, Equatable {
        let chainID: UInt32
        let hashWireHex: String
    }
    struct Metadata: Codable, Equatable {
        let nonce: UInt32
        let gasPrice: UInt64
        let gasPriceWei: String
        let gasLimit: UInt64
        let destinationWireHex: String
        let amount: String
        let callDataHex: String
        let chainID: String
        let replayProtected: Bool
        let senderWireHex: String
        let publicKeyHex: String
        let hashHex: String
        let hashWireHex: String
        let signatureDigestWireHex: String
        let ontologySigningHashWireHex: String
        let domains: [Domain]
        init(_ tx: LegacyEthereumTransaction) throws {
            nonce = tx.nonce
            gasPrice = tx.gasPrice
            gasPriceWei = String(tx.gasPriceInWei)
            gasLimit = tx.gasLimit
            destinationWireHex = tx.destination.map { Hex.encode($0.wireBytes) } ?? ""
            amount = String(tx.amount)
            callDataHex = Hex.encode(tx.callData)
            chainID = String(tx.chainID)
            replayProtected = tx.replayProtected
            senderWireHex = Hex.encode(tx.sender.wireBytes)
            publicKeyHex = try Hex.encode(
                tx.signature.recoverEthereumPublicKey(digest: tx.signatureDigest.wireBytes).rawRepresentation)
            hashHex = tx.hash.hex
            hashWireHex = Hex.encode(tx.hash.wireBytes)
            signatureDigestWireHex = Hex.encode(tx.signatureDigest.wireBytes)
            ontologySigningHashWireHex = Hex.encode(tx.ontologySigningHash.wireBytes)
            domains = [UInt32(0), 1, .max].map {
                Domain(chainID: $0, hashWireHex: Hex.encode(tx.signingHash(chainID: $0).wireBytes))
            }
        }
    }
    struct Record: Decodable {
        let id: String
        let rlpHex: String
        let transactionHex: String
        let swiftValid: Bool
        let goValid: Bool
        let expected: Metadata?
    }
    struct Output: Encodable {
        let id: String
        let transactionHex: String
        let rlpHex: String
        let metadata: Metadata
    }
    let goSDKRevision: String
    let records: [Record]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "ethereum-transactions", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

@Test func legacyEthereumDecodingAndRecoveryMatchPinnedGo() throws {
    let vectors = try EthereumVectors.load()
    #expect(vectors.goSDKRevision == "7be3a87f67896f1f18a0c404107896d244d00f4a" && vectors.records.count == 32)
    var output: [EthereumVectors.Output] = []
    for vector in vectors.records {
        let raw = try Hex.decode(vector.transactionHex)
        if !vector.swiftValid {
            #expect(throws: (any Error).self) { try LegacyEthereumTransaction(serialized: raw) }
            #expect(throws: (any Error).self) { try TransactionDocument(serialized: raw) }
            continue
        }
        let parsed = try LegacyEthereumTransaction(serialized: raw)
        let expected = try #require(vector.expected)
        #expect(try EthereumVectors.Metadata(parsed) == expected, "\(vector.id)")
        #expect(Hex.encode(parsed.rlpEncoded) == vector.rlpHex && parsed.serialized == raw)
        #expect(try LegacyEthereumTransaction(rlpEncoded: Hex.decode(vector.rlpHex)) == parsed)
        let document = try TransactionDocument(serialized: raw)
        #expect(document.ethereum == parsed && document.standard == nil && document.witnessLayouts.isEmpty)
        #expect(document.serialized == raw && document.hash == parsed.hash && document.kind == .eip155)
        #expect(try document.normalizedSerialization() == raw)
        #expect(try TransactionDocument(hex: vector.transactionHex.uppercased()) == document)
        let json = try JSONValue.string(vector.transactionHex).encoded()
        #expect(try TransactionDocument.decodeRPCResult(json) == document)
        #expect(try LegacyEthereumTransaction(serialized: raw, expectedChainID: parsed.chainID) == parsed)
        #expect(throws: EthereumTransactionError.unexpectedChainID) {
            try LegacyEthereumTransaction(serialized: raw, expectedChainID: parsed.chainID + 1)
        }
        let draft = try TransactionDraft.invokeNeo(code: Data(), gasPrice: 0, gasLimit: 0, nonce: 0)
        #expect(throws: TransactionError.ethereumEnvelopeRequiresSeparateSemantics) {
            try document.replacingDraft(with: draft)
        }
        output.append(
            .init(
                id: vector.id, transactionHex: Hex.encode(document.serialized), rlpHex: Hex.encode(parsed.rlpEncoded),
                metadata: try .init(parsed)))
    }
    #expect(output.count == 10)
    if let path = ProcessInfo.processInfo.environment["ONT_ETHEREUM_TRANSACTION_RECORDS"] {
        try JSONEncoder().encode(output).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}

@Test func ethereumRecoveryRejectsWrongSizesAndHonorsRecoveryByte() throws {
    let vector = try #require(EthereumVectors.load().records.first { $0.id == "chain-1" })
    let transaction = try LegacyEthereumTransaction(serialized: Hex.decode(vector.transactionHex))
    let digest = transaction.signatureDigest.wireBytes
    let signature = transaction.signature
    let key = try signature.recoverEthereumPublicKey(digest: digest)
    #expect(try key.verify(signature, for: .ethereumDigest(digest)))
    #expect(throws: CryptoError.invalidDigest) { try signature.recoverEthereumPublicKey(digest: Data()) }
    var changed = signature.payload
    changed[64] ^= 1
    let other = try Signature(scheme: .keccak256ECDSA, payload: changed)
    #expect(try other.recoverEthereumPublicKey(digest: digest) != key)
    // Ontology's ordinary Ethereum verify ignores v; recovery must not.
    #expect(try key.verify(other, for: .ethereumDigest(digest)))
    changed[64] = 2
    #expect(throws: CryptoError.invalidSignature) {
        try Signature(scheme: .keccak256ECDSA, payload: changed).recoverEthereumPublicKey(digest: digest)
    }
    let ecdsa = try Signature(scheme: .sha256ECDSA, payload: Data(repeating: 0, count: 64))
    #expect(throws: CryptoError.incompatibleScheme) { try ecdsa.recoverEthereumPublicKey(digest: digest) }
}

@Test func ethereumAndDocumentRPCRejectTruncationAndOversize() throws {
    let vectors = try EthereumVectors.load()
    for id in ["chain-1", "homestead", "maximum-fields"] {
        let vector = try #require(vectors.records.first { $0.id == id })
        let raw = try Hex.decode(vector.transactionHex)
        for size in 0..<raw.count {
            #expect(throws: (any Error).self) { try LegacyEthereumTransaction(serialized: Data(raw.prefix(size))) }
        }
        #expect(throws: (any Error).self) { try TransactionDocument(serialized: raw + Data([0])) }
        #expect(throws: (any Error).self) {
            try LegacyEthereumTransaction(serialized: raw, limits: DecodingLimits(maximumInputBytes: raw.count - 1))
        }
    }
    for json in ["null", "\"\"", "0", "{}", "\"0x00\"", "\"zz\""] {
        #expect(throws: (any Error).self) { try TransactionDocument.decodeRPCResult(Data(json.utf8)) }
        #expect(throws: (any Error).self) { try BlockDocument.decodeRPCResult(Data(json.utf8)) }
    }
}
