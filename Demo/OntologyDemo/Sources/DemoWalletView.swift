import SwiftUI
import UIKit

struct DemoWalletView: View {
    @ObservedObject var model: DemoModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var password = ""
    @State private var mnemonicAction: DemoMnemonicAction?
    @State private var confirmsDeletion = false
    @FocusState private var passwordFocused: Bool

    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    Image(systemName: "cube.transparent").font(.largeTitle).foregroundStyle(.blue)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Ontology Demo").font(.headline)
                        Text("P256 账户 · Keychain 钱包").font(.subheadline).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 8)
            }
            Section("账户") {
                if let wallet = model.wallet {
                    HStack {
                        Image(systemName: wallet.isStored ? "lock.shield" : "clock").accessibilityHidden(true)
                        Text(wallet.isStored ? "已保存至 Keychain" : "尚未保存").accessibilityIdentifier("wallet.status")
                    }
                    DemoAddressText(value: wallet.address.base58).accessibilityIdentifier("wallet.address")
                    Button("复制地址") { UIPasteboard.general.string = wallet.address.base58 }
                } else {
                    Text("还没有账户").foregroundStyle(.secondary).accessibilityIdentifier("wallet.empty")
                }
                Button(model.wallet == nil ? "生成 P256 账户" : "重新生成未保存账户") {
                    Task { await model.generate() }
                }
                .accessibilityIdentifier("wallet.generate")
                .disabled(model.busy != nil || model.wallet?.isStored == true)
            }
            if model.wallet != nil {
                Section {
                    SecureField("钱包密码（不保存）", text: $password)
                        .textContentType(.password).focused($passwordFocused).accessibilityIdentifier(
                            "wallet.password"
                        ).disabled(model.wallet?.isStored == true || model.busy != nil)
                    Button(model.wallet?.isStored == true ? "钱包已保存" : "加密保存至 Keychain") {
                        let secret = Data(password.utf8)
                        passwordFocused = false
                        password = ""
                        Task { await model.save(password: secret) }
                    }.accessibilityIdentifier("wallet.save").disabled(
                        password.isEmpty || model.busy != nil || model.wallet?.isStored == true)
                } header: {
                    Text("保存钱包")
                } footer: {
                    Text("密码不持久化。未保存账户在进程退出后无法恢复，请妥善保管密码。")
                }
            }
            Section {
                Button("导入助记词") { mnemonicAction = .importPhrase }
                    .accessibilityIdentifier("wallet.importMnemonic")
                    .disabled(model.busy != nil || model.wallet?.isStored == true)
                Button("导出助记词") { mnemonicAction = .exportPhrase }
                    .accessibilityIdentifier("wallet.exportMnemonic")
                    .disabled(model.busy != nil || model.wallet?.isStored != true)
            } header: {
                Text("助记词")
            } footer: {
                Text("英文 BIP39 · P256 · m/44'/1024'/0'/0/0 · 空 passphrase。导入后请核对地址并保存；已有钱包不会被覆盖。")
            }
            Section {
                Button("从 Keychain 恢复钱包") { Task { await model.restore() } }
                    .accessibilityIdentifier("wallet.restore").disabled(model.busy != nil)
            } footer: {
                Text("本 Demo 使用独立存储空间，不导入其他 App 的钱包。")
            }
            Section {
                balance("ONT", value: model.ontBalance?.displayAmount, identifier: "balance.ont")
                balance("ONG", value: model.ongBalance?.displayAmount, identifier: "balance.ong")
                Button("查询 ONT / ONG 余额") { Task { await model.refreshBalances() } }
                    .accessibilityIdentifier("wallet.refreshBalances")
                    .disabled(model.busy != nil || model.wallet?.isStored != true)
            } header: {
                Text("余额")
            } footer: {
                Text("请先在节点页配置 RPC。余额使用 V1 合约，精度由节点查询，不经过浮点换算。")
            }
            Section {
                Button("删除钱包及本地记录", role: .destructive) {
                    passwordFocused = false
                    password = ""
                    confirmsDeletion = true
                }.accessibilityIdentifier("wallet.delete").disabled(model.busy != nil)
            } footer: {
                Text("删除会移除本 Demo 的钱包、节点配置和交易记录。请先备份助记词；此操作无法撤销。")
            }
            DemoStatusSection(model: model)
        }
        .sheet(item: $mnemonicAction) { action in
            DemoMnemonicView(model: model, action: action)
        }
        .alert("确认删除钱包？", isPresented: $confirmsDeletion) {
            Button("取消", role: .cancel) {}
            Button("确认删除", role: .destructive) {
                Task { await model.deleteWallet() }
            }
        } message: {
            Text("将删除本 Demo 的 Keychain 钱包（含加密助记词）、节点配置和交易记录。未备份助记词将无法恢复账户。删除不改变链上资产或交易。")
        }
        .navigationTitle("钱包")
        .demoKeyboardToolbar()
        .onChange(of: scenePhase) { if $0 == .background { password = "" } }
    }

    private func balance(_ title: String, value: String?, identifier: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Text(value ?? "—").font(.body).monospacedDigit().accessibilityIdentifier(identifier)
        }
    }
}

