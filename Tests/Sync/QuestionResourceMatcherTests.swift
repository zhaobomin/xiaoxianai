import XCTest
@testable import XiaoXian

final class QuestionResourceMatcherTests: XCTestCase {
    private func resource(_ url: String, format: String? = "png") -> QuestionResource {
        QuestionResource(url: url, format: format)
    }

    func testNumbersParsesPlainCombinedAndCommaSeparatedValues() {
        XCTAssertEqual(QuestionResourceMatcher.numbers("1.6"), ["1.6"])
        XCTAssertEqual(QuestionResourceMatcher.numbers(#"["5.4.1","5.4.2"]"#),
                       [#"["5.4.1","5.4.2"]"#, "5.4.1", "5.4.2"])
        XCTAssertEqual(QuestionResourceMatcher.numbers("1.1, 1.2"), ["1.1, 1.2", "1.1", "1.2"])
        XCTAssertTrue(QuestionResourceMatcher.numbers("  ").isEmpty)
    }

    func testSolutionsOnlyTakeThisQuestionsKeys() {
        let solutions = ["1.1": [resource("a")], "1.2": [resource("b")]]
        XCTAssertEqual(QuestionResourceMatcher.solutions(solutions, for: ["1.1"]), [resource("a")])
        XCTAssertEqual(QuestionResourceMatcher.solutions(solutions, for: ["1.2"]), [resource("b")])
    }

    func testSolutionsUseEverySubQuestionKeyOfACombinedNode() {
        let solutions = ["5.4.1": [resource("a")], "5.4.2": [resource("b")], "5.5": [resource("c")]]
        let numbers = QuestionResourceMatcher.numbers(#"["5.4.1","5.4.2"]"#)
        XCTAssertEqual(QuestionResourceMatcher.solutions(solutions, for: numbers), [resource("a"), resource("b")])
    }

    func testSingleKeyResponseIsUsedWhenNumberDoesNotMatch() {
        let solutions = ["5.4": [resource("a")]]
        XCTAssertEqual(QuestionResourceMatcher.solutions(solutions, for: ["5.4.1"]), [resource("a")])
        // 完全无关时不能无条件采用唯一 key。
        XCTAssertTrue(QuestionResourceMatcher.solutions(solutions, for: ["6.1"]).isEmpty)
    }

    func testChildKeysAreUsedForAParentQuestion() {
        let solutions = ["5.4.1": [resource("a")], "5.4.2": [resource("b")], "6.1": [resource("c")]]
        XCTAssertEqual(QuestionResourceMatcher.solutions(solutions, for: ["5.4"]), [resource("a"), resource("b")])
    }

    func testUnrelatedKeysAreNotLeakedIntoAQuestion() {
        let solutions = ["1.1": [resource("a")], "1.2": [resource("b")]]
        XCTAssertTrue(QuestionResourceMatcher.solutions(solutions, for: ["9.9"]).isEmpty)
        XCTAssertTrue(QuestionResourceMatcher.solutions(nil, for: ["1.1"]).isEmpty)
        // 题号 "1.10" 不能挂上唯一 key "1.1" 的解析图（字符串前缀不是题号关系）。
        XCTAssertTrue(QuestionResourceMatcher.solutions(["1.1": [resource("a")]], for: ["1.10"]).isEmpty)
    }

    func testSolutionFormatFilterOnlyDropsExplicitDocumentFormats() {
        XCTAssertTrue(QuestionResource(url: "a", format: nil).isRasterImage)
        XCTAssertTrue(QuestionResource(url: "a", format: "PNG").isRasterImage)
        XCTAssertTrue(QuestionResource(url: "a", format: "jpeg").isRasterImage)
        // 白名单曾把 webp 等未实测格式整题丢掉；这里只排除文档类格式。
        XCTAssertTrue(QuestionResource(url: "a", format: "webp").isRasterImage)
        XCTAssertTrue(QuestionResource(url: "a", format: "gif").isRasterImage)
        XCTAssertFalse(QuestionResource(url: "a", format: "html").isRasterImage)
        XCTAssertFalse(QuestionResource(url: "a", format: "docx").isRasterImage)
        XCTAssertFalse(QuestionResource(url: "a", format: "pdf").isRasterImage)
    }

    func testResourceRecognisesObjectKeyVariants() throws {
        let json = #"[{"path":"https://example.com/a.png"},{"src":"https://example.com/b.jpg","ext":"jpg"}]"#
        let resources = try JSONDecoder().decode([QuestionResource].self, from: Data(json.utf8))
        XCTAssertEqual(resources.map(\.url), ["https://example.com/a.png", "https://example.com/b.jpg"])
        XCTAssertEqual(resources.map(\.format), [nil, "jpg"])
    }
}