import XCTest

/// 当前信息架构（成绩 / 错题本 / 我的）下的 UI 测试辅助方法。
enum UITestSupport {
    static let temporaryExamName = "UI验收临时场次"

    /// 启动 App；`scenario` 非空时走隔离数据目录（不读取真实 Keychain / 本机库）。
    static func launch(_ app: XCUIApplication, scenario: String? = nil, run: String? = nil,
                       readOnly: Bool = false, textSize: String? = nil) {
        var arguments: [String] = []
        if let textSize { arguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        if let scenario {
            arguments.insert("--isolated-ui", at: 0)
            app.launchEnvironment["XIAOXIAN_UI_RUN"] = run ?? UUID().uuidString
            app.launchEnvironment["XIAOXIAN_UI_SCENARIO"] = scenario
        }
        if readOnly { arguments.append("--isolated-read-only") }
        app.launchArguments = arguments
        app.launch()
    }

    static func tab(_ app: XCUIApplication, _ title: String, timeout: TimeInterval = 20) {
        let button = app.tabBars.buttons[title]
        XCTAssertTrue(button.waitForExistence(timeout: timeout), "缺少底部 tab：\(title)")
        button.tap()
    }

    static func selectMode(_ app: XCUIApplication, _ title: String) {
        let option = app.segmentedControls.buttons[title]
        if option.waitForExistence(timeout: 6) { option.tap(); return }
        // 辅助功能字号下分段控件会换成胶囊按钮。
        let chip = app.buttons[title]
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "成绩页缺少「\(title)」切换")
        chip.tap()
    }

    @discardableResult
    static func scrollToHittable(_ element: XCUIElement, in app: XCUIApplication,
                                 up: Bool = true, maxSwipes: Int = 25) -> Bool {
        if element.exists && element.isHittable { return true }
        let scroller = app.scrollViews.firstMatch
        for _ in 0..<maxSwipes {
            if element.exists && element.isHittable { return true }
            // 元素在屏幕下方就向上滚，在上方就向下滚，避免滚反方向。
            // 离屏元素可能返回 inf/0 的无效 frame，此时退回调用方指定的方向。
            let frame = element.frame
            let hasUsableFrame = frame.width > 0 && frame.height > 0
                && frame.origin.x.isFinite && frame.origin.y.isFinite
            let scrollUp = hasUsableFrame ? frame.midY > app.frame.midY : up
            if scroller.exists { if scrollUp { scroller.swipeUp() } else { scroller.swipeDown() } }
            else if scrollUp { app.swipeUp() } else { app.swipeDown() }
        }
        return element.exists && element.isHittable
    }

    static func examGroup(_ app: XCUIApplication, name: String) -> XCUIElement {
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
    }

    /// 从考试详情删除当前场次（“更多”→“删除考试”→确认）。
    static func deleteCurrentExam(_ app: XCUIApplication) {
        let more = app.buttons["更多"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        let menuDelete = app.buttons["删除考试"]
        XCTAssertTrue(menuDelete.waitForExistence(timeout: 5))
        menuDelete.tap()
        let confirm = app.sheets.buttons["删除考试"]
        if confirm.waitForExistence(timeout: 3) { confirm.tap() }
        else { app.buttons["删除考试"].tap() }
    }

    /// 从成绩列表打开第一张试卷的详情页。
    @discardableResult
    static func openFirstPaperDetail(_ app: XCUIApplication) -> Bool {
        var paper = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "results-paper-")).firstMatch
        if !paper.waitForExistence(timeout: 12) {
            // 成绩行使用 children: .combine，退回到按行内容定位。
            paper = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "原始分")).firstMatch
        }
        guard paper.waitForExistence(timeout: 15) else { return false }
        paper.tap()
        return app.navigationBars["试卷详情"].waitForExistence(timeout: 10)
    }

    /// 清空输入框后重新输入（用于改名等场景）。
    static func replaceText(_ field: XCUIElement, with text: String) {
        field.tap()
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let current = (field.value as? String) ?? ""
        if !current.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        field.typeText(text)
    }

    /// 取输入控件：`TextField(axis: .vertical)` 在部分系统版本会暴露成 textView，
    /// 统一按 identifier 在任意后代类型里查找。
    @MainActor
    static func textEntry(_ app: XCUIApplication, identifier: String) -> XCUIElement {
        let textField = app.textFields[identifier]
        if textField.exists { return textField }
        let textView = app.textViews[identifier]
        if textView.exists { return textView }
        return app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    static func tapNextPageButton(_ app: XCUIApplication) {
        let button = app.buttons["下一步"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
    }
}