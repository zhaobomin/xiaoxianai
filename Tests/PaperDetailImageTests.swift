import XCTest
@testable import XiaoXian

/// 逐题图片读取层的回归测试：占位图过滤、内嵌图片兜底、以及供 SwiftUI 复用的稳定身份。
@MainActor
final class PaperDetailImageTests: XCTestCase {
    private func makeModel(_ root: URL, content: PaperContent) throws -> PaperDetailModel {
        let images = try PrivateImageStore(root: root.appending(path: "images"))
        let store = try SQLitePaperContentRepository(database: Database(url: root.appending(path: "data.sqlite")))
        try store.save(content)
        return PaperDetailModel(paper: content.sourceSnapshot ?? Self.paper(content.key), store: store,
                                images: images, credentials: FixtureCredentials())
    }

    private static func paper(_ key: PaperKey) -> PaperSnapshot {
        PaperSnapshot(key: key, subjectID: 1, title: "测试卷", rawScore: 90, degreeScore: nil,
                      classRank: nil, gradeRank: nil, wrongCount: 1)
    }

    private static func question(stemPages: [Int]? = nil, answerPages: [Int]? = nil) -> PaperQuestion {
        var question = PaperQuestion(number: "1.1", name: "1.1", score: 1, fullMark: 2,
                                     questionType: nil, knowledge: [], rightAnswer: nil, studentAnswer: nil)
        question.stemPages = stemPages
        question.answerPages = answerPages
        return question
    }

    func testBlankPlaceholderPageReadsAsMissing() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = try PrivateImageStore(root: root.appending(path: "images"))
        let storage = "answer-questions-" + UUID().uuidString
        let placeholder = try XCTUnwrap(TestImages.png(width: 100, height: 60, blank: true))
        let answerImage = try XCTUnwrap(TestImages.png(width: 60, height: 40, blank: false))
        _ = try images.save(placeholder, childID: "child", answerUID: storage, page: 1)
        _ = try images.save(answerImage, childID: "child", answerUID: storage, page: 2)
        let question = Self.question(stemPages: [1], answerPages: [2])
        let key = PaperKey(childID: "child", answerUID: "answer")
        let content = PaperContent(key: key, wrongQuestions: [], pages: [1], checkedAt: Date(),
                                   questions: [question], questionStorageID: storage)
        let model = try makeModel(root, content: content)

        XCTAssertTrue(model.questionImages(question.stemImages, pages: question.stemPages).isEmpty,
                      "已落盘的纯白占位图不应再展示")
        XCTAssertNil(model.firstQuestionImage(question.stemImages, pages: question.stemPages))
        let answer = try XCTUnwrap(model.firstQuestionImage(question.answerImages, pages: question.answerPages))
        XCTAssertEqual(answer.data, answerImage)
        XCTAssertEqual(answer.id, "\(storage)-2")
        // 同一页每次读取的 id 必须一致：SwiftUI 靠它判断是同一个图片视图。
        XCTAssertEqual(answer.id, model.firstQuestionImage(question.answerImages, pages: question.answerPages)?.id)
    }

    func testEmbeddedImagesAreFilteredAndUsedWithoutStorage() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let key = PaperKey(childID: "child", answerUID: "answer")
        let placeholder = try XCTUnwrap(TestImages.png(width: 100, height: 60, blank: true))
        let stemImage = try XCTUnwrap(TestImages.png(width: 40, height: 30, blank: false))
        var question = Self.question()
        question.stemImages = [placeholder, stemImage]
        let content = PaperContent(key: key, wrongQuestions: [], pages: [], checkedAt: Date(), questions: [question])
        let model = try makeModel(root, content: content)

        let images = model.questionImages(question.stemImages, pages: question.stemPages)
        XCTAssertEqual(images.map(\.data), [stemImage])
        XCTAssertEqual(images.first?.id, "embedded-1")
        XCTAssertEqual(model.firstQuestionImage(question.stemImages, pages: question.stemPages)?.data, stemImage)
    }

    func testStoredImagesPreferStorageOverEmbeddedData() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = try PrivateImageStore(root: root.appending(path: "images"))
        let storage = "answer-questions-" + UUID().uuidString
        let stored = try XCTUnwrap(TestImages.png(width: 50, height: 40, blank: false))
        let legacy = try XCTUnwrap(TestImages.png(width: 51, height: 40, blank: false))
        _ = try images.save(stored, childID: "child", answerUID: storage, page: 3)
        var question = Self.question(stemPages: [3])
        question.stemImages = [legacy]
        let key = PaperKey(childID: "child", answerUID: "answer")
        let content = PaperContent(key: key, wrongQuestions: [], pages: [], checkedAt: Date(),
                                   questions: [question], questionStorageID: storage)
        let model = try makeModel(root, content: content)

        XCTAssertEqual(model.questionImages(question.stemImages, pages: question.stemPages).map(\.data), [stored])
    }
}

private struct FixtureCredentials: CredentialStoring {
    func load() throws -> SchoolSession? {
        SchoolSession(accessToken: "fixture", refreshToken: "fixture", authorizationID: "fixture")
    }
    func save(_ session: SchoolSession) throws {}
    func clear() throws {}
}