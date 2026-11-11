import XCTest
@testable import XiaoXian

final class ContentSyncTests: XCTestCase {
    func testCancelledSharedWaiterDoesNotReturnSuccessOrStartForcedFollowup() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = try PrivateImageStore(root: root.appending(path: "images"))
        let content = try SQLitePaperContentRepository(database: Database(url: root.appending(path: "content.sqlite")))
        let paper = PaperSnapshot(key: PaperKey(childID: "c", answerUID: "foreground"), subjectID: 1,
            title: "测试卷", rawScore: 90, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: 0)
        let source = PriorityContentFixture()
        let downloader = DownloadPaperContent(upstream: source, contentStore: content, images: images, credentials: ContentCredentials())
        let owner = Task { try await downloader.run(paper) }
        for _ in 0..<200 {
            if await source.started.count > 0 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let waiter = Task { try await downloader.run(paper, force: true) }
        try await Task.sleep(for: .milliseconds(50))
        waiter.cancel()
        await source.release()
        _ = try await owner.value
        do { _ = try await waiter.value; XCTFail("Cancelled shared caller must not succeed") }
        catch is CancellationError { }
        let requests = await source.started
        XCTAssertEqual(requests, ["foreground"], "Cancelled caller must not start forced followup")
        XCTAssertNotNil(try content.content(for: paper.key))
    }

    func testBackgroundWaitsForDifferentForegroundPaperAndResumes() async throws {
        try await verifyCrossPaperPriority(cancelBackground: false)
    }

    func testBackgroundCancelledWhileWaitingDoesNotStartNetwork() async throws {
        try await verifyCrossPaperPriority(cancelBackground: true)
    }

    func testCancelAllInvalidatesBackgroundWaitingOutsideActiveTasks() async throws {
        try await verifyCrossPaperPriority(cancelBackground: true, cancelAll: true)
    }

