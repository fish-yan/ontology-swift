import BigInt
import Foundation
import OntClient
import OntCore
import Testing

@Test func transactionDraftsAndScriptsMatchPinnedGo() throws {
    let url = try #require(
        Bundle.module.url(forResource: "transaction-draft", withExtension: "json", subdirectory: "Fixtures"))
    var fixture = try JSONDecoder().decode(TransactionDraftFixture.self, from: Data(contentsOf: url))
    #expect(fixture.records.count == 8 && fixture.scripts.count == 42)
    #expect(fixture.goSDKRevision == "7be3a87f67896f1f18a0c404107896d244d00f4a")
    for index in fixture.scripts.indices {
        let vector = fixture.scripts[index]
        var builder = try NeoScriptBuilder(encoding: vector.style == "program" ? .program : .parameters)
        switch vector.kind {
        case "bytes": try builder.pushBytes(Data(repeating: 0xa5, count: vector.size))
        case "integer": try builder.pushInteger(#require(BigInt(vector.input)))
        case "range":
            #expect(vector.size == 20000)
            for number in 0..<vector.size { try builder.pushInteger(BigInt(number)) }
        default:
            Issue.record("Unknown script fixture type")
            continue
        }
        #expect(Hex.encode(builder.bytes) == vector.scriptHex)
        fixture.scripts[index].scriptHex = Hex.encode(builder.bytes)
    }
    for index in fixture.records.indices {
        let vector = fixture.records[index]
        let bytes = try Hex.decode(vector.payloadHex)
        let payload: TransactionPayload
        switch vector.kind {
        case 0xd0:
            let deployment = try ContractDeployment(serialized: bytes)
            #expect(try ContractDeployment.decodeRPCResult(JSONEncoder().encode(vector.payloadHex)) == deployment)
            #expect(String(data: deployment.metadata.author, encoding: .utf8) == nil)
            #expect(deployment.address == Address(vmCode: deployment.code))
            payload = .deploy(deployment)
        case 0xd1, 0xd2:
            var reader = try BinaryReader(data: bytes)
            let code = try reader.readVarBytes()
            try reader.requireEnd()
            payload = vector.kind == 0xd1 ? .invokeNeo(code) : .invokeWasm(code)
        default:
            Issue.record("Unknown transaction fixture type")
            continue
        }
        var draft = try TransactionDraft(
            payload: payload, nonce: vector.nonce, gasPrice: vector.gasPrice, gasLimit: vector.gasLimit,
            payer: Address(hex: vector.payerHex), extraSigners: vector.extraHex.map { try Address(hex: $0) })
        if case .invokeNeo(let code) = payload {
            var built = try TransactionDraft.invokeNeo(
                code: code, gasPrice: vector.gasPrice, gasLimit: vector.gasLimit, nonce: vector.nonce)
            if !vector.inputSignersHex.isEmpty {
                built = try built.settingSignerAddresses(vector.inputSignersHex.map { try Address(hex: $0) })
            } else if vector.id == "neo-payer-only" {
                built = try built.settingPayer(Address(hex: vector.payerHex))
            }
            #expect(built == draft)
            draft = built
        }
        let envelope = try TransactionEnvelope(draft: draft)
        #expect(Hex.encode(draft.unsignedBytes) == vector.unsignedHex)
        #expect(Hex.encode(envelope.serialized) == vector.transactionHex)
        #expect(draft.hash.hex == vector.hashHex && Hex.encode(draft.hash.wireBytes) == vector.hashWireHex)
        #expect(try TransactionDraft(unsignedBytes: draft.unsignedBytes) == draft)
        #expect(try TransactionEnvelope(serialized: envelope.serialized) == envelope)
        #expect(try RawTransaction(serialized: envelope.serialized).hash == draft.hash)
        for hashIndex in fixture.records[index].signing.indices {
            let hash = vector.signing[hashIndex]
            let actual = try draft.signingHash(chainID: hash.chainID)
            #expect(Hex.encode(actual.wireBytes) == hash.wireHex)
            fixture.records[index].signing[hashIndex].wireHex = Hex.encode(actual.wireBytes)
        }
        fixture.records[index].unsignedHex = Hex.encode(draft.unsignedBytes)
        fixture.records[index].transactionHex = Hex.encode(envelope.serialized)
        fixture.records[index].hashHex = draft.hash.hex
        fixture.records[index].hashWireHex = Hex.encode(draft.hash.wireBytes)
    }
    if let path = ProcessInfo.processInfo.environment["ONT_TRANSACTION_DRAFT_RECORDS"] {
        try JSONEncoder().encode(fixture).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}

@Test func scriptAppendLimitsAreAtomicAndEncodingChoiceIsExplicit() throws {
    var parameters = try NeoScriptBuilder()
    var program = try NeoScriptBuilder(encoding: .program)
    try parameters.pushInteger(16)
    try program.pushInteger(16)
    #expect(parameters.bytes == Data([1, 16]) && program.bytes == Data([0x60]))
    try parameters.pushBytes(Data())
    #expect(throws: ScriptEncodingError.emptyProgramPush) { try program.pushBytes(Data()) }
    let programBefore = program.bytes
    var limited = try NeoScriptBuilder(maximumBytes: 4)
    try limited.pushBoolean(true)
    let before = limited.bytes
    #expect(throws: OntCore.EncodingError.limitExceeded) { try limited.pushBytes(Data(repeating: 1, count: 4)) }
    #expect(limited.bytes == before)
    #expect(throws: OntCore.EncodingError.limitExceeded) { try limited.pushInteger(BigInt(1) << 40) }
    #expect(limited.bytes == before && program.bytes == programBefore)
    var empty = try NeoScriptBuilder(maximumBytes: 0)
    #expect(throws: OntCore.EncodingError.limitExceeded) { try empty.appendOpcode(0) }
    #expect(empty.bytes.isEmpty)
    #expect(throws: OntCore.EncodingError.limitExceeded) { try NeoScriptBuilder(maximumBytes: -1) }
}

@Test func transactionSignerSetAndWireFailuresDoNotChangeDrafts() throws {
    let first = try Address(wireBytes: Data(repeating: 1, count: 20))
    let second = try Address(wireBytes: Data(repeating: 2, count: 20))
    let base = try TransactionDraft.invokeNeo(code: Data([0x51]), gasPrice: 500, gasLimit: 20000, nonce: 7)
    let draft = try base.settingSignerAddresses([first, second, first, second])
    #expect(draft.payer == first && draft.extraSigners == [second])
    #expect(base.payer == .zero && base.extraSigners.isEmpty && base.hash != draft.hash)
    #expect(throws: TransactionError.emptySignerSet) { try base.settingSignerAddresses([]) }
    #expect(throws: TransactionDecodingError.duplicateSigner(second)) { try draft.settingPayer(second) }
    #expect(throws: TransactionError.tooManySigners) {
        try TransactionDraft(
            payload: .invokeNeo(Data()), nonce: 0, gasPrice: 0, gasLimit: 0,
            extraSigners: Array(repeating: first, count: 16))
    }
    let raw = try TransactionEnvelope(draft: draft)
    for length in 0..<raw.serialized.count {
        #expect(throws: (any Error).self) { try TransactionEnvelope(serialized: Data(raw.serialized.prefix(length))) }
    }
    #expect(throws: OntCore.EncodingError.trailingBytes) {
        try TransactionEnvelope(serialized: raw.serialized + Data([0]))
    }
    var invalid = raw.serialized
    invalid[0] = 1
    #expect(throws: TransactionDecodingError.unsupportedVersion(1)) { try TransactionEnvelope(serialized: invalid) }
    invalid[0] = 0
    invalid[1] = TransactionKind.eip155.rawValue
    #expect(throws: TransactionError.ethereumEnvelopeRequiresSeparateSemantics) {
        try TransactionEnvelope(serialized: invalid)
    }
    let witness = try RawTransactionWitness(invocationScript: Data([0]), verificationScript: Data([0]))
    let opaque = try TransactionEnvelope(draft: draft, witnesses: [witness])
    #expect(opaque.hash == draft.hash && opaque.serialized != raw.serialized)
    #expect(try TransactionEnvelope(serialized: opaque.serialized).witnesses == [witness])
    #expect(throws: TransactionError.tooManyWitnesses) {
        try TransactionEnvelope(draft: draft, witnesses: Array(repeating: witness, count: 17))
    }
    #expect(throws: OntCore.EncodingError.limitExceeded) {
        try TransactionDraft(
            payload: .invokeNeo(Data(repeating: 0, count: 1024 * 1024)), nonce: 0, gasPrice: 0, gasLimit: 0)
    }
    let oversized = try RawTransactionWitness(
        invocationScript: Data(repeating: 0, count: 1024 * 1024), verificationScript: Data())
    #expect(throws: OntCore.EncodingError.limitExceeded) {
        try TransactionEnvelope(draft: draft, witnesses: [oversized])
    }
    #expect(throws: OntCore.EncodingError.limitExceeded) {
        try TransactionEnvelope(serialized: raw.serialized, limits: DecodingLimits(maximumCollectionCount: 0))
    }
}

