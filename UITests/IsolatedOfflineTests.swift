import XCTest

/// 隔离数据目录下的离线 / 恢复 / 管理场景。不读取真实 Keychain 与真实本机库。
final class IsolatedOfflineTests: XCTestCase {
    private let cachedPaperTitle = "示例学校 高一上学期期中考试语文试卷"
    private let legacyPaperTitle = "旧版独有数学试卷"
    private let largeText = "UICTContentSizeCategoryL"

    /// 成绩行使用 children: .combine，标题在行的合并 label 里而不是独立 staticText。
    private func waitForTitle(_ app: XCUIApplication, _ title: String, timeout: TimeInterval = 15) -> Bool {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch.waitForExistence(timeout: timeout)
    }

    private func titleExists(_ app: XCUIApplication, _ title: String) -> Bool {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch.exists
    }

    @MainActor
    func testCachedOfflineColdLaunchAndRelaunch() throws {
        let app = XCUIApplication()
        let run = UUID().uuidString
        UITestSupport.launch(app, scenario: "cached", run: run, textSize: largeText)
        XCTAssertTrue(waitForTitle(app, cachedPaperTitle))
        app.terminate()
        UITestSupport.launch(app, scenario: "cached", run: run, readOnly: true, textSize: largeText)
        XCTAssertTrue(waitForTitle(app, cachedPaperTitle))
        XCTAssertTrue(app.tabBars.buttons["成绩"].exists)
    }

