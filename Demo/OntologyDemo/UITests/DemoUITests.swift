import Foundation
import XCTest

final class OntologyDemoUITests: XCTestCase {
    @MainActor
    func testAccountKeychainBalancesSigningAndExplicitBroadcast() async throws {
        let endpoint = try XCTUnwrap(ProcessInfo.processInfo.environment["ONT_DEMO_TEST_RPC_URL"])
        let base = try XCTUnwrap(URL(string: endpoint))
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"]
        app.launchEnvironment["ONT_DEMO_TEST_NAMESPACE"] =
            ProcessInfo.processInfo.environment["ONT_DEMO_TEST_NAMESPACE"] ?? UUID().uuidString
        app.launchEnvironment["ONT_DEMO_TEST_RPC_URL"] = endpoint
        app.launch()
        let generate = app.buttons["wallet.generate"]
        XCTAssertTrue(generate.waitForExistence(timeout: 20))
        tap(generate, app: app)
        let address = app.staticTexts["wallet.address"]
        XCTAssertTrue(address.waitForExistence(timeout: 30))
        // Pinned Go fixture: Tests/OntMigrationTests/Fixtures/hd.json, vector 0.
        let publicPhrase =
            "abandon amount liar amount expire adjust cage candy arch gather drum buyer"
        tap(app.buttons["wallet.importMnemonic"], app: app)
        let phraseInput = app.secureTextFields["mnemonic.input"]
        tap(phraseInput, app: app)
        phraseInput.typeText(publicPhrase)
        done(app)
        tap(app.buttons["mnemonic.import"], app: app)
        await fulfillment(
            of: [
                XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "label CONTAINS %@", "已导入账户"),
                    object: app.staticTexts["operation.message"])
            ], timeout: 30)
        tap(app.buttons["mnemonic.close"], app: app)
        let originalAddress = address.label
        XCTAssertEqual(originalAddress, "AKnpoVophSQuTrnmS6Rr7Kdz3vGxCrDGSK")
        let password = app.secureTextFields["wallet.password"]
        tap(password, app: app)
        password.typeText("demo-public-test-password")
        done(app)
        tap(app.buttons["wallet.save"], app: app)
        let status = app.staticTexts["wallet.status"]
        let saved = NSPredicate(format: "label == %@", "已保存至 Keychain")
        await fulfillment(of: [XCTNSPredicateExpectation(predicate: saved, object: status)], timeout: 150)
        attach(app, name: "wallet-saved")
        app.terminate()
        app.launch()
        XCTAssertTrue(address.waitForExistence(timeout: 30))
        XCTAssertEqual(address.label, originalAddress)
        XCTAssertEqual(status.label, "已保存至 Keychain")
        tap(app.buttons["wallet.exportMnemonic"], app: app)
        let exportPassword = app.secureTextFields["mnemonic.password"]
        tap(exportPassword, app: app)
        exportPassword.typeText("wrong")
        done(app)
        tap(app.buttons["mnemonic.export"], app: app)
        XCTAssertTrue(app.staticTexts["error.message"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.staticTexts["mnemonic.phrase"].exists)
        tap(exportPassword, app: app)
        exportPassword.typeText("demo-public-test-password")
        done(app)
        tap(app.buttons["mnemonic.export"], app: app)
        let revealed = app.staticTexts["mnemonic.phrase"]
        XCTAssertTrue(revealed.waitForExistence(timeout: 150))
        XCTAssertEqual(revealed.label, publicPhrase)
        tap(app.buttons["mnemonic.close"], app: app)
        tap(app.buttons["wallet.exportMnemonic"], app: app)
        XCTAssertFalse(app.staticTexts["mnemonic.phrase"].exists)
        tap(app.buttons["mnemonic.close"], app: app)
        tap(app.buttons["wallet.refreshBalances"], app: app)
        let ong = app.staticTexts["balance.ong"]
        await fulfillment(
            of: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "1.5"), object: ong)],
            timeout: 30)
        XCTAssertEqual(app.staticTexts["balance.ont"].label, "42")
        attach(app, name: "balances")
        app.buttons["节点"].firstMatch.tap()
        tap(app.buttons["node.check"], app: app)
        XCTAssertTrue(app.staticTexts["node.description"].waitForExistence(timeout: 30))
        app.buttons["转账"].firstMatch.tap()
        let recipient = app.textFields["transfer.recipient"]
        tap(recipient, app: app)
        recipient.typeText(originalAddress)
        done(app)
        let amount = app.textFields["transfer.amount"]
        tap(amount, app: app)
        amount.typeText("1000")
        done(app)
        tap(app.buttons["transfer.prepare"], app: app)
        reveal(app.staticTexts["review.hash"], app: app)
        XCTAssertTrue(app.staticTexts["review.hash"].waitForExistence(timeout: 20))
        var hash = app.staticTexts["review.hash"].label
        var values = try await metrics(base)
        XCTAssertEqual(values["broadcasts"], 0)
        tap(app.buttons["review.preExecute"], app: app)
        let signingPassword = app.secureTextFields["review.password"]
        tap(signingPassword, app: app)
        signingPassword.typeText("wrong")
        done(app)
        tap(app.buttons["review.sign"], app: app)
        XCTAssertTrue(app.staticTexts["error.message"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.staticTexts["review.signed"].exists)
        tap(signingPassword, app: app)
        signingPassword.typeText("demo-public-test-password")
        done(app)
        tap(app.buttons["review.sign"], app: app)
        XCTAssertTrue(app.staticTexts["review.signed"].waitForExistence(timeout: 150))
        values = try await metrics(base)
        XCTAssertEqual(values["broadcasts"], 0)
        attach(app, name: "signed-not-broadcast")
        tap(app.buttons["review.broadcast"], app: app)
        XCTAssertTrue(app.alerts["确认广播这笔交易？"].waitForExistence(timeout: 10))
        values = try await metrics(base)
        XCTAssertEqual(values["broadcasts"], 0)
        var arm = URLRequest(url: base.appendingPathComponent("arm"))
        arm.httpMethod = "POST"
        let (_, response) = try await URLSession.shared.data(for: arm)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        app.alerts.buttons["确认广播"].tap()
        let receipt = app.staticTexts["receipt.status"].firstMatch
        reveal(receipt, app: app)
        await fulfillment(
            of: [
                XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "节点已接收"), object: receipt)
            ], timeout: 30)
        XCTAssertFalse(app.buttons["review.broadcast"].isEnabled)
        values = try await metrics(base)
        XCTAssertEqual(values["broadcasts"], 1)
        XCTAssertEqual(values["goVerifiedTransactions"], 1)
        XCTAssertEqual(values["forbiddenBroadcasts"], 0)
        tap(app.buttons["receipt.query"].firstMatch, app: app)
        XCTAssertTrue(app.staticTexts["receipt.queryResult"].waitForExistence(timeout: 30))
        XCTAssertEqual(app.staticTexts["receipt.hash"].firstMatch.label, hash)
        attach(app, name: "broadcast-receipt")
        tap(app.buttons["review.finish"], app: app)
        app.terminate()
        app.launch()
        app.buttons["转账"].firstMatch.tap()
        reveal(app.staticTexts["receipt.hash"], app: app)
        XCTAssertTrue(app.staticTexts["receipt.hash"].waitForExistence(timeout: 20))
        XCTAssertEqual(app.staticTexts["receipt.hash"].label, hash)

        app.buttons["ONT ID"].firstMatch.tap()
        tap(app.buttons["ontid.generate"], app: app)
        let identityField = app.textFields["ontid.identity"]
        await fulfillment(
            of: [
                XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "value BEGINSWITH %@", "did:ont:"), object: identityField)
            ], timeout: 20)
        let identity = try XCTUnwrap(identityField.value as? String)
        tap(app.buttons["ontid.query"], app: app)
        let identityStatus = app.staticTexts["ontid.status"]
        await fulfillment(
            of: [
                XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "label CONTAINS %@", "未查到有效注册文档"), object: identityStatus)
            ], timeout: 30)
        tap(app.buttons["ontid.prepare"], app: app)
        XCTAssertTrue(app.staticTexts["review.identity"].waitForExistence(timeout: 20))
        XCTAssertEqual(app.staticTexts["review.identity"].label, identity)
        reveal(app.staticTexts["review.hash"], app: app)
        hash = app.staticTexts["review.hash"].label
        tap(app.buttons["review.preExecute"], app: app)
        tap(signingPassword, app: app)
        signingPassword.typeText("demo-public-test-password")
        done(app)
        tap(app.buttons["review.sign"], app: app)
        XCTAssertTrue(app.staticTexts["review.signed"].waitForExistence(timeout: 150))
        values = try await metrics(base)
        XCTAssertEqual(values["broadcasts"], 1)
        XCTAssertEqual(values["registrations"], 0)
        attach(app, name: "ontid-signed-not-broadcast")
        tap(app.buttons["review.broadcast"], app: app)
        XCTAssertTrue(app.alerts["确认广播这笔交易？"].waitForExistence(timeout: 10))
        values = try await metrics(base)
        XCTAssertEqual(values["broadcasts"], 1)
        app.alerts.buttons["取消"].tap()
        values = try await metrics(base)
        XCTAssertEqual(values["registrations"], 0)
        tap(app.buttons["review.broadcast"], app: app)
        let (_, registrationArmResponse) = try await URLSession.shared.data(for: arm)
        XCTAssertEqual((registrationArmResponse as? HTTPURLResponse)?.statusCode, 200)
        app.alerts.buttons["确认广播"].tap()
        reveal(receipt, app: app)
        await fulfillment(
            of: [
                XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "label CONTAINS %@", "节点已接收"), object: receipt)
            ], timeout: 30)
        values = try await metrics(base)
        XCTAssertEqual(values["broadcasts"], 2)
        XCTAssertEqual(values["registrations"], 1)
        XCTAssertEqual(values["goVerifiedTransactions"], 2)
        XCTAssertEqual(values["forbiddenBroadcasts"], 0)
        tap(app.buttons["receipt.query"].firstMatch, app: app)
        XCTAssertTrue(app.staticTexts["receipt.queryResult"].waitForExistence(timeout: 30))
        XCTAssertEqual(app.staticTexts["receipt.hash"].firstMatch.label, hash)
        tap(app.buttons["review.finish"], app: app)
        tap(app.buttons["ontid.query"], app: app)
        await fulfillment(
            of: [
                XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "label == %@", "已查询到有效注册文档"), object: identityStatus)
            ], timeout: 30)
        attach(app, name: "ontid-registered-local-peer")

        app.buttons["钱包"].firstMatch.tap()
        tap(app.buttons["wallet.delete"], app: app)
        let deletion = app.alerts["确认删除钱包？"]
        XCTAssertTrue(deletion.waitForExistence(timeout: 10))
        deletion.buttons["取消"].tap()
        app.terminate()
        app.launch()
        XCTAssertTrue(address.waitForExistence(timeout: 30))
        XCTAssertEqual(address.label, originalAddress)
        app.buttons["转账"].firstMatch.tap()
        reveal(app.staticTexts["receipt.hash"], app: app)
        XCTAssertEqual(app.staticTexts["receipt.hash"].label, hash)
        app.buttons["钱包"].firstMatch.tap()
        tap(app.buttons["wallet.delete"], app: app)
        XCTAssertTrue(deletion.waitForExistence(timeout: 10))
        deletion.buttons["确认删除"].tap()
        await fulfillment(
            of: [
                XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "label CONTAINS %@", "钱包、节点配置和交易记录已删除"),
                    object: app.staticTexts["operation.message"])
            ], timeout: 30)
        app.terminate()
        // Do not re-inject the original test endpoint after deleting settings.
        app.launchEnvironment.removeValue(forKey: "ONT_DEMO_TEST_RPC_URL")
        app.launch()
        XCTAssertTrue(app.staticTexts["wallet.empty"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["wallet.generate"].isEnabled)
        XCTAssertFalse(app.staticTexts["wallet.address"].exists)
        app.buttons["ONT ID"].firstMatch.tap()
        let deletedIdentityValue = app.textFields["ontid.identity"].value as? String
        XCTAssertTrue(deletedIdentityValue == "" || deletedIdentityValue == "did:ont:…")
        app.buttons["节点"].firstMatch.tap()
        XCTAssertFalse(app.buttons["node.check"].isEnabled)
        let endpointValue = app.textFields["node.endpoint"].value as? String
        XCTAssertTrue(endpointValue == "" || endpointValue == "HTTPS RPC 地址")
        app.buttons["转账"].firstMatch.tap()
        XCTAssertFalse(app.staticTexts["receipt.hash"].exists)
        XCTAssertFalse(app.buttons["transfer.prepare"].isEnabled)
        attach(app, name: "deleted-wallet")
    }

    @MainActor private func reveal(_ element: XCUIElement, app: XCUIApplication) {
        for _ in 0..<10 {
            if element.exists && element.isHittable { return }
            app.swipeUp()
        }
        XCTFail("Element not hittable: \(element.identifier)")
    }

    @MainActor private func tap(_ element: XCUIElement, app: XCUIApplication) {
        reveal(element, app: app)
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 15), .completed)
        element.tap()
    }

    @MainActor private func done(_ app: XCUIApplication) {
        let button = app.buttons["keyboard.done"].firstMatch
        if button.exists && button.isHittable {
            button.tap()
        } else if app.keyboards.firstMatch.exists {
            app.swipeDown()
        }
    }

    @MainActor private func attach(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor private func metrics(_ base: URL) async throws -> [String: Int] {
        let (data, response) = try await URLSession.shared.data(from: base.appendingPathComponent("metrics"))
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        let value = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return value.compactMapValues { $0 as? Int }
    }
}
