import Foundation
import OntClient
import OntCore
import OntCrypto
import Testing

struct TransactionDocumentVectors: Decodable {
    struct Transaction: Decodable {
        let id: String
        let native: Bool
        let transactionHex: String
        let normalizedHex: String
        let hashHex: String
    }
    struct Block: Decodable {
        let id: String
        let blockHex: String
        let valid: Bool
        let hashHex: String?
        let transactionCount: Int
    }
    struct TransactionOutput: Encodable {
        let id: String
        let transactionHex: String
        let normalizedHex: String
        let hashHex: String
    }
    struct BlockOutput: Encodable {
        let id: String
        let blockHex: String
        let hashHex: String
        let transactionCount: Int
    }
    struct Output: Encodable {
        let group: String
        let transactions: [TransactionOutput]
        let blocks: [BlockOutput]
    }
    let goSDKRevision: String
    let transactions: [Transaction]
    let blocks: [Block]

    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "transaction-documents", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
    func verify(group: String, context: CryptoContext) throws {
        #expect(goSDKRevision == "7be3a87f67896f1f18a0c404107896d244d00f4a")
        #expect(transactions.count == 180 && blocks.count == 8)
        var output: [TransactionOutput] = []
        var blockOutput: [BlockOutput] = []
        for vector in transactions where vector.native == (group == "native") {
            let raw = try Hex.decode(vector.transactionHex)
            let document = try TransactionDocument(serialized: raw, context: context)
            #expect(document.serialized == raw && document.hash.hex == vector.hashHex)
            #expect(document.standard != nil && document.ethereum == nil)
            #expect(try TransactionDocument(hex: vector.transactionHex, context: context) == document)
            #expect(
                try TransactionDocument.decodeRPCResult(
                    JSONValue.string(vector.transactionHex).encoded(), context: context) == document)
            let normalized = try document.normalizedSerialization()
            #expect(Hex.encode(normalized) == vector.normalizedHex, "\(vector.id)")
            #expect(try TransactionDocument(serialized: normalized, context: context).hash == document.hash)
            output.append(
                .init(
                    id: vector.id, transactionHex: Hex.encode(document.serialized),
                    normalizedHex: Hex.encode(normalized), hashHex: document.hash.hex))
        }
        if group == "native" {
            for vector in blocks {
                let raw = try Hex.decode(vector.blockHex)
                if !vector.valid {
                    #expect(throws: (any Error).self) { try BlockDocument(serialized: raw, context: context) }
                    continue
                }
                let block = try BlockDocument(serialized: raw, context: context)
                #expect(block.serialized == raw && block.hash.hex == vector.hashHex)
                #expect(block.transactions.count == vector.transactionCount)
                #expect(block.bookkeepers.count == block.header.encodedBookkeepers.count)
                #expect(
                    try BlockDocument.decodeRPCResult(JSONValue.string(vector.blockHex).encoded(), context: context)
                        == block)
                blockOutput.append(
                    .init(
                        id: vector.id, blockHex: Hex.encode(block.serialized), hashHex: block.hash.hex,
                        transactionCount: block.transactions.count))
            }
        }
        #expect(output.count == (group == "native" ? 120 : 60))
        #expect(blockOutput.count == (group == "native" ? 5 : 0))
        if let path = ProcessInfo.processInfo.environment[
            group == "native" ? "ONT_TRANSACTION_DOCUMENTS_NATIVE" : "ONT_TRANSACTION_DOCUMENTS_EXTRA"]
        {
            try JSONEncoder().encode(Output(group: group, transactions: output, blocks: blockOutput)).write(
                to: URL(fileURLWithPath: path), options: .atomic)
        }
    }
}