    private func verifyCrossPaperPriority(cancelBackground: Bool, cancelAll: Bool = false) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = try PrivateImageStore(root: root.appending(path: "images"))
        let content = try SQLitePaperContentRepository(database: Database(url: root.appending(path: "content.sqlite")))
        func paper(_ id: String) -> PaperSnapshot {
            PaperSnapshot(key: PaperKey(childID: "c", answerUID: id), subjectID: 1,
                title: "测试卷", rawScore: 90, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: 0)
        }
        let source = PriorityContentFixture()
        let downloader = DownloadPaperContent(upstream: source, contentStore: content, images: images, credentials: ContentCredentials())
        let foreground = Task { try await downloader.run(paper("foreground")) }
        for _ in 0..<200 {
            if await source.started.contains("foreground") { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let initial = await source.started
        XCTAssertEqual(initial, ["foreground"])
        let background = Task { try await downloader.run(paper("background"), background: true) }
        try await Task.sleep(for: .milliseconds(80))
        let waiting = await source.started
        XCTAssertEqual(waiting, ["foreground"], "Background must not start network during foreground download")
        if cancelBackground {
            if cancelAll { await downloader.cancelAll() }
            else { background.cancel() }
            do { _ = try await background.value; XCTFail("Waiting task must cancel before foreground completes") }
            catch is CancellationError { }
        }
        await source.release()
        if cancelAll {
            do { _ = try await foreground.value; XCTFail("Foreground must cancel") }
            catch is CancellationError { }
        } else { _ = try await foreground.value }
        if !cancelBackground {
            _ = try await background.value
            XCTAssertNotNil(try content.content(for: paper("background").key))
        }
        let final = await source.started
        XCTAssertEqual(final, cancelBackground ? ["foreground"] : ["foreground", "background"])
    }

    func testForegroundTakesOverSamePaperFromBackgroundWithoutDeadlock() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = try PrivateImageStore(root: root.appending(path: "images"))
        let content = try SQLitePaperContentRepository(database: Database(url: root.appending(path: "content.sqlite")))
        let paper = PaperSnapshot(key: PaperKey(childID: "c", answerUID: "a"), subjectID: 1,
            title: "语文", rawScore: 90, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: 0)
        let source = CancellableImageFixture()
        let downloader = DownloadPaperContent(upstream: source, contentStore: content, images: images, credentials: ContentCredentials())
        let background = Task { try await downloader.run(paper, background: true) }
        for _ in 0..<200 {
            if await source.imageRequests > 0 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let requests = await source.imageRequests
        XCTAssertEqual(requests, 1)
        await source.allowCompletion()
        let foreground = try await downloader.run(paper, force: true)
        XCTAssertEqual(foreground.pages, [1])
        do { _ = try await background.value; XCTFail("Background request should yield") }
        catch is CancellationError { }
        XCTAssertNotNil(try content.content(for: paper.key))
    }

    func testAlreadyCancelledBatchDoesNotStartNetworkRequest() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = try PrivateImageStore(root: root.appending(path: "images"))
        let papers = try SQLitePaperRepository(database: Database(url: root.appending(path: "papers.sqlite")))
        let content = try SQLitePaperContentRepository(database: Database(url: root.appending(path: "content.sqlite")))
        let worker = SyncPaperContents(repository: papers, content: content,
            downloader: DownloadPaperContent(upstream: OnePageFixture(), contentStore: content, images: images, credentials: ContentCredentials()), images: images)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await worker.run(childID: "c")
        }
        do { _ = try await task.value; XCTFail("Cancelled entry must fail even with no papers") } catch is CancellationError { }
    }

    func testOverlappingScorePriorityBlocksBatchUntilAllChecksFinish() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = try PrivateImageStore(root: root.appending(path: "images"))
        let papers = try SQLitePaperRepository(database: Database(url: root.appending(path: "papers.sqlite")))
        let content = try SQLitePaperContentRepository(database: Database(url: root.appending(path: "content.sqlite")))
        let worker = SyncPaperContents(repository: papers, content: content,
            downloader: DownloadPaperContent(upstream: OnePageFixture(), contentStore: content, images: images, credentials: ContentCredentials()), images: images)
        let first = await worker.beginScoreCheck(childID: "c")
        let second = await worker.beginScoreCheck(childID: "c")
        try await worker.setPaused(false, childID: "c")
        do { _ = try await worker.run(childID: "c"); XCTFail("Score check owns priority") } catch is CancellationError { }
        await worker.endScoreCheck(first, childID: "c")
        do { _ = try await worker.run(childID: "c"); XCTFail("Second check still active") } catch is CancellationError { }
        await worker.endScoreCheck(second, childID: "c")
        _ = try await worker.run(childID: "c")
        XCTAssertFalse(try papers.contentPaused(childID: "c"))
    }

    func testPauseDuringImageRequestDoesNotRetrySignedLinksAndCanResume() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = try PrivateImageStore(root: root.appending(path: "images"))
        let papers = try SQLitePaperRepository(database: Database(url: root.appending(path: "papers.sqlite")))
        let content = try SQLitePaperContentRepository(database: Database(url: root.appending(path: "content.sqlite")))
        let paper = PaperSnapshot(key: PaperKey(childID: "c", answerUID: "a"), subjectID: 1,
            title: "语文", rawScore: 90, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: 0)
        _ = try papers.merge([paper])
        let source = CancellableImageFixture()
        let worker = SyncPaperContents(repository: papers, content: content,
            downloader: DownloadPaperContent(upstream: source, contentStore: content, images: images, credentials: ContentCredentials()), images: images)
        let running = Task { try await worker.run(childID: "c") }
        while await source.imageRequests == 0 { await Task.yield() }
        let observed = await worker.currentProgress(childID: "c")
        XCTAssertEqual(observed?.total, 1)
        XCTAssertEqual(observed?.completed, 0)
        try await worker.setPaused(true, childID: "c")
        do { _ = try await running.value; XCTFail("Expected cancellation") } catch is CancellationError { }
        let links = await source.linkRequests
        XCTAssertEqual(links, 1)
        XCTAssertNil(try content.content(for: paper.key))
        await source.allowCompletion()
        try await worker.setPaused(false, childID: "c")
        let result = try await worker.run(childID: "c")
        XCTAssertEqual(result.failures, 0)
        XCTAssertEqual(result.completed, 1)
        XCTAssertNotNil(try content.content(for: paper.key))
    }

    func testBatchPausePersistsAcrossWorkerRecreationAndResume() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = try PrivateImageStore(root: root.appending(path: "images"))
        let papers = try SQLitePaperRepository(database: Database(url: root.appending(path: "papers.sqlite")))
        let content = try SQLitePaperContentRepository(database: Database(url: root.appending(path: "content.sqlite")))
        let paper = PaperSnapshot(key: PaperKey(childID: "c", answerUID: "a"), subjectID: 1,
            title: "语文", rawScore: 90, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: 0)
        _ = try papers.merge([paper])
        let downloader = DownloadPaperContent(upstream: OnePageFixture(), contentStore: content, images: images, credentials: ContentCredentials())
        let worker = SyncPaperContents(repository: papers, content: content, downloader: downloader, images: images)
        try await worker.setPaused(true, childID: "c")
        let reopened = SyncPaperContents(repository: papers, content: content, downloader: downloader, images: images)
        do { _ = try await reopened.run(childID: "c"); XCTFail("Paused batch must not start") } catch is CancellationError { }
        XCTAssertNil(try content.content(for: paper.key))
        // A foreground single-paper request remains usable while automatic work is paused.
        _ = try await downloader.run(paper, force: true)
        XCTAssertTrue(try papers.contentPaused(childID: "c"))
        try await reopened.setPaused(false, childID: "c")
        let result = try await reopened.run(childID: "c")
        XCTAssertEqual(result.completed, 1)
        XCTAssertNotNil(try content.content(for: paper.key))
    }

    func testSuppressedPaperCompletesProgressWithoutDownloading() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = try PrivateImageStore(root: root.appending(path: "images"))
        let papers = try SQLitePaperRepository(database: Database(url: root.appending(path: "papers.sqlite")))
        let content = try SQLitePaperContentRepository(database: Database(url: root.appending(path: "content.sqlite")))
        let paper = PaperSnapshot(key: PaperKey(childID: "c", answerUID: "a"), subjectID: 1,
            title: "语文", rawScore: 90, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: 0)
        _ = try papers.merge([paper])
        try content.setAutomaticDownload(false, for: paper.key)
        let worker = SyncPaperContents(repository: papers, content: content,
            downloader: DownloadPaperContent(upstream: OnePageFixture(), contentStore: content, images: images, credentials: ContentCredentials()), images: images)
        let result = try await worker.run(childID: "c")
        XCTAssertEqual(result.completed, result.total)
        XCTAssertEqual(result.total, 1)
        XCTAssertEqual(result.failures, 0)
        XCTAssertNil(try content.content(for: paper.key))
        XCTAssertTrue(try images.pages(childID: "c", answerUID: "a").isEmpty)
    }

    func testOldContentIsRecheckedEvenWhenScoreAndLocalPagesAreUnchanged() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = try PrivateImageStore(root: root.appending(path: "images"))
        let papers = try SQLitePaperRepository(database: Database(url: root.appending(path: "papers.sqlite")))
        let content = try SQLitePaperContentRepository(database: Database(url: root.appending(path: "content.sqlite")))
        let paper = PaperSnapshot(key: PaperKey(childID: "c", answerUID: "a"), subjectID: 1,
            title: "语文", rawScore: 90, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: 0)
        _ = try papers.merge([paper])
        let downloader = DownloadPaperContent(upstream: OnePageFixture(), contentStore: content, images: images, credentials: ContentCredentials())
        let original = try await downloader.run(paper)
        try content.save(PaperContent(key: paper.key, wrongQuestions: [], pages: [1],
            checkedAt: .distantPast, sourceSnapshot: paper, imageStorageID: original.imageStorageID))
        let worker = SyncPaperContents(repository: papers, content: content, downloader: downloader, images: images)
        _ = try await worker.run(childID: "c")
        let renewed = try XCTUnwrap(content.content(for: paper.key))
        XCTAssertGreaterThan(renewed.checkedAt, Date().addingTimeInterval(-60))
        XCTAssertNotEqual(renewed.imageStorageID, original.imageStorageID)
    }

    func testMissingImageWithExistingIndexIsRedownloaded() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = try PrivateImageStore(root: root.appending(path: "images"))
        let papers = try SQLitePaperRepository(database: Database(url: root.appending(path: "papers.sqlite")))
        let content = try SQLitePaperContentRepository(database: Database(url: root.appending(path: "content.sqlite")))
        let paper = PaperSnapshot(key: PaperKey(childID: "c", answerUID: "a"), subjectID: 1,
                                  title: "语文", rawScore: 90, degreeScore: nil,
                                  classRank: nil, gradeRank: nil, wrongCount: 0)
        _ = try papers.merge([paper])
        try content.save(PaperContent(key: paper.key, wrongQuestions: [], pages: [1],
                                      checkedAt: Date(), sourceSnapshot: paper))
        let worker = SyncPaperContents(repository: papers, content: content,
            downloader: DownloadPaperContent(upstream: OnePageFixture(), contentStore: content,
                images: images, credentials: ContentCredentials()), images: images)
        let result = try await worker.run(childID: "c")
        XCTAssertEqual(result.failures, 0)
        XCTAssertEqual(try images.pages(childID: "c", answerUID: "a"), [1])
    }

    func testQuestionImageFilesAreValidatedAndRepaired() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = try PrivateImageStore(root: root.appending(path: "images"))
        let papers = try SQLitePaperRepository(database: Database(url: root.appending(path: "papers.sqlite")))
        let content = try SQLitePaperContentRepository(database: Database(url: root.appending(path: "content.sqlite")))
        let paper = PaperSnapshot(key: PaperKey(childID: "c", answerUID: "a"), subjectID: 1,
                                  title: "语文", rawScore: 90, degreeScore: nil,
                                  classRank: nil, gradeRank: nil, wrongCount: 0)
        _ = try papers.merge([paper])
        let downloader = DownloadPaperContent(upstream: QuestionImageFixture(), contentStore: content,
                                              images: images, credentials: ContentCredentials())
        let worker = SyncPaperContents(repository: papers, content: content, downloader: downloader, images: images)

        let original = try await downloader.run(paper)
        let originalQuestions = try XCTUnwrap(original.questionStorageID)
        XCTAssertEqual(try images.pages(childID: "c", answerUID: originalQuestions), [1])

        // 题图完整时不应重复下载。
        _ = try await worker.run(childID: "c")
        XCTAssertEqual(try content.content(for: paper.key)?.questionStorageID, originalQuestions)

        // 题图被系统清理后，下一轮同步要能发现并补齐，而不是等 7 天过期。
        try images.remove(childID: "c", answerUID: originalQuestions, page: 1)
        let result = try await worker.run(childID: "c")
        XCTAssertEqual(result.failures, 0)
        let renewed = try XCTUnwrap(content.content(for: paper.key)?.questionStorageID)
        XCTAssertNotEqual(renewed, originalQuestions)
        XCTAssertEqual(try images.pages(childID: "c", answerUID: renewed), [1])
    }
}

