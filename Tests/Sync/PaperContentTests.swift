import XCTest
@testable import XiaoXian

final class PaperContentTests: XCTestCase {
    func testConcurrentSamePaperSharesImageDownload() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = try PrivateImageStore(root: root.appending(path: "images"))
        let store = try SQLitePaperContentRepository(database: Database(url: root.appending(path: "data.sqlite")))
        let fake = ContentFixture()
        await fake.recover()
        let worker = DownloadPaperContent(upstream: fake, contentStore: store, images: images, credentials: TestContentCredentials())
        let paper = PaperSnapshot(key: PaperKey(childID: "child", answerUID: "answer"), subjectID: 1, title: "语文", rawScore: 90, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: 1)
        async let first = worker.run(paper, force: true)
        async let second = worker.run(paper, force: true)
        let results = try await [first, second]
        XCTAssertEqual(results[0].imageStorageID, results[1].imageStorageID)
        let count = await fake.firstPageDownloads
        XCTAssertEqual(count, 1)
    }

    func testClearCancelsActiveDownloadAndOnlyExplicitDownloadRestoresIt() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = try PrivateImageStore(root: root.appending(path: "images"))
        let store = try SQLitePaperContentRepository(database: Database(url: root.appending(path: "data.sqlite")))
        let fake = ContentFixture()
        await fake.recover()
        let worker = DownloadPaperContent(upstream: fake, contentStore: store, images: images, credentials: TestContentCredentials())
        let paper = PaperSnapshot(key: PaperKey(childID: "child", answerUID: "answer"), subjectID: 1, title: "语文", rawScore: 90, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: 1)
        let task = Task { try await worker.run(paper) }
        while !(await fake.started) { await Task.yield() }
        try await worker.clear(paper.key)
        _ = try? await task.value
        XCTAssertNil(try store.content(for: paper.key))
        XCTAssertFalse(try store.automaticDownloadAllowed(for: paper.key))
        do { _ = try await worker.run(paper); XCTFail("Suppressed download must not run") }
        catch is CancellationError {}
        _ = try await worker.run(paper, force: true)
        XCTAssertTrue(try store.automaticDownloadAllowed(for: paper.key))
        XCTAssertEqual(try store.content(for: paper.key)?.pages, [1, 2])
    }

    func testInterruptedDownloadKeepsFirstPageAndRetryResumes() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = try PrivateImageStore(root: root.appending(path: "images"))
        let store = try SQLitePaperContentRepository(database: Database(url: root.appending(path: "data.sqlite")))
        let fake = ContentFixture()
        let useCase = DownloadPaperContent(upstream: fake, contentStore: store, images: images,
                                           credentials: TestContentCredentials())
        let paper = PaperSnapshot(key: PaperKey(childID: "child", answerUID: "answer"), subjectID: 1,
                                  title: "语文", rawScore: 90, degreeScore: nil,
                                  classRank: nil, gradeRank: nil, wrongCount: 1)
        do { _ = try await useCase.run(paper); XCTFail("Expected interrupted page") }
        catch ContentFixtureError.interrupted { }
        XCTAssertEqual(try images.pages(childID: "child", answerUID: "answer"), [1])
        XCTAssertNil(try store.content(for: paper.key))
        await fake.recover()
        let content = try await useCase.run(paper)
        XCTAssertEqual(content.pages, [1, 2])
        XCTAssertEqual(content.wrongQuestions.map(\.number), ["2.3"])
        XCTAssertEqual(try images.pages(childID: "child", answerUID: "answer"), [1, 2])
        XCTAssertEqual(try store.content(for: paper.key)?.pages, [1, 2])
        let downloads = await fake.firstPageDownloads
        XCTAssertEqual(downloads, 1)
    }

    func testEmptyQuestionResponseKeepsPreviouslySavedQuestionImages() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = try PrivateImageStore(root: root.appending(path: "images"))
        let store = try SQLitePaperContentRepository(database: Database(url: root.appending(path: "data.sqlite")))
        let fake = ToggleQuestionFixture()
        let worker = DownloadPaperContent(upstream: fake, contentStore: store, images: images,
                                          credentials: TestContentCredentials())
        let paper = PaperSnapshot(key: PaperKey(childID: "child", answerUID: "answer"), subjectID: 1,
                                  title: "语文", rawScore: 90, degreeScore: nil,
                                  classRank: nil, gradeRank: nil, wrongCount: 1)

        let original = try await worker.run(paper, force: true)
        let originalQuestions = try XCTUnwrap(original.questionStorageID)
        XCTAssertEqual(try images.pages(childID: "child", answerUID: originalQuestions), [1])

        // 上游接口抖动返回 0 题时，不能把已保存的逐题图片一起删掉。
        await fake.stopReturningQuestions()
        let refreshed = try await worker.run(paper, force: true)
        XCTAssertEqual(refreshed.questionStorageID, originalQuestions)
        XCTAssertEqual(refreshed.questions?.count, 1)
        XCTAssertEqual(try images.pages(childID: "child", answerUID: originalQuestions), [1])
        XCTAssertEqual(try store.content(for: paper.key)?.questionStorageID, originalQuestions)
    }
}

private enum ContentFixtureError: Error { case interrupted }
private struct TestContentCredentials: CredentialStoring {
    func load() throws -> SchoolSession? { SchoolSession(accessToken: "fixture", refreshToken: "fixture", authorizationID: "fixture") }
    func save(_ session: SchoolSession) throws {}
    func clear() throws {}
}
private actor ContentFixture: PaperContentFetching {
    private var shouldFail = true
    private(set) var started = false
    private(set) var firstPageDownloads = 0
    private let imageData = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/BvsAAAAASUVORK5CYII=")!
    func recover() { shouldFail = false }
    func wrongQuestions(answerUID: String, subjectID: Int, token: String) async throws -> [WrongQuestion] {
        started = true
        try await Task.sleep(for: .milliseconds(40))
        return [WrongQuestion(number: "2.3", score: 2)]
    }
    func pageSources(answerUID: String, token: String) async throws -> [PaperPageSource] {
        [1, 2].map { PaperPageSource(number: $0, url: URL(string: "https://example.com/\($0)")!) }
    }
    func image(from source: PaperPageSource) async throws -> Data {
        if source.number == 1 { firstPageDownloads += 1 }
        if source.number == 2 && shouldFail { throw ContentFixtureError.interrupted }
        return imageData
    }
}

/// 第一次返回题目，之后返回空数组，模拟上游题目接口抖动。
private actor ToggleQuestionFixture: PaperContentFetching {
    private var returnsQuestions = true
    func stopReturningQuestions() { returnsQuestions = false }
    func wrongQuestions(answerUID: String, subjectID: Int, token: String) async throws -> [WrongQuestion] { [] }
    func questions(answerUID: String, subjectID: Int, token: String) async throws -> [PaperQuestion] {
        guard returnsQuestions else { return [] }
        var question = PaperQuestion(number: "1.1", name: "1.1", score: 1, fullMark: 1,
                                     questionType: nil, knowledge: [], rightAnswer: nil, studentAnswer: nil)
        question.stemImages = [TestImages.tinyPNG]
        return [question]
    }
    func pageSources(answerUID: String, token: String) async throws -> [PaperPageSource] {
        [PaperPageSource(number: 1, url: URL(string: "https://example.com/1")!)]
    }
    func image(from source: PaperPageSource) async throws -> Data { TestImages.tinyPNG }
}
