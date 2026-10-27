import Foundation
import OntSDK
import SwiftUI

@main
@MainActor
struct OntologyDemoApp: App {
    private let setup: Result<(model: DemoModel, cleanupNamespace: String?), any Error>

    init() {
        setup = Result {
            let base = Bundle.main.bundleIdentifier ?? "org.ontsdk.demo.wallet"
            var service = base + ".wallets.v1"
            var preferences = UserDefaults.standard
            var endpoint: String?
            var cleanupNamespace: String?
            #if DEBUG && targetEnvironment(simulator)
                let environment = ProcessInfo.processInfo.environment
                if ProcessInfo.processInfo.arguments.contains("--ui-testing"),
                    let namespace = environment["ONT_DEMO_TEST_NAMESPACE"], UUID(uuidString: namespace) != nil
                {
                    service += ".tests." + namespace
                    guard let testPreferences = UserDefaults(suiteName: service) else {
                        throw DemoFailure.operationInProgress
                    }
                    preferences = testPreferences
                    endpoint = environment["ONT_DEMO_TEST_RPC_URL"]
                    if ProcessInfo.processInfo.arguments.contains("--cleanup-test-wallet") {
                        cleanupNamespace = namespace
                    }
                }
            #endif
            let configuration = try KeychainWalletConfiguration(service: service)
            let wallet = try DemoWalletService(configuration: configuration)
            return (DemoModel(service: wallet, preferences: preferences, initialEndpoint: endpoint), cleanupNamespace)
        }
    }

    var body: some Scene {
        WindowGroup {
            switch setup {
            case .success(let setup): DemoRootView(model: setup.model, cleanupNamespace: setup.cleanupNamespace)
            case .failure:
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                    Text("Demo 初始化失败").font(.headline)
                    Text("请检查应用配置。现有钱包数据未更改。").foregroundStyle(.secondary)
                }.padding(24)
            }
        }
    }
}
