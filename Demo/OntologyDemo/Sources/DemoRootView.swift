import SwiftUI
import UIKit

struct DemoRootView: View {
    @StateObject var model: DemoModel
    var cleanupNamespace: String? = nil

    var body: some View {
        TabView {
            NavigationStack { DemoWalletView(model: model) }
                .tabItem { Label("钱包", systemImage: "wallet.pass") }
            NavigationStack { DemoTransferView(model: model) }
                .tabItem { Label("转账", systemImage: "arrow.up.right.circle") }
            NavigationStack { DemoONTIDView(model: model) }
                .tabItem { Label("ONT ID", systemImage: "person.text.rectangle") }
            NavigationStack { DemoNodeView(model: model) }
                .tabItem { Label("节点", systemImage: "network") }
        }
        .tint(.blue)
        .task {
            #if DEBUG && targetEnvironment(simulator)
                if let cleanupNamespace {
                    await model.cleanupUITest(namespace: cleanupNamespace)
                    return
                }
            #endif
            await model.restoreAtLaunch()
        }
    }
}

struct DemoStatusSection: View {
    @ObservedObject var model: DemoModel

    var body: some View {
        if let busy = model.busy {
            Section {
                HStack(spacing: 12) {
                    ProgressView().progressViewStyle(.circular)
                    Text(busy).font(.callout)
                }.accessibilityIdentifier("operation.progress")
            }
        }
        if let error = model.error {
            Section { Text(error).foregroundStyle(.red).accessibilityIdentifier("error.message") }
        } else if let message = model.message {
            Section { Text(message).foregroundStyle(.secondary).accessibilityIdentifier("operation.message") }
        }
    }
}

struct DemoAddressText: View {
    let value: String
    var body: some View {
        Text(value).font(.system(.footnote, design: .monospaced))
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }
}

struct DemoReceiptSection: View {
    @ObservedObject var model: DemoModel
    var body: some View {
        if let receipt = model.receipt {
            Section("最近一次提交") {
                Text(receipt.message).accessibilityIdentifier("receipt.status")
                DemoAddressText(value: receipt.hash).accessibilityIdentifier("receipt.hash")
                Text(receipt.endpoint.absoluteString).font(.caption).foregroundStyle(.secondary)
                Button("按哈希查询交易") { Task { await model.queryReceipt() } }
                    .accessibilityIdentifier("receipt.query").disabled(model.busy != nil)
                if let result = model.receiptQuery {
                    Text(result).font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("receipt.queryResult")
                }
            }
        }
    }
}

extension View {
    func demoKeyboardToolbar() -> some View {
        scrollDismissesKeyboard(.immediately)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("收起键盘") {
                        UIApplication.shared.sendAction(
                            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }.accessibilityIdentifier("keyboard.done")
                }
            }
    }
}
