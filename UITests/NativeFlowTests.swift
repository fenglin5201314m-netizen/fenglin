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
    func testNativeHomeSidebarAndSettings() throws {
        XCTAssertTrue(app.staticTexts["今天想构建什么？"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.textFields["消息草稿"].exists || app.textViews["消息草稿"].exists)
        XCTAssertTrue(app.staticTexts["API 对话 · Codex 引擎待接入"].exists)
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
