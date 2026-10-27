import SwiftUI

struct DemoNodeView: View {
    @ObservedObject var model: DemoModel
    var body: some View {
        Form {
            Section {
                TextField("HTTPS RPC 地址", text: $model.endpointText)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .accessibilityLabel("RPC 地址").accessibilityIdentifier("node.endpoint")
                    .disabled(model.busy != nil)
                Button("检查节点") { Task { await model.checkNode() } }
                    .accessibilityIdentifier("node.check").disabled(model.busy != nil || model.endpointText.isEmpty)
                if let description = model.nodeDescription {
                    Text(description).font(.footnote).accessibilityIdentifier("node.description")
                }
            } header: {
                Text("JSON-RPC")
            } footer: {
                Text("当前网络由此 RPC 决定，不自动连接主网。地址会保存在本 App，请勿填写私有凭证。")
            }
            Section("使用流程") {
                Label("生成账户并加密保存", systemImage: "1.circle")
                Label("填写节点并查询余额", systemImage: "2.circle")
                Label("构造、审阅并签名", systemImage: "3.circle")
                Label("明确确认后广播", systemImage: "4.circle")
            }
            Section {
                Text("新账户不会自动获得资产。签名和预执行均不等于广播；节点接收也不代表链上执行成功。")
                    .foregroundStyle(.secondary)
                Text("SDK 最低 iOS 16；本机实际 iOS 16 运行测试暂缓。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            DemoStatusSection(model: model)
        }.navigationTitle("节点").demoKeyboardToolbar()
    }
}
