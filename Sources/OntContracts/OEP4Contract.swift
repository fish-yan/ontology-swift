import BigInt
import Foundation
import OntClient
import OntCore
import OntCrypto

public enum OEP4Error: Error, Sendable, Equatable {
    case emptyTransfers
    case missingTransferSigner(Address)
    case invalidEvent
    case missingResult
    case executionFailed(state: UInt8)
}

public struct OEP4Transfer: Sendable, Equatable {
    public let from: Address
    public let to: Address
    public let amount: BigInt
    public init(from: Address, to: Address, amount: BigInt) {
        self.from = from
        self.to = to
        self.amount = amount
    }
}

/// A parsed notification does not establish that a transaction executed successfully.
public struct OEP4TransferEvent: Sendable, Equatable, CustomStringConvertible {
    public let nameBytes: Data
    public let from: Address
    public let to: Address
    public let amount: BigInt
    public var name: String {
        get throws {
            guard let name = String(data: nameBytes, encoding: .utf8) else { throw OntCore.EncodingError.invalidUTF8 }
            return name
        }
    }
    public var description: String {
        "name \(String(decoding: nameBytes, as: UTF8.self)), from \(from.base58), to \(to.base58), amount \(amount)"
    }

    /// Accepts the Go four-hex-string shape, including non-transfer event names.
    public init(notification: ContractNotification) throws {
        guard let values = notification.states.arrayValue, values.count == 4 else { throw OEP4Error.invalidEvent }
        let fields = try values.map { value in
            guard let text = value.stringValue else { throw OEP4Error.invalidEvent }
            return try Hex.decode(text)
        }
        nameBytes = fields[0]
        from = try Address(wireBytes: fields[1])
        to = try Address(wireBytes: fields[2])
        amount = try NeoInteger.decode(fields[3])
    }
}

public struct OEP4Contract: Sendable {
    public let address: Address
    public let neoVM: NeoVMContract
    public init(address: Address, node: NodeClient, parameterLimits: ContractParameterLimits? = nil) {
        self.address = address
        neoVM = NeoVMContract(node: node, parameterLimits: parameterLimits)
    }

