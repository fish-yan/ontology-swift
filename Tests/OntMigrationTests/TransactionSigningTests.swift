import Foundation
import OntClient
import OntCore
import OntCrypto
import Testing

@Test func nativeTransactionSigningMatchesFrozenGo() async throws {
    try await TransactionSigningVectors.load().verify(context: CryptoContext(), group: "native")
}

private func signingAccount(_ scalar: UInt8) throws -> Account {
    try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([scalar]))
}

@Test func multiSignatureBranchesMergeWithoutLosingFrozenContext() async throws {
    let first = try signingAccount(1)
    let second = try signingAccount(2)
    let third = try signingAccount(3)
    let group = try VerificationProgram(publicKeys: [third.publicKey, first.publicKey, second.publicKey], threshold: 2)
    let draft = try TransactionDraft.invokeNeo(code: Data([0x51]), gasPrice: 500, gasLimit: 20000, nonce: 1)
        .settingSignerAddresses([group.address])
    let empty = try PartiallySignedTransaction(draft: draft)
    async let firstBranch = empty.addingSignature(using: first, for: group)
    async let secondBranch = empty.addingSignature(using: second, for: group)
    let (left, right) = try await (firstBranch, secondBranch)
    #expect(empty.witnesses.isEmpty && left.witnesses[0].signatures.count == 1)
    #expect(throws: TransactionError.insufficientSignatures(required: 2, actual: 1)) { try left.finalized() }
    let merged = try left.mergingSignatures(from: right)
    #expect(try merged.finalized().witnesses[0].signatures.count == 2)
    #expect(try merged.mergingSignatures(from: left) == merged)
    #expect(try await merged.addingSignature(using: first, for: group) == merged)
    let three = try await merged.addingSignature(using: third, for: group)
    #expect(try three.finalized().witnesses[0].signatures.count == 3)
    #expect(throws: TransactionError.mismatchedSigningContext) {
        try left.mergingSignatures(from: PartiallySignedTransaction(draft: draft, domain: .layer2))
    }
    let another = try TransactionDraft(
        payload: draft.payload, nonce: 2, gasPrice: draft.gasPrice, gasLimit: draft.gasLimit, payer: draft.payer,
        extraSigners: draft.extraSigners)
    #expect(throws: TransactionError.mismatchedSigningContext) {
        try left.mergingSignatures(from: PartiallySignedTransaction(draft: another))
    }
    #expect(throws: TransactionError.invalidTransactionSignature) {
        try PartiallySignedTransaction(draft: another, witnesses: left.witnesses)
    }
}

@Test func signerDeclarationsPoliciesAndThresholdGroupsStayDistinct() async throws {
    let first = try signingAccount(1)
    let second = try signingAccount(2)
    let base = try TransactionDraft.invokeNeo(code: Data([0x51]), gasPrice: 0, gasLimit: 0, nonce: 1)
    let draft = try base.settingSignerAddresses([first.address, second.address])
    let empty = try PartiallySignedTransaction(draft: draft)
    let partial = try await empty.addingSignature(using: first)
    #expect(throws: TransactionError.missingSigner(second.address)) { try partial.finalized() }
    #expect(throws: TransactionError.extraSignersNotEnabled) {
        try PartiallySignedTransaction(draft: draft, policy: .legacy)
    }
    let legacy = try PartiallySignedTransaction(draft: base.settingPayer(first.address), policy: .legacy)
    let firstSigned = try await legacy.addingSignature(using: first)
    let allSigned = try await firstSigned.addingSignature(using: second)
    let signed = try allSigned.finalized()
    #expect(signed.draft.extraSigners.isEmpty && signed.witnesses.count == 2)
    #expect(throws: TransactionError.undeclaredSigner(second.address)) {
        try SignedTransaction(serialized: signed.serialized)
    }
    let undeclared = try PartiallySignedTransaction(draft: base.settingPayer(first.address))
    await #expect(throws: TransactionError.undeclaredSigner(second.address)) {
        try await undeclared.addingSignature(using: second)
    }
    let one = try VerificationProgram(publicKeys: [first.publicKey, second.publicKey], threshold: 1)
    let two = try VerificationProgram(publicKeys: [first.publicKey, second.publicKey], threshold: 2)
    let groups = try PartiallySignedTransaction(draft: base.settingSignerAddresses([one.address, two.address]))
    let oneSigned = try await groups.addingSignature(using: first, for: one)
    let twoPartial = try await oneSigned.addingSignature(using: first, for: two)
    #expect(twoPartial.witnesses.count == 2)
    #expect(throws: TransactionError.insufficientSignatures(required: 2, actual: 1)) { try twoPartial.finalized() }
    let completed = try await twoPartial.addingSignature(using: second, for: two)
    #expect(try completed.finalized().witnesses.count == 2)
}

