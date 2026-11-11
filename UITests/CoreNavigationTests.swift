import XCTest

/// 使用保留的模拟器会话与真实本机数据；不退出登录，不修改学校成绩。
final class CoreNavigationTests: XCTestCase {
    @MainActor
    func testCoreTabsAccessibilityAudit() throws {
        let app = XCUIApplication()
        UITestSupport.launch(app)
        XCTAssertTrue(app.tabBars.buttons["成绩"].waitForExistence(timeout: 25))
        for tab in ["成绩", "错题本", "我的"] {
            UITestSupport.tab(app, tab)
            try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .textClipped, .trait]) { issue in
                XCTFail("AUDIT tab=\(tab) type=\(issue.auditType.rawValue) elementType=\(String(describing: issue.element?.elementType.rawValue)) id=\(issue.element?.identifier ?? "none") label=\(issue.element?.label ?? "none") frame=\(String(describing: issue.element?.frame))")
                return false
            }
        }
    }

    @MainActor
    func testLandscapeTabsAccessibilityAndReturnToPortrait() throws {
        let app = XCUIApplication()
        UITestSupport.launch(app)
        XCTAssertTrue(app.tabBars.buttons["成绩"].waitForExistence(timeout: 25))
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertGreaterThan(app.frame.width, app.frame.height, "App must actually rotate")
        for tab in ["成绩", "错题本", "我的"] {
            let button = app.tabBars.buttons[tab]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            button.tap()
            try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .textClipped, .trait]) { issue in
                XCTFail("LAND-AUDIT tab=\(tab) type=\(issue.auditType.rawValue) elementType=\(String(describing: issue.element?.elementType.rawValue)) id=\(issue.element?.identifier ?? "none") label=\(issue.element?.label ?? "none") frame=\(String(describing: issue.element?.frame))")
                return false
            }
        }
    }

    @MainActor
    func testCreateExamFormAccessibilityAndCancel() throws {
        let app = XCUIApplication()
        UITestSupport.launch(app)
        UITestSupport.tab(app, "成绩")
        UITestSupport.selectMode(app, "按考试")
        app.buttons["新建考试"].tap()
        let firstPaper = app.buttons["create-paper-0"]
        XCTAssertTrue(firstPaper.waitForExistence(timeout: 10))
        firstPaper.tap()
        XCTAssertEqual(firstPaper.value as? String, "已选择")
        UITestSupport.tapNextPageButton(app)
        let name = app.textFields["考试名称"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .textClipped, .trait]) { issue in
            XCTFail("FORM type=\(issue.auditType.rawValue) elementType=\(String(describing: issue.element?.elementType.rawValue)) id=\(issue.element?.identifier ?? "none") label=\(issue.element?.label ?? "none") frame=\(String(describing: issue.element?.frame))")
            return false
        }
        app.buttons["取消"].tap()
        XCTAssertTrue(app.segmentedControls.buttons["按考试"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testDetailAndStorageAccessibilityAudit() throws {
        let app = XCUIApplication()
        UITestSupport.launch(app)
        UITestSupport.tab(app, "成绩")
        XCTAssertTrue(UITestSupport.openFirstPaperDetail(app))
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .textClipped, .trait]) { issue in
            XCTFail("DETAIL-AUDIT type=\(issue.auditType.rawValue) elementType=\(String(describing: issue.element?.elementType.rawValue)) id=\(issue.element?.identifier ?? "none") label=\(issue.element?.label ?? "none") frame=\(String(describing: issue.element?.frame))")
            return false
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()
        UITestSupport.tab(app, "我的")
        let storage = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "本机存储")).firstMatch
        XCTAssertTrue(UITestSupport.scrollToHittable(storage, in: app))
        storage.tap()
        XCTAssertTrue(app.navigationBars["本机存储"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "已保存")).firstMatch.exists)
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .textClipped, .trait]) { issue in
            XCTFail("STORAGE-AUDIT type=\(issue.auditType.rawValue) elementType=\(String(describing: issue.element?.elementType.rawValue)) id=\(issue.element?.identifier ?? "none") label=\(issue.element?.label ?? "none") frame=\(String(describing: issue.element?.frame))")
            return false
        }
    }

    @MainActor
    func testCleanupTemporaryExam() throws {
        let app = XCUIApplication()
        UITestSupport.launch(app)
        UITestSupport.tab(app, "成绩")
        UITestSupport.selectMode(app, "按考试")
        let group = UITestSupport.examGroup(app, name: UITestSupport.temporaryExamName)
        if group.waitForExistence(timeout: 3) {
            group.tap()
            XCTAssertTrue(app.navigationBars[UITestSupport.temporaryExamName].waitForExistence(timeout: 10))
            UITestSupport.deleteCurrentExam(app)
        }
        XCTAssertTrue(app.buttons["新建考试"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts[UITestSupport.temporaryExamName].exists)
    }

    @MainActor
    func testTemporaryExamSaveRanksRestartAndDelete() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        UITestSupport.launch(app)
        UITestSupport.tab(app, "成绩")
        UITestSupport.selectMode(app, "按考试")

        // 清理可能残留的临时场次。
        let stale = UITestSupport.examGroup(app, name: UITestSupport.temporaryExamName)
        if stale.waitForExistence(timeout: 3) {
            stale.tap()
            XCTAssertTrue(app.navigationBars[UITestSupport.temporaryExamName].waitForExistence(timeout: 10))
            UITestSupport.deleteCurrentExam(app)
            XCTAssertTrue(app.buttons["新建考试"].waitForExistence(timeout: 5))
        }

        app.buttons["新建考试"].tap()
        XCTAssertTrue(app.buttons["create-paper-0"].waitForExistence(timeout: 10))
        for index in 0..<9 {
            let row = app.buttons["create-paper-\(index)"]
            XCTAssertTrue(UITestSupport.scrollToHittable(row, in: app), "第 \(index) 张试卷应可选")
            row.tap()
            XCTAssertEqual(row.value as? String, "已选择", "第 \(index) 张试卷选中状态")
        }
        XCTAssertTrue(app.staticTexts["选择试卷 · 9 张"].waitForExistence(timeout: 3))
        UITestSupport.tapNextPageButton(app)
        let name = app.textFields["考试名称"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(UITestSupport.temporaryExamName)
        app.buttons["创建"].tap()

        let created = UITestSupport.examGroup(app, name: UITestSupport.temporaryExamName)
        XCTAssertTrue(created.waitForExistence(timeout: 10))
        created.tap()
        XCTAssertTrue(app.navigationBars[UITestSupport.temporaryExamName].waitForExistence(timeout: 10))

        let total = app.staticTexts["exam-total"]
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        XCTAssertEqual(total.label, "尚未选择计入的试卷")

        // 把 9 张卷全部勾选计入总分。
        let includes = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "exam-include-"))
        for _ in 0..<9 {
            guard let row = includes.allElementsBoundByIndex.first(where: { $0.exists && $0.value as? String == "未计入" }) else { break }
            XCTAssertTrue(UITestSupport.scrollToHittable(row, in: app), "计入总分开关应可见")
            row.tap()
        }
        XCTAssertNotEqual(total.label, "尚未选择计入的试卷")
        let includedLabel = total.label

        // 取消一张再恢复，总分应变化。
        if let first = includes.allElementsBoundByIndex.first(where: { $0.exists && $0.value as? String == "已计入" }) {
            XCTAssertTrue(UITestSupport.scrollToHittable(first, in: app))
            first.tap()
            XCTAssertNotEqual(total.label, includedLabel)
            first.tap()
            XCTAssertEqual(total.label, includedLabel)
        }

        // 填写班级排名并保存。
        let classRank = app.textFields["班级排名"]
        XCTAssertTrue(UITestSupport.scrollToHittable(classRank, in: app, up: false))
        classRank.tap()
        classRank.typeText("8")
        app.buttons["完成"].tap()
        app.buttons["保存"].tap()
        XCTAssertTrue(app.navigationBars[UITestSupport.temporaryExamName].waitForExistence(timeout: 5))

        // 重启后考试与手填排名仍在。
        app.terminate()
        UITestSupport.launch(app)
        UITestSupport.tab(app, "成绩")
        UITestSupport.selectMode(app, "按考试")
        let reopened = UITestSupport.examGroup(app, name: UITestSupport.temporaryExamName)
        XCTAssertTrue(reopened.waitForExistence(timeout: 10))
        reopened.tap()
        XCTAssertTrue(app.navigationBars[UITestSupport.temporaryExamName].waitForExistence(timeout: 10))
        XCTAssertEqual(app.textFields["班级排名"].value as? String, "8")
        XCTAssertEqual(app.staticTexts["exam-total"].label, includedLabel)

        UITestSupport.deleteCurrentExam(app)
        XCTAssertTrue(app.buttons["新建考试"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts[UITestSupport.temporaryExamName].exists)
    }

    @MainActor
    func testCachedPaperReaderPagingAndReturn() throws {
        let app = XCUIApplication()
        UITestSupport.launch(app)
        UITestSupport.tab(app, "成绩")
        XCTAssertTrue(UITestSupport.openFirstPaperDetail(app))

        let originalTab = app.buttons["原卷"]
        XCTAssertTrue(UITestSupport.scrollToHittable(originalTab, in: app))
        originalTab.tap()
        let open = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "打开原卷")).firstMatch
        XCTAssertTrue(UITestSupport.scrollToHittable(open, in: app))
        open.tap()

        XCTAssertTrue(app.buttons["下一页"].waitForExistence(timeout: 8))
        let reader = app.scrollViews["original-paper-zoom"].firstMatch
        XCTAssertTrue(reader.waitForExistence(timeout: 5))
        func zoomPercent() throws -> Double {
            let value = try XCTUnwrap(reader.value as? String)
            return try XCTUnwrap(Double(value.replacingOccurrences(of: "%", with: "")))
        }
        let initial = try zoomPercent()
        reader.pinch(withScale: 2, velocity: 1)
        let enlarged = try zoomPercent()
        XCTAssertGreaterThan(enlarged, initial + 20)
        reader.pinch(withScale: 0.5, velocity: -1)
        XCTAssertLessThan(try zoomPercent(), enlarged - 20)

        app.buttons["下一页"].tap()
        XCTAssertTrue(app.navigationBars["第 2 页 · 共 2 页"].waitForExistence(timeout: 5))
        app.buttons["上一页"].tap()
        XCTAssertTrue(app.navigationBars["第 1 页 · 共 2 页"].waitForExistence(timeout: 5))
        app.buttons["完成"].tap()
        XCTAssertTrue(app.navigationBars["试卷详情"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testPreservedAccountCoreNavigation() throws {
        let app = XCUIApplication()
        UITestSupport.launch(app)
        XCTAssertTrue(app.tabBars.buttons["成绩"].waitForExistence(timeout: 25))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "成绩记录")).firstMatch.exists)

        let search = UITestSupport.textEntry(app, identifier: "results-search")
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap()
        search.typeText("不存在的验收标题")
        XCTAssertTrue(app.staticTexts["没有匹配的成绩"].waitForExistence(timeout: 5))
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "不存在的验收标题".count) + "\n")

        UITestSupport.selectMode(app, "按考试")
        XCTAssertTrue(app.buttons["新建考试"].waitForExistence(timeout: 8))
        app.buttons["新建考试"].tap()
        XCTAssertTrue(app.buttons["create-paper-0"].waitForExistence(timeout: 8))
        app.buttons["取消"].tap()

        UITestSupport.tab(app, "我的")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "学校账号已连接")).firstMatch.waitForExistence(timeout: 8))
        let storage = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "本机存储")).firstMatch
        XCTAssertTrue(UITestSupport.scrollToHittable(storage, in: app))
        storage.tap()
        XCTAssertTrue(app.navigationBars["本机存储"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == '暂停后台补齐' OR label == '继续后台补齐'")).firstMatch.exists)
    }
}