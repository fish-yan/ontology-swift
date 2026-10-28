import Foundation
import OntSDK

struct DemoWalletInfo: Sendable, Equatable {
    let address: Address
    let isStored: Bool
}

enum DemoAsset: String, CaseIterable, Identifiable, Sendable {
    case ont = "ONT"
    case ong = "ONG"
    var id: String { rawValue }
    var native: NativeAsset { self == .ont ? .ont : .ong }
}

struct DemoBalance: Sendable, Equatable {
    let baseUnits: String
    let decimals: UInt8

    var displayAmount: String {
        let scale = Int(decimals)
        guard scale > 0 else { return baseUnits }
        let padded = String(repeating: "0", count: max(0, scale + 1 - baseUnits.count)) + baseUnits
        let split = padded.index(padded.endIndex, offsetBy: -scale)
        var fraction = String(padded[split...])
        while fraction.last == "0" { fraction.removeLast() }
        let whole = String(padded[..<split])
        return fraction.isEmpty ? whole : whole + "." + fraction
    }
}

struct DemoTransferInput: Sendable, Equatable {
    let endpoint: URL
    let asset: DemoAsset
    let recipient: Address
    let amountInBaseUnits: String
    let gasPrice: UInt64
    let gasLimit: UInt64
}

enum DemoTransactionPurpose: Sendable, Equatable {
    case transfer(DemoTransferInput)
    case registerONTID(identity: IdentityID, publicKey: PublicKey)
}

struct DemoReviewedTransaction: Sendable, Equatable, Identifiable {
    let purpose: DemoTransactionPurpose
    let endpoint: URL
    let draft: TransactionDraft
    var id: String { endpoint.absoluteString + draft.hash.hex }
    var summary: String {
        switch purpose {
        case .transfer(let input): "\(input.asset.rawValue) · \(input.amountInBaseUnits) 最小单位"
        case .registerONTID(let identity, _): "注册 ONT ID · \(identity.rawValue)"
        }
    }
}

enum DemoONTIDStatus: Sendable, Equatable {
    case registered, noActiveDocument
    var message: String {
        switch self {
        case .registered: "已查询到有效注册文档"
        case .noActiveDocument: "未查到有效注册文档（可能未注册或已撤销）"
        }
    }
}

struct DemoBroadcastRecord: Codable, Sendable, Equatable {
    enum Outcome: String, Codable, Sendable {
        case pending
        case accepted
        case uncertain
    }
    let hash: String
    let endpoint: URL
    var outcome: Outcome

    var message: String {
        switch outcome {
        case .pending: "提交中断或结果待查询，请先按哈希核对。"
        case .accepted: "节点已接收，尚未确认链上执行结果。"
        case .uncertain: "提交结果不确定，请先查询；不会自动重试。"
        }
    }
}

enum DemoFailure: LocalizedError, Sendable, Equatable {
    case identityAlreadyRegistered, invalidIdentityDocument
    case mnemonicUnavailable
    case missingEndpoint, invalidEndpoint, missingAccount, unsavedAccount, emptyPassword
    case invalidAmount, invalidGas, operationInProgress, changedDraft, queryMismatch

    var errorDescription: String? {
        switch self {
        case .identityAlreadyRegistered: "该 ONT ID 已查询到有效注册文档，请勿重复注册。"
        case .invalidIdentityDocument: "节点返回的 ONT ID 文档不匹配或格式错误，注册状态未知。"
        case .mnemonicUnavailable: "此账户没有助记词备份；旧版随机私钥账户无法反推出助记词。"
        case .missingEndpoint: "请先在节点页填写 RPC 地址。"
        case .invalidEndpoint: "请输入完整的 HTTP 或 HTTPS RPC 地址，不包含登录信息或 fragment。"
        case .missingAccount: "请先创建或恢复账户。"
        case .unsavedAccount: "请先将账户保存到 Keychain。"
        case .emptyPassword: "请输入钱包密码。"
        case .invalidAmount: "V1 金额须为大于零、且不超过 UInt64 范围的最小单位整数。"
        case .invalidGas: "Gas price 须为非负整数，gas limit 须为正整数，均不超过 UInt64 范围。"
        case .operationInProgress: "操作正在进行，请稍候。"
        case .changedDraft: "交易或节点配置已改变，请重新构造并审阅。"
        case .queryMismatch: "节点返回的交易哈希不匹配。"
        }
    }

    static func endpoint(_ text: String) throws -> URL {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw DemoFailure.missingEndpoint }
        guard let url = URL(string: value), ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
            let host = url.host, !host.isEmpty, url.user == nil, url.password == nil, url.fragment == nil
        else { throw DemoFailure.invalidEndpoint }
        return url
    }

    static func unsignedInteger(_ text: String) -> UInt64? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return UInt64(value)
    }
}