    public func transferDraft(
        from: Address, to: Address, amount: BigInt, gasPrice: UInt64, gasLimit: UInt64,
        nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        try draft(
            "transfer", [.address(from), .address(to), .integer(amount)], gasPrice: gasPrice, gasLimit: gasLimit,
            nonce: nonce)
    }
    public func approveDraft(
        owner: Address, spender: Address, amount: BigInt, gasPrice: UInt64, gasLimit: UInt64,
        nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        try draft(
            "approve", [.address(owner), .address(spender), .integer(amount)], gasPrice: gasPrice, gasLimit: gasLimit,
            nonce: nonce)
    }
    public func transferFromDraft(
        spender: Address, from: Address, to: Address, amount: BigInt,
        gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        try draft(
            "transferFrom", [.address(spender), .address(from), .address(to), .integer(amount)], gasPrice: gasPrice,
            gasLimit: gasLimit, nonce: nonce)
    }
    public func multiTransferDraft(
        _ transfers: [OEP4Transfer], gasPrice: UInt64, gasLimit: UInt64,
        nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        guard !transfers.isEmpty else { throw OEP4Error.emptyTransfers }
        let states = transfers.map {
            NeoVMParameter.structure([.address($0.from), .address($0.to), .integer($0.amount)])
        }
        return try draft("transferMulti", [.array(states)], gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
    }

    public func transfer(
        from signer: any TransactionSigner, to: Address, amount: BigInt,
        gasPrice: UInt64, gasLimit: UInt64, payer: (any TransactionSigner)? = nil,
        nonce: UInt32? = nil
    ) async throws -> Hash256 {
        try Task.checkCancellation()
        let from = try await signer.publicKey.address()
        return try await send(
            transferDraft(from: from, to: to, amount: amount, gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce),
            signers: payer.map { [$0, signer] } ?? [signer])
    }
    public func approve(
        owner: any TransactionSigner, spender: Address, amount: BigInt,
        gasPrice: UInt64, gasLimit: UInt64, payer: (any TransactionSigner)? = nil,
        nonce: UInt32? = nil
    ) async throws -> Hash256 {
        try Task.checkCancellation()
        let ownerAddress = try await owner.publicKey.address()
        return try await send(
            approveDraft(
                owner: ownerAddress, spender: spender, amount: amount, gasPrice: gasPrice, gasLimit: gasLimit,
                nonce: nonce), signers: payer.map { [$0, owner] } ?? [owner])
    }
    public func transferFrom(
        spender: any TransactionSigner, from: Address, to: Address, amount: BigInt,
        gasPrice: UInt64, gasLimit: UInt64, payer: (any TransactionSigner)? = nil,
        nonce: UInt32? = nil
    ) async throws -> Hash256 {
        try Task.checkCancellation()
        let spenderAddress = try await spender.publicKey.address()
        return try await send(
            transferFromDraft(
                spender: spenderAddress, from: from, to: to, amount: amount, gasPrice: gasPrice, gasLimit: gasLimit,
                nonce: nonce), signers: payer.map { [$0, spender] } ?? [spender])
    }
    public func multiTransfer(
        _ transfers: [OEP4Transfer], signers: [any TransactionSigner],
        gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil
    ) async throws -> Hash256 {
        try Task.checkCancellation()
        let transaction = try multiTransferDraft(transfers, gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
        guard !signers.isEmpty else { throw TransactionError.emptySignerSet }
        var addresses: Set<Address> = []
        for signer in signers {
            try Task.checkCancellation()
            addresses.insert(try await signer.publicKey.address())
        }
        for transfer in transfers where !addresses.contains(transfer.from) {
            throw OEP4Error.missingTransferSigner(transfer.from)
        }
        return try await send(transaction, signers: signers)
    }

    public func multisignTransfer(
        signers: [any TransactionSigner], threshold: Int, to: Address, amount: BigInt,
        gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil
    ) async throws -> Hash256 {
        let group = try await group(signers, threshold: threshold)
        let transaction = try transferDraft(
            from: group.address, to: to, amount: amount, gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
        return try await sendMultisign(transaction, group: group, signers: signers)
    }
    public func multisignApprove(
        signers: [any TransactionSigner], threshold: Int, spender: Address, amount: BigInt,
        gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil
    ) async throws -> Hash256 {
        let group = try await group(signers, threshold: threshold)
        let transaction = try approveDraft(
            owner: group.address, spender: spender, amount: amount, gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce
        )
        return try await sendMultisign(transaction, group: group, signers: signers)
    }
    public func multisignTransferFrom(
        signers: [any TransactionSigner], threshold: Int, from: Address, to: Address,
        amount: BigInt, gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil
    ) async throws -> Hash256 {
        let group = try await group(signers, threshold: threshold)
        let transaction = try transferFromDraft(
            spender: group.address, from: from, to: to, amount: amount, gasPrice: gasPrice, gasLimit: gasLimit,
            nonce: nonce)
        return try await sendMultisign(transaction, group: group, signers: signers)
    }

    public func nameBytes(nonce: UInt32? = nil) async throws -> Data {
        try await result("name", [], nonce: nonce).bytes()
    }
    public func symbolBytes(nonce: UInt32? = nil) async throws -> Data {
        try await result("symbol", [], nonce: nonce).bytes()
    }
    public func name(nonce: UInt32? = nil) async throws -> String {
        try await result("name", [], nonce: nonce).string()
    }
    public func symbol(nonce: UInt32? = nil) async throws -> String {
        try await result("symbol", [], nonce: nonce).string()
    }
    public func decimals(nonce: UInt32? = nil) async throws -> BigInt {
        try await result("decimals", [], nonce: nonce).integer()
    }
    public func totalSupply(nonce: UInt32? = nil) async throws -> BigInt {
        try await result("totalSupply", [], nonce: nonce).integer()
    }
    public func balance(of owner: Address, nonce: UInt32? = nil) async throws -> BigInt {
        try await result("balanceOf", [.address(owner)], nonce: nonce).integer()
    }

    /// Filters null/malformed notifications and non-transfer names; does not authenticate execution.
    public func transferEvents(in event: SmartContractEvent?) -> [OEP4TransferEvent] {
        (event?.notifications ?? []).compactMap { notification in
            guard let notification, let contract = try? Address(hex: notification.contractAddress), contract == address,
                let parsed = try? OEP4TransferEvent(notification: notification),
                parsed.nameBytes == Data("transfer".utf8)
            else { return nil }
            return parsed
        }
    }
    public func transferEvents(transaction: Hash256) async throws -> [OEP4TransferEvent] {
        transferEvents(in: try await neoVM.node.events(transaction: transaction))
    }
    public func transferEvents(blockHeight: UInt32) async throws -> [OEP4TransferEvent] {
        let events = try await neoVM.node.eventsInBlock(height: blockHeight) ?? []
        return events.flatMap { transferEvents(in: $0) }
    }

    private func draft(
        _ method: String, _ arguments: [NeoVMParameter], gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32?
    ) throws -> TransactionDraft {
        try neoVM.invocation(
            contract: address, parameters: [.string(method), .array(arguments)], gasPrice: gasPrice, gasLimit: gasLimit,
            nonce: nonce)
    }
    private func result(_ method: String, _ arguments: [NeoVMParameter], nonce: UInt32?) async throws -> VMResult {
        let response = try await neoVM.preExecute(
            contract: address, parameters: [.string(method), .array(arguments)], nonce: nonce)
        guard response.state == 1 else { throw OEP4Error.executionFailed(state: response.state) }
        guard let result = response.result else { throw OEP4Error.missingResult }
        return result
    }
    private func send(_ transaction: TransactionDraft, signers: [any TransactionSigner]) async throws -> Hash256 {
        let signed = try await transaction.signAll(using: signers, domain: neoVM.node.signingDomain)
        return try await neoVM.node.broadcast(signed)
    }
    private func group(_ signers: [any TransactionSigner], threshold: Int) async throws -> VerificationProgram {
        try Task.checkCancellation()
        guard signers.count > 1, signers.count <= 16, threshold > 0, threshold <= signers.count else {
            throw CryptoError.invalidMultisignature
        }
        var keys: [PublicKey] = []
        for signer in signers {
            try Task.checkCancellation()
            keys.append(try await signer.publicKey)
        }
        return try VerificationProgram(publicKeys: keys, threshold: threshold)
    }
    private func sendMultisign(
        _ transaction: TransactionDraft, group: VerificationProgram,
        signers: [any TransactionSigner]
    ) async throws -> Hash256 {
        let transaction = try transaction.settingSignerAddresses([group.address])
        var partial = try PartiallySignedTransaction(draft: transaction, domain: neoVM.node.signingDomain)
        for signer in signers { partial = try await partial.addingSignature(using: signer, for: group) }
        return try await neoVM.node.broadcast(partial.finalized())
    }
}
