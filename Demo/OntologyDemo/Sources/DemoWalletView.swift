import SwiftUI
import UIKit

struct DemoWalletView: View {
    @ObservedObject var model: DemoModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var password = ""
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
            DemoStatusSection(model: model)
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