@Test func externalSignerValidationAndDuplicateCallsNeverRequireKeyExport() async throws {
    let first = try signingAccount(1)
    let second = try signingAccount(2)
    let signer = CountingTransactionSigner(account: first)
    let base = try TransactionDraft.invokeNeo(code: Data([0x51]), gasPrice: 500, gasLimit: 20000, nonce: 8)
    let signed = try await base.signAll(using: [signer, signer])
    #expect(await signer.calls == 1)
    #expect(signed.witnesses.count == 1 && signed.draft.payer == first.address)
    let partial = try PartiallySignedTransaction(draft: signed.draft)
    let wrong = MisbehavingTransactionSigner(advertised: first, actual: second)
    await #expect(throws: TransactionError.invalidTransactionSignature) {
        try await partial.addingSignature(using: wrong)
    }
    #expect(partial.witnesses.isEmpty)
    let otherScheme = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]), scheme: .sha384ECDSA)
    await #expect(throws: TransactionError.invalidTransactionSignature) {
        try await partial.addingSignature(using: MisbehavingTransactionSigner(advertised: first, actual: otherScheme))
    }
    let otherGroup = try VerificationProgram(
        publicKeys: [second.publicKey, (try signingAccount(3)).publicKey], threshold: 1)
    await #expect(throws: TransactionError.signerNotInGroup) {
        try await partial.addingSignature(using: signer, for: otherGroup)
    }
    await #expect(throws: TransactionError.emptySignerSet) { try await base.signAll(using: []) }
    let gate = AsyncStream<Void>.makeStream()
    let task = Task {
        for await _ in gate.stream { break }
        return try await partial.addingSignature(using: signer)
    }
    task.cancel()
    gate.continuation.finish()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(await signer.calls == 1)
}

@Test func witnessParsersRejectTruncationDuplicatesAndStaleSignatures() async throws {
    let account = try signingAccount(1)
    let program = try VerificationProgram(publicKey: account.publicKey)
    for size in 0..<program.serialized.count {
        #expect(throws: (any Error).self) { try VerificationProgram(serialized: Data(program.serialized.prefix(size))) }
    }
    #expect(throws: TransactionError.invalidWitnessProgram) {
        try VerificationProgram(serialized: program.serialized + Data([0]))
    }
    let draft = try TransactionDraft.invokeNeo(code: Data([0x51]), gasPrice: 500, gasLimit: 20000, nonce: 12)
    let signed = try await draft.signAll(using: [account])
    #expect(throws: TransactionError.invalidTransactionSignature) {
        try SignedTransaction(serialized: signed.serialized, domain: .layer2)
    }
    let partial = try PartiallySignedTransaction(serialized: signed.serialized)
    #expect(throws: TransactionError.duplicateWitness(account.address)) {
        try PartiallySignedTransaction(draft: signed.draft, witnesses: partial.witnesses + partial.witnesses)
    }
    let signature = try #require(partial.witnesses.first?.signatures.first)
    let duplicateMembers = try VerificationProgram(publicKeys: [account.publicKey, account.publicKey], threshold: 2)
    #expect(throws: TransactionError.duplicateSignature) {
        try TransactionWitness(verification: duplicateMembers, signatures: [signature, signature])
    }
    let sameKeyOtherScheme = try Account(
        privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]), scheme: .sha384ECDSA)
    let another = try sameKeyOtherScheme.signature(for: .message(signed.draft.hash.wireBytes))
    let witness = try TransactionWitness(verification: duplicateMembers, signatures: [signature, another])
    #expect(throws: TransactionError.invalidTransactionSignature) { try witness.verifiedKeys(signingHash: signed.hash) }
    var changed = signed.serialized
    changed[2] ^= 1
    #expect(throws: TransactionError.invalidTransactionSignature) { try SignedTransaction(serialized: changed) }
    let malformed = try RawTransactionWitness(
        invocationScript: Data([0x4e, 0xff, 0xff, 0xff, 0xff]), verificationScript: program.serialized)
    #expect(throws: OntCore.EncodingError.limitExceeded) { try TransactionWitness(raw: malformed) }
}

private actor CountingTransactionSigner: TransactionSigner {
    let publicKey: PublicKey
    let scheme: SignatureScheme
    private let account: Account
    private(set) var calls = 0

    init(account: Account) {
        self.account = account
        publicKey = account.publicKey
        scheme = account.scheme
    }
    func sign(_ input: SigningInput) throws -> Signature {
        calls += 1
        return try account.signature(for: input)
    }
}

private struct MisbehavingTransactionSigner: TransactionSigner {
    let publicKey: PublicKey
    let scheme: SignatureScheme
    private let actual: Account
    init(advertised: Account, actual: Account) {
        publicKey = advertised.publicKey
        scheme = advertised.scheme
        self.actual = actual
    }
    func sign(_ input: SigningInput) throws -> Signature { try actual.signature(for: input) }
}

@Test func cancellationWhileExternalSignerIsSuspendedDiscardsItsResult() async throws {
    let account = try signingAccount(1)
    let started = AsyncStream<Void>.makeStream()
    let signer = PausingTransactionSigner(account: account, started: started.continuation)
    let draft = try TransactionDraft.invokeNeo(code: Data([0x51]), gasPrice: 0, gasLimit: 0, nonce: 1).settingPayer(
        account.address)
    let partial = try PartiallySignedTransaction(draft: draft)
    let task = Task { try await partial.addingSignature(using: signer) }
    var iterator = started.stream.makeAsyncIterator()
    _ = await iterator.next()
    task.cancel()
    await signer.resumeSigning()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(partial.witnesses.isEmpty)
}

private actor PausingTransactionSigner: TransactionSigner {
    let publicKey: PublicKey
    let scheme: SignatureScheme
    private let account: Account
    private let started: AsyncStream<Void>.Continuation
    private var release: CheckedContinuation<Void, Never>?
    init(account: Account, started: AsyncStream<Void>.Continuation) {
        self.account = account
        publicKey = account.publicKey
        scheme = account.scheme
        self.started = started
    }
    func sign(_ input: SigningInput) async throws -> Signature {
        await withCheckedContinuation { continuation in
            release = continuation
            started.yield(())
            started.finish()
        }
        return try account.signature(for: input)
    }
    func resumeSigning() {
        release?.resume()
        release = nil
    }
}
