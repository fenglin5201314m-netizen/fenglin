import XCTest

final class NativeFlowTests: XCTestCase {
    private let app = XCUIApplication()
    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launch()
    }
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways
        add(attachment)
    }
    func testProviderCardsAndConfigurationDraft() throws {
        XCTAssertTrue(app.buttons["打开对话与项目"].waitForExistence(timeout: 10))
        app.buttons["打开对话与项目"].tap()
        app.buttons["设置"].tap()
        let providerEntry = app.buttons["settings.providers"]
        XCTAssertTrue(providerEntry.waitForExistence(timeout: 5))
        providerEntry.tap()
        XCTAssertTrue(app.buttons["providers.add"].waitForExistence(timeout: 5))
        capture("06-provider-cards-dark")
        app.buttons["providers.add"].tap()
        XCTAssertTrue(app.textFields["provider.label"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.secureTextFields["provider.key"].exists)
        XCTAssertTrue(app.textFields["provider.baseURL"].exists)
        XCTAssertTrue(app.switches["provider.appendV1"].exists)
        capture("07-provider-editor-dark")
        app.swipeUp()
        XCTAssertTrue(app.textFields["provider.model"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["provider.save"].exists)
        XCTAssertFalse(app.buttons["provider.save"].isEnabled)
        capture("08-provider-model-and-save-dark")
        app.buttons["关闭配置"].tap()
        XCTAssertTrue(app.buttons["providers.add"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["核对并保存"].exists)
    }
    func testNativeHomeSidebarAndSettings() throws {
        XCTAssertTrue(app.staticTexts["今天想构建什么？"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.textFields["消息草稿"].exists || app.textViews["消息草稿"].exists)
        XCTAssertTrue(app.buttons["API 对话 · Codex 引擎待接入"].exists)
        capture("01-native-home-light")

        app.buttons["打开对话与项目"].tap()
        XCTAssertTrue(app.staticTexts["最近对话"].waitForExistence(timeout: 5))
        capture("02-native-sidebar")
        app.buttons["设置"].tap()
        XCTAssertTrue(app.staticTexts["模型连接"].waitForExistence(timeout: 5))
        capture("03-native-settings")
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["今天想构建什么？"].waitForExistence(timeout: 5))

        app.buttons["打开对话与项目"].tap()
        XCTAssertTrue(app.buttons["项目与文件"].waitForExistence(timeout: 5))
        app.buttons["项目与文件"].tap()
        XCTAssertTrue(app.buttons["选择文件夹"].waitForExistence(timeout: 5))
        capture("04-native-projects")
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["今天想构建什么？"].waitForExistence(timeout: 5))
        app.buttons["新对话"].tap()
        app.buttons["打开对话与项目"].tap()
        XCTAssertTrue(app.staticTexts["最近对话"].waitForExistence(timeout: 5))
        capture("05-native-sessions")
    }
}