@Test func deploymentMetadataAndReaderFailuresStayLosslessAndAtomic() throws {
    let metadata = try DeploymentMetadata(
        name: Data([0xff]), version: Data(), author: Data([0xc0, 0x80]), email: Data(), description: Data([0]))
    let deployment = try ContractDeployment(code: Data([0x51]), virtualMachine: .legacyNeo, metadata: metadata)
    #expect(try ContractDeployment(serialized: deployment.serialized) == deployment)
    #expect(try ContractDeployment.decodeRPCResult(Data("null".utf8)) == nil)
    #expect(try ContractDeployment.decodeRPCResult(Data(#""""#.utf8)) == nil)
    #expect(throws: JSONValueError.unexpectedType) { try ContractDeployment.decodeRPCResult(Data("1".utf8)) }
    #expect(throws: TransactionDecodingError.invalidDeployment) {
        try DeploymentMetadata(name: String(repeating: "中", count: 85))
    }
    #expect(throws: TransactionDecodingError.invalidDeployment) {
        try DeploymentMetadata(description: String(repeating: "x", count: 65537))
    }
    #expect(throws: TransactionDecodingError.invalidDeployment) {
        try ContractDeployment(
            code: Data(repeating: 0, count: 512 * 1024 + 1), virtualMachine: .wasm, metadata: metadata)
    }
    for length in 0..<deployment.serialized.count {
        var reader = try BinaryReader(data: Data(deployment.serialized.prefix(length)))
        #expect(throws: (any Error).self) { try ContractDeployment(reader: &reader) }
        #expect(reader.offset == 0)
    }
    #expect(throws: OntCore.EncodingError.trailingBytes) {
        try ContractDeployment(serialized: deployment.serialized + Data([0]))
    }
}

private struct TransactionDraftFixture: Codable {
    struct Script: Codable {
        let style: String
        let kind: String
        let input: String
        let size: Int
        var scriptHex: String
    }
    struct SigningHash: Codable {
        let chainID: UInt32
        var wireHex: String
    }
    struct Record: Codable {
        let id: String
        let kind: UInt8
        let nonce: UInt32
        let gasPrice: UInt64
        let gasLimit: UInt64
        let payerHex: String
        let extraHex: [String]
        let inputSignersHex: [String]
        let payloadHex: String
        var unsignedHex: String
        var transactionHex: String
        var hashHex: String
        var hashWireHex: String
        var signing: [SigningHash]
    }
    let goSDKRevision: String
    let source: String
    var scripts: [Script]
    var records: [Record]
}
