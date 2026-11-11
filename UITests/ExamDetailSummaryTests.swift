import XCTest

/// 考试详情：成绩行显示班排/校排等关键数据，显示区可直接点入试卷详情。
final class ExamDetailSummaryTests: XCTestCase {
    @MainActor
    func testExamPaperRowShowsRanksAndOpensPaperDetail() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--isolated-ui", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        app.launchEnvironment["XIAOXIAN_UI_RUN"] = UUID().uuidString
        app.launchEnvironment["XIAOXIAN_UI_SCENARIO"] = "revision"
        app.launch()

        XCTAssertTrue(app.tabBars.buttons["成绩"].waitForExistence(timeout: 10))
        app.tabBars.buttons["成绩"].tap()
        let examSegment = app.segmentedControls.buttons["按考试"]
        XCTAssertTrue(examSegment.waitForExistence(timeout: 5))
        examSegment.tap()

        let examCard = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "示例期中考试")).firstMatch
        XCTAssertTrue(examCard.waitForExistence(timeout: 5))
        examCard.tap()

        XCTAssertTrue(app.staticTexts["试卷与计分"].waitForExistence(timeout: 5))
        let row = app.buttons["exam-paper-fixture-paper"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let rowLabel = row.label
        XCTAssertTrue(rowLabel.contains("班排"), "行内缺少班排：\(rowLabel)")
        XCTAssertTrue(rowLabel.contains("校排"), "行内缺少校排：\(rowLabel)")

        row.tap()
        XCTAssertTrue(app.navigationBars["试卷详情"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testExamListShowsStructuredPaperRowsAndOpensPaperDetail() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--isolated-ui", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        app.launchEnvironment["XIAOXIAN_UI_RUN"] = UUID().uuidString
        app.launchEnvironment["XIAOXIAN_UI_SCENARIO"] = "revision"
        app.launch()

        XCTAssertTrue(app.tabBars.buttons["成绩"].waitForExistence(timeout: 10))
        app.tabBars.buttons["成绩"].tap()
        let examSegment = app.segmentedControls.buttons["按考试"]
        XCTAssertTrue(examSegment.waitForExistence(timeout: 5))
        examSegment.tap()

        let row = app.buttons["exam-list-paper-fixture-paper"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let label = row.label
        XCTAssertTrue(label.contains("班排"), "子行缺少班排：\(label)")
        XCTAssertTrue(label.contains("校排"), "子行缺少校排：\(label)")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "exam-list-card"
        shot.lifetime = .keepAlways
        add(shot)

        row.tap()
        XCTAssertTrue(app.navigationBars["试卷详情"].waitForExistence(timeout: 5))
    }
}
