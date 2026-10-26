import Foundation
import OntClient
import OntCore
import OntCrypto
import Testing

@Test func nativeTransactionDocumentsAndBlocksMatchGo() throws {
    try TransactionDocumentVectors.load().verify(group: "native", context: CryptoContext())
}

@Test func transactionDocumentEditingDiscardsSignaturesAndRejectsMalformedLayouts() throws {
    let vector = try #require(
        TransactionDocumentVectors.load().transactions.first { $0.native && $0.id.hasPrefix("signing/") })
    let document = try TransactionDocument(hex: vector.transactionHex)
    let envelope = try #require(document.standard)
    let draft = envelope.draft
    let changed = try TransactionDraft(
        payload: draft.payload, nonce: draft.nonce + 1, gasPrice: draft.gasPrice, gasLimit: draft.gasLimit,
        payer: draft.payer, extraSigners: draft.extraSigners)
    let unsigned = try document.replacingDraft(with: changed)
    #expect(
        unsigned.standard?.draft == changed && unsigned.witnessLayouts.isEmpty && unsigned.standard?.witnesses == [])
    #expect(!document.witnessLayouts.isEmpty && unsigned.hash != document.hash)
    #expect(try TransactionDocument(draft: draft, witnesses: envelope.witnesses) == document)
    let witness = try #require(envelope.witnesses.first)
    #expect(throws: OntCore.EncodingError.limitExceeded) {
        try TransactionWitnessLayout(raw: witness, maximumParameters: 0)
    }
    #expect(throws: OntCore.EncodingError.limitExceeded) {
        try TransactionWitnessLayout(raw: witness, maximumParameters: -1)
    }
    let badProgram = try RawTransactionWitness(
        invocationScript: Data([1, 255]), verificationScript: Data([1, 255, 0xac]))
    #expect(throws: (any Error).self) { try TransactionDocument(draft: draft, witnesses: [badProgram]) }
    let badInvocation = try RawTransactionWitness(
        invocationScript: Data([0]), verificationScript: witness.verificationScript)
    #expect(throws: TransactionError.invalidWitnessProgram) {
        try TransactionDocument(draft: draft, witnesses: [badInvocation])
    }
    let emptyPush = try RawTransactionWitness(
        invocationScript: Data([0x4c, 0]), verificationScript: witness.verificationScript)
    let unverified = try TransactionDocument(draft: draft, witnesses: [emptyPush])
    #expect(unverified.witnessLayouts[0].invocationParameters == [Data()])
    #expect(throws: ScriptEncodingError.emptyProgramPush) { try unverified.normalizedSerialization() }
    #expect(try TransactionDocument(serialized: unverified.serialized) == unverified)
}