    @MainActor
    func testFirstOfflineLaunchWithoutCacheExplainsNetworkRequirement() throws {
        let app = XCUIApplication()
        UITestSupport.launch(app, scenario: "empty", textSize: largeText)
        let requirement = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "首次获取成绩需要联网")).firstMatch
        XCTAssertTrue(requirement.waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "本机成绩仍可查看")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts["没有匹配的成绩"].exists)
    }

    @MainActor
    func testTeacherRevisionUpdatesExamTotalAndPreservesManualRanksAfterRelaunch() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let run = UUID().uuidString
        UITestSupport.launch(app, scenario: "revision", run: run, textSize: largeText)
        let notice = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "修订 1 张")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 20))

        UITestSupport.selectMode(app, "按考试")
        let group = UITestSupport.examGroup(app, name: "示例期中考试")
        XCTAssertTrue(group.waitForExistence(timeout: 10))
        group.tap()
        XCTAssertTrue(app.navigationBars["示例期中考试"].waitForExistence(timeout: 10))
        let total = app.staticTexts["exam-total"]
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        XCTAssertTrue(total.label.contains("109"), "老师修订后总分应为 109，实际：\(total.label)")
        XCTAssertEqual(app.textFields["班级排名"].value as? String, "8")
        XCTAssertEqual(app.textFields["年级排名"].value as? String, "80")

        app.terminate()
        UITestSupport.launch(app, scenario: "cached", run: run, readOnly: true, textSize: largeText)
        UITestSupport.selectMode(app, "按考试")
        let reopened = UITestSupport.examGroup(app, name: "示例期中考试")
        XCTAssertTrue(reopened.waitForExistence(timeout: 15))
        reopened.tap()
        XCTAssertTrue(app.staticTexts["exam-total"].label.contains("109"))
        XCTAssertEqual(app.textFields["班级排名"].value as? String, "8")
        XCTAssertEqual(app.textFields["年级排名"].value as? String, "80")
    }

    @MainActor
    func testRecoverySuccessLoadsMergedDataImmediately() throws { try verifyRecovery(fails: false) }

    @MainActor
    func testRecoveryFailureKeepsCurrentDataUsable() throws { try verifyRecovery(fails: true) }

    @MainActor
    private func verifyRecovery(fails: Bool) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let run = UUID().uuidString
        UITestSupport.launch(app, scenario: fails ? "recovery-failure" : "recovery", run: run, textSize: largeText)
        UITestSupport.tab(app, "我的")
        let restore = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "恢复旧版数据")).firstMatch
        XCTAssertTrue(UITestSupport.scrollToHittable(restore, in: app))
        restore.tap()
        let confirm = app.buttons["确认属于我并恢复"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()

        if fails {
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "恢复失败")).firstMatch.waitForExistence(timeout: 10))
        } else {
            UITestSupport.tab(app, "成绩")
            XCTAssertTrue(waitForTitle(app, legacyPaperTitle))
        }
        UITestSupport.tab(app, "成绩")
        XCTAssertTrue(waitForTitle(app, cachedPaperTitle))
        XCTAssertEqual(titleExists(app, legacyPaperTitle), !fails)
    }

    @MainActor
    func testAnonymousTabsAtAccessibilityTextSize() throws {
        let app = XCUIApplication()
        UITestSupport.launch(app, scenario: "cached",
                             textSize: "UICTContentSizeCategoryAccessibilityXXXL")
        XCTAssertTrue(app.tabBars.buttons["成绩"].waitForExistence(timeout: 15))
        for title in ["成绩", "错题本", "我的"] {
            UITestSupport.tab(app, title)
            try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .textClipped, .trait]) { issue in
                XCTFail("AUDIT tab=\(title) type=\(issue.auditType.rawValue) elementType=\(String(describing: issue.element?.elementType.rawValue)) id=\(issue.element?.identifier ?? "none") label=\(issue.element?.label ?? "none") frame=\(String(describing: issue.element?.frame)) desc=\(issue.element?.debugDescription ?? "none")")
                return false
            }
        }
    }

    @MainActor
    func testBatchAddToExistingExamAndDeletePreservesScores() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        UITestSupport.launch(app, scenario: "management", textSize: largeText)
        UITestSupport.tab(app, "成绩")
        UITestSupport.selectMode(app, "按考试")
        let group = UITestSupport.examGroup(app, name: "示例场次甲")
        XCTAssertTrue(group.waitForExistence(timeout: 10))
        group.tap()
        XCTAssertTrue(app.navigationBars["示例场次甲"].waitForExistence(timeout: 10))
        app.buttons["添加试卷"].tap()
        // List 行内的 identifier 不总是透出，按标题选择更稳。
        let candidate = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "示例待归类试卷1")).firstMatch
        XCTAssertTrue(candidate.waitForExistence(timeout: 5))
        candidate.tap()
        app.buttons["完成"].tap()
        app.buttons["保存"].tap()
        XCTAssertTrue(app.staticTexts["exam-total"].waitForExistence(timeout: 5))

        UITestSupport.deleteCurrentExam(app)
        XCTAssertTrue(app.buttons["新建考试"].waitForExistence(timeout: 8))

        UITestSupport.selectMode(app, "按试卷")
        XCTAssertTrue(waitForTitle(app, cachedPaperTitle, timeout: 10))
        XCTAssertTrue(titleExists(app, "示例待归类试卷1"))
        XCTAssertTrue(titleExists(app, "示例待归类试卷2"))
    }

    @MainActor
    func testMoveReturnAndEditExam() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        UITestSupport.launch(app, scenario: "management", textSize: largeText)
        UITestSupport.tab(app, "成绩")
        UITestSupport.selectMode(app, "按考试")
        let group = UITestSupport.examGroup(app, name: "示例场次乙")
        XCTAssertTrue(group.waitForExistence(timeout: 10))
        group.tap()
        XCTAssertTrue(app.navigationBars["示例场次乙"].waitForExistence(timeout: 10))

        app.buttons["添加试卷"].tap()
        let candidate = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "示例待归类试卷2")).firstMatch
        XCTAssertTrue(candidate.waitForExistence(timeout: 5))
        candidate.tap()
        app.buttons["完成"].tap()

        let classRank = app.textFields["班级排名"]
        XCTAssertTrue(UITestSupport.scrollToHittable(classRank, in: app))
        classRank.tap()
        classRank.typeText("8")
        app.buttons["完成"].tap()
        app.buttons["保存"].tap()
        XCTAssertTrue(app.navigationBars["示例场次乙"].waitForExistence(timeout: 5))

        let rename = app.textFields["考试名称"]
        XCTAssertTrue(UITestSupport.scrollToHittable(rename, in: app, up: false))
        UITestSupport.replaceText(rename, with: "改名后的考试")
        app.buttons["保存"].tap()

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(UITestSupport.examGroup(app, name: "改名后的考试").waitForExistence(timeout: 10))
        let reopened = UITestSupport.examGroup(app, name: "改名后的考试")
        reopened.tap()
        XCTAssertTrue(app.navigationBars["改名后的考试"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.textFields["班级排名"].value as? String, "8")
    }

    @MainActor
    func testEditExamAtAccessibilityTextSize() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        UITestSupport.launch(app, scenario: "management",
                             textSize: "UICTContentSizeCategoryAccessibilityXXXL")
        UITestSupport.tab(app, "成绩")
        UITestSupport.selectMode(app, "按考试")
        let group = UITestSupport.examGroup(app, name: "示例场次甲")
        XCTAssertTrue(UITestSupport.scrollToHittable(group, in: app))
        group.tap()
        XCTAssertTrue(app.navigationBars["示例场次甲"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.textFields["考试名称"].waitForExistence(timeout: 5))
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .textClipped, .trait]) { issue in
            XCTFail("EXAM-AUDIT type=\(issue.auditType.rawValue) elementType=\(String(describing: issue.element?.elementType.rawValue)) id=\(issue.element?.identifier ?? "none") label=\(issue.element?.label ?? "none") value=\(String(describing: issue.element?.value)) frame=\(String(describing: issue.element?.frame))")
            return false
        }
    }

    @MainActor
    func testAcknowledgedRevisionNoticeStaysReadAfterOfflineRestart() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let run = UUID().uuidString
        UITestSupport.launch(app, scenario: "revision", run: run, textSize: largeText)
        let notice = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "修订 1 张")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 20))
        app.buttons["知道了"].tap()
        XCTAssertFalse(notice.exists)
        app.terminate()
        UITestSupport.launch(app, scenario: "cached", run: run, readOnly: true, textSize: largeText)
        XCTAssertTrue(waitForTitle(app, cachedPaperTitle))
        XCTAssertFalse(app.buttons["知道了"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "修订")).firstMatch.exists)
    }

    @MainActor
    func testStorageFailureRetainsSessionAndOffersRetry() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        UITestSupport.launch(app, scenario: "storage-failure", textSize: largeText)
        XCTAssertTrue(app.staticTexts["无法打开本机数据"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "登录状态仍保留")).firstMatch.exists)
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
        app.buttons["重试"].tap()
        XCTAssertTrue(app.staticTexts["无法打开本机数据"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["重试"].exists)
    }

    @MainActor
    func testAnonymousVisualEvidenceForAllTabs() throws {
        let app = XCUIApplication()
        UITestSupport.launch(app, scenario: "management", textSize: largeText)
        XCTAssertTrue(app.tabBars.buttons["成绩"].waitForExistence(timeout: 15))
        XCTAssertTrue(waitForTitle(app, cachedPaperTitle, timeout: 10))
        for title in ["成绩", "错题本", "我的"] {
            UITestSupport.tab(app, title)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "匿名-\(title)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testSettingsAndStorageScrolledRegionsAtLargeText() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        UITestSupport.launch(app, scenario: "cached",
                             textSize: "UICTContentSizeCategoryAccessibilityXXXL")
        XCTAssertTrue(app.tabBars.buttons["我的"].waitForExistence(timeout: 15))
        UITestSupport.tab(app, "我的")
        let storage = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "本机存储")).firstMatch
        for _ in 0..<12 {
            try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .textClipped, .trait])
            if storage.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(storage.isHittable)
        storage.tap()
        XCTAssertTrue(app.navigationBars["本机存储"].waitForExistence(timeout: 5))
        for _ in 0..<3 {
            try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .textClipped, .trait])
            app.swipeUp()
        }
    }
}