private struct ContentCredentials: CredentialStoring {
    func load() throws -> SchoolSession? { SchoolSession(accessToken: "fixture", refreshToken: "fixture", authorizationID: "fixture") }
    func save(_ session: SchoolSession) throws {}
    func clear() throws {}
}
private struct OnePageFixture: PaperContentFetching {
    func wrongQuestions(answerUID: String, subjectID: Int, token: String) async throws -> [WrongQuestion] { [] }
    func pageSources(answerUID: String, token: String) async throws -> [PaperPageSource] {
        [PaperPageSource(number: 1, url: URL(string: "https://example.com/1")!)]
    }
    func image(from source: PaperPageSource) async throws -> Data {
        Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/BvsAAAAASUVORK5CYII=")!
    }
}

private actor CancellableImageFixture: PaperContentFetching {
    private(set) var imageRequests = 0
    private(set) var linkRequests = 0
    private var complete = false
    func allowCompletion() { complete = true }
    func wrongQuestions(answerUID: String, subjectID: Int, token: String) async throws -> [WrongQuestion] { [] }
    func pageSources(answerUID: String, token: String) async throws -> [PaperPageSource] {
        linkRequests += 1
        return [PaperPageSource(number: 1, url: URL(string: "https://example.com/page")!)]
    }
    func image(from source: PaperPageSource) async throws -> Data {
        imageRequests += 1
        if !complete { try await Task.sleep(for: .seconds(30)) }
        return Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/BvsAAAAASUVORK5CYII=")!
    }
}

private actor PriorityContentFixture: PaperContentFetching {
    private(set) var started: [String] = []
    private var released = false
    func release() { released = true }
    func wrongQuestions(answerUID: String, subjectID: Int, token: String) async throws -> [WrongQuestion] {
        started.append(answerUID)
        return []
    }
    func pageSources(answerUID: String, token: String) async throws -> [PaperPageSource] {
        [PaperPageSource(number: 1, url: URL(string: "https://example.com/" + answerUID)!)]
    }
    func image(from source: PaperPageSource) async throws -> Data {
        while !released { try await Task.sleep(for: .milliseconds(5)) }
        return Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/BvsAAAAASUVORK5CYII=")!
    }
}

private actor QuestionImageFixture: PaperContentFetching {
    func wrongQuestions(answerUID: String, subjectID: Int, token: String) async throws -> [WrongQuestion] { [] }
    func questions(answerUID: String, subjectID: Int, token: String) async throws -> [PaperQuestion] {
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
