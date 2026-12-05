import XCTest

final class NativeFlowTests: XCTestCase {
    private let app = XCUIApplication()
    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launchArguments = []
        app.launch()
    }
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways
        add(attachment)
    }
    private func reveal(_ element: XCUIElement) {
        for _ in 0..<7 {
            if element.exists && element.isHittable { return }
            app.scrollViews.firstMatch.swipeUp()
        }
    }
    func testAttachmentMenuSkillsAndManualFileFallback() throws {
        XCTAssertTrue(app.buttons["添加附件"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.navigationBars["codex"].exists)
        let add = app.buttons["添加附件"]
        let frame = add.frame
        XCTAssertTrue(frame.width >= 40 && frame.height >= 40)
        XCTAssertTrue(app.frame.contains(frame))
        capture("13a-codex-home-before-attachment-menu")
        // Native Menu AX scroll-to-visible can fail for a safeAreaInset button;
        // tap its verified on-screen center, then require the real menu to appear.
        add.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["添加文件"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["选择照片和视频"].exists)
        capture("13-codex-attachment-menu")
        // Close the native menu with an explicit selection, then cancel the picker.
        app.buttons["添加文件"].tap()
        let cancel = app.buttons.matching(NSPredicate(format: "label == '取消' OR label == 'Cancel'")).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        capture("14-system-file-picker")
        cancel.tap()
        XCTAssertTrue(app.buttons["添加附件"].waitForExistence(timeout: 5))
        app.buttons["打开对话与项目"].tap()
        app.buttons["设置"].tap()
        let skills = app.buttons["settings.skills"]
        XCTAssertTrue(skills.waitForExistence(timeout: 5))
        skills.tap()
        XCTAssertTrue(app.staticTexts["本版支持技能指令，不支持可执行插件"].waitForExistence(timeout: 5))
        capture("15-skills-import-default-off")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let files = app.buttons["settings.fileAccess"]
        XCTAssertTrue(files.waitForExistence(timeout: 5))
        files.tap()
        XCTAssertTrue(app.buttons["手动选择文件"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["files.manualPath"].exists)
        capture("16-manual-file-selection-fallback")
    }
    func testModelsFetchSearchAndSelectionWithOfflineFixture() throws {
        app.terminate()
        app.launchArguments = ["--model-catalog-ui-fixture"]
        app.launch()
        XCTAssertTrue(app.buttons["打开对话与项目"].waitForExistence(timeout: 10))
        app.buttons["打开对话与项目"].tap()
        app.buttons["设置"].tap()
        app.buttons["settings.providers"].tap()
        app.buttons["providers.add"].tap()
        let label = app.textFields["provider.label"]
        XCTAssertTrue(label.waitForExistence(timeout: 5))
        label.tap(); label.typeText("Offline UI test")
        let done = app.buttons["provider.dismissKeyboard"]
        if done.exists { done.tap() }
        let key = app.secureTextFields["provider.key"]
        key.tap(); key.typeText("ui-fixture-key")
        if done.exists { done.tap() }
        let address = app.textFields["provider.baseURL"]
        reveal(address); address.tap()
        let focused = NSPredicate(format: "hasKeyboardFocus == true")
        expectation(for: focused, evaluatedWith: address)
        waitForExpectations(timeout: 5)
        address.typeText("https://catalog-fixture.invalid/v1")
        let dismissKeyboard = app.buttons["provider.dismissKeyboard"]
        if dismissKeyboard.exists { dismissKeyboard.tap() }
        app.scrollViews.firstMatch.swipeUp()
        let fetch = app.buttons["provider.fetchModels"]
        reveal(fetch)
        XCTAssertTrue(fetch.isEnabled)
        fetch.tap()
        XCTAssertTrue(app.alerts["确认获取服务商模型"].waitForExistence(timeout: 5))
        capture("09-model-catalog-consent-fixture")
        app.alerts.buttons["取消"].tap()
        XCTAssertFalse(app.buttons["provider.chooseModel"].exists)
        fetch.tap(); app.alerts.buttons["确认获取"].tap()
        let choose = app.buttons["provider.chooseModel"]
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        reveal(choose); choose.tap()
        let search = app.textFields["models.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        capture("10-model-picker-offline-fixture")
        search.tap(); search.typeText("beta")
        XCTAssertTrue(app.buttons["models.row.uitest-model-beta"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["models.row.uitest-model-alpha"].exists)
        capture("11-model-search-offline-fixture")
        app.buttons["models.row.uitest-model-beta"].tap()
        let model = app.textFields["provider.model"]
        XCTAssertTrue(model.waitForExistence(timeout: 5))
        XCTAssertEqual(model.value as? String, "uitest-model-beta")
        capture("12-model-selected-draft-offline-fixture")
        app.buttons["关闭配置"].tap()
        XCTAssertTrue(app.buttons["providers.add"].waitForExistence(timeout: 5))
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