enum DemoMnemonicAction: String, Identifiable {
    case importPhrase, exportPhrase
    var id: String { rawValue }
}

private struct DemoMnemonicView: View {
    @ObservedObject var model: DemoModel
    let action: DemoMnemonicAction
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var input = ""
    @State private var password = ""
    @State private var exported = ""
    @State private var requestID = UUID()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("助记词可控制账户资产，请在私密环境操作并妥善离线保管。")
                    Text("P256 · m/44'/1024'/0'/0/0 · 空 BIP39 passphrase")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if action == .importPhrase {
                    Section {
                        SecureField("英文助记词（空格分隔）", text: $input)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityIdentifier("mnemonic.input")
                        Button("验证并导入账户") {
                            let phrase = input
                            input = ""
                            Task { await model.importMnemonic(phrase) }
                        }.accessibilityIdentifier("mnemonic.import")
                            .disabled(input.isEmpty || model.busy != nil)
                    } footer: {
                        Text("支持 12/15/18/21/24 个英文单词，校验通过后派生第 0 个账户。导入会替换尚未保存的临时账户；已保存钱包不能替换。")
                    }
                } else {
                    Section {
                        SecureField("钱包密码（不保存）", text: $password)
                            .textContentType(.password).accessibilityIdentifier("mnemonic.password")
                        Button("验证密码并显示助记词") {
                            let secret = Data(password.utf8)
                            password = ""
                            exported = ""
                            let current = UUID()
                            requestID = current
                            Task {
                                let phrase = await model.exportMnemonic(password: secret)
                                guard requestID == current, scenePhase == .active else { return }
                                exported = phrase ?? ""
                            }
                        }.accessibilityIdentifier("mnemonic.export")
                            .disabled(password.isEmpty || model.busy != nil)
                        if !exported.isEmpty {
                            Text(exported).privacySensitive().accessibilityIdentifier("mnemonic.phrase")
                            Button("复制助记词（两分钟后过期）") {
                                UIPasteboard.general.setItems(
                                    [[UIPasteboard.typeAutomatic: exported]],
                                    options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                            }.accessibilityIdentifier("mnemonic.copy")
                        }
                    } footer: {
                        Text("仅本页临时显示；关闭或应用失去前台时清空。系统不能阻止截图，请勿截图或分享给他人。")
                    }
                }
                DemoStatusSection(model: model)
            }
            .navigationTitle(action == .importPhrase ? "导入助记词" : "导出助记词")
            .demoKeyboardToolbar()
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("完成") {
                        clear()
                        dismiss()
                    }.accessibilityIdentifier("mnemonic.close")
                }
            }
        }
        .onChange(of: scenePhase) { if $0 != .active { clear() } }
        .onDisappear { clear() }
    }

    private func clear() {
        input = ""
        password = ""
        exported = ""
        requestID = UUID()
    }
}
