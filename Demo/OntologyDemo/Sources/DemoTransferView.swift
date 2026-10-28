import OntSDK
import SwiftUI

struct DemoTransferView: View {
    @ObservedObject var model: DemoModel
    @State private var presentation: DemoReviewedTransaction?

    var body: some View {
        Form {
            Section("转账 · V1") {
                Picker("资产", selection: $model.asset) {
                    ForEach(DemoAsset.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).disabled(model.busy != nil)
                TextField("收款地址（Base58）", text: $model.recipientText)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.asciiCapable)
                    .accessibilityIdentifier("transfer.recipient").disabled(model.busy != nil)
                TextField("金额（最小单位整数）", text: $model.amountText)
                    .keyboardType(.numberPad).accessibilityIdentifier("transfer.amount").disabled(model.busy != nil)
            }
            Section {
                TextField("Gas price", text: $model.gasPriceText).keyboardType(.numberPad)
                    .accessibilityIdentifier("transfer.gasPrice").disabled(model.busy != nil)
                TextField("Gas limit", text: $model.gasLimitText).keyboardType(.numberPad)
                    .accessibilityIdentifier("transfer.gasLimit").disabled(model.busy != nil)
            } header: {
                Text("手续费参数")
            } footer: {
                Text("默认值仅供演示，请按目标网络调整。付款人始终为当前账户。")
            }
            Section {
                Button("构造并审阅交易") {
                    Task { presentation = await model.prepare() }
                }.accessibilityIdentifier("transfer.prepare")
                    .disabled(model.busy != nil || model.wallet?.isStored != true)
            } footer: {
                Text("改变金额、地址、Gas 或节点将使旧草稿和签名失效。此步骤不会签名或广播。")
            }
            DemoReceiptSection(model: model)
            DemoStatusSection(model: model)
        }
        .navigationTitle("转账")
        .demoKeyboardToolbar()
        .sheet(item: $presentation) { review in DemoReviewView(model: model, review: review) }
    }
}

struct DemoReviewView: View {
    @ObservedObject var model: DemoModel
    let review: DemoReviewedTransaction
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var password = ""
    @FocusState private var passwordFocused: Bool
    @State private var confirmsBroadcast = false

    private var isCurrent: Bool { model.reviewed == review }
    private var isSigned: Bool { isCurrent && model.signed?.draft == review.draft }

    var body: some View {
        NavigationStack {
            Form {
                Section("交易详情") {
                    switch review.purpose {
                    case .transfer(let input):
                        row("资产", input.asset.rawValue)
                        row("金额（最小单位）", input.amountInBaseUnits)
                        Text("收款地址").foregroundStyle(.secondary)
                        DemoAddressText(value: input.recipient.base58)
                    case .registerONTID(let identity, let key):
                        Text("注册 ONT ID（regIDWithPublicKey）").font(.headline)
                        DemoAddressText(value: identity.rawValue).accessibilityIdentifier("review.identity")
                        Text("注册所有者公钥").foregroundStyle(.secondary)
                        DemoAddressText(value: Hex.encode(key.serialized))
                    }
                    row("Gas price", String(review.draft.gasPrice))
                    row("Gas limit", String(review.draft.gasLimit))
                    row("Nonce", String(review.draft.nonce))
                    Text("付款人 / 签名账户").foregroundStyle(.secondary)
                    DemoAddressText(value: review.draft.payer.base58)
                    Text("广播节点").foregroundStyle(.secondary)
                    Text(review.endpoint.absoluteString).font(.footnote).textSelection(.enabled)
                    Text("交易哈希").foregroundStyle(.secondary)
                    DemoAddressText(value: review.draft.hash.hex).accessibilityIdentifier("review.hash")
                }
                Section {
                    Button("预执行（可选）") { Task { await model.preExecute(review) } }
                        .accessibilityIdentifier("review.preExecute").disabled(!isCurrent || model.busy != nil)
                    if let simulation = model.simulation { Text(simulation).font(.footnote) }
                }
                Section {
                    SecureField("钱包密码（不保存）", text: $password)
                        .textContentType(.password).focused($passwordFocused)
                        .accessibilityIdentifier("review.password").disabled(isSigned || model.busy != nil)
                    Button(isSigned ? "签名完成" : "确认内容并签名") {
                        let secret = Data(password.utf8)
                        passwordFocused = false
                        password = ""
                        Task { await model.sign(review, password: secret) }
                    }.accessibilityIdentifier("review.sign")
                        .disabled(password.isEmpty || !isCurrent || isSigned || model.busy != nil)
                    if isSigned {
                        HStack {
                            Image(systemName: "checkmark.seal").accessibilityHidden(true)
                            Text("签名已生成").accessibilityIdentifier("review.signed")
                        }
                        if let transaction = model.signed {
                            DisclosureGroup("查看已签名交易") {
                                DemoAddressText(value: Hex.encode(transaction.serialized))
                            }
                        }
                    }
                } header: {
                    Text("签名")
                } footer: {
                    Text("签名只产生交易字节，不提交到节点。")
                }
                Section {
                    Button("广播交易") { confirmsBroadcast = true }
                        .accessibilityIdentifier("review.broadcast").disabled(!model.canBroadcast(review))
                } footer: {
                    Text("仅在再次确认后提交一次。同一哈希不自动重试，提交结果会保留用于查询。")
                }
                DemoReceiptSection(model: model)
                DemoStatusSection(model: model)
                Section {
                    Button("返回操作页") { dismiss() }
                        .accessibilityIdentifier("review.finish").disabled(model.busy != nil)
                }
                if !isCurrent { Section { Text("草稿已失效，请关闭并重新构造。").foregroundStyle(.orange) } }
            }
            .navigationTitle("审阅交易").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .accessibilityIdentifier("review.close").disabled(model.busy != nil)
                }
            }
            .demoKeyboardToolbar()
            .interactiveDismissDisabled(model.busy != nil)
            .alert("确认广播这笔交易？", isPresented: $confirmsBroadcast) {
                Button("取消", role: .cancel) {}
                Button("确认广播") { Task { await model.broadcast(review) } }
            } message: {
                Text(
                    "\(review.summary)\n\(review.endpoint.absoluteString)\n\(review.draft.hash.hex)"
                )
            }
            .onChange(of: scenePhase) { if $0 == .background { password = "" } }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
    }
}
