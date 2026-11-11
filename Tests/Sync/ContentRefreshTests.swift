import XCTest
@testable import XiaoXian

final class ContentRefreshTests: XCTestCase {
    func testChangedPaperRefreshesImagesAndKeepsOldOnFailure() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = try PrivateImageStore(root: root.appending(path: "images"))
        let store = try SQLitePaperContentRepository(database: Database(url: root.appending(path: "data.sqlite")))
        let source = RefreshFixture()
        let downloader = DownloadPaperContent(upstream: source, contentStore: store, images: images,
                                              credentials: RefreshCredentials())
        let key = PaperKey(childID: "child", answerUID: "a")
        let before = PaperSnapshot(key: key, subjectID: 1, title: "语文", rawScore: 90,
                                   degreeScore: nil, classRank: 2, gradeRank: nil, wrongCount: 1)
        _ = try await downloader.run(before)
        let oldImage = try XCTUnwrap(images.read(childID: "child", answerUID: "a", page: 1))
        let after = PaperSnapshot(key: key, subjectID: 1, title: "语文", rawScore: 95,
                                  degreeScore: nil, classRank: 1, gradeRank: nil, wrongCount: 1)
        await source.fail()
        do { _ = try await downloader.run(after); XCTFail("Expected failure") }
        catch RefreshFailure.failed { }
        XCTAssertEqual(try images.read(childID: "child", answerUID: "a", page: 1), oldImage)
        XCTAssertEqual(try store.content(for: key)?.sourceSnapshot, before)
        let reopened = try SQLitePaperContentRepository(database: Database(url: root.appending(path: "data.sqlite")))
        XCTAssertEqual(try reopened.content(for: key)?.imageStorageID, "a")
        XCTAssertEqual(try images.pages(childID: "child", answerUID: "a"), [1, 2])
        await source.recover()
        let updated = try await downloader.run(after)
        XCTAssertEqual(updated.sourceSnapshot, after)
        let versionID = try XCTUnwrap(updated.imageStorageID)
        XCTAssertNotEqual(versionID, "a")
        XCTAssertEqual(try images.pages(childID: "child", answerUID: versionID), [1, 2])
        XCTAssertTrue(try images.pages(childID: "child", answerUID: "a").isEmpty)
        let forced = try await downloader.run(after, force: true)
        XCTAssertNotEqual(forced.imageStorageID, versionID)
        XCTAssertEqual(forced.pageHashes, updated.pageHashes)
        XCTAssertEqual(forced.pageHashes?.count, 2)
        await source.changeBytes()
        let imageOnlyUpdate = try await downloader.run(after, force: true)
        XCTAssertEqual(imageOnlyUpdate.sourceSnapshot, after)
        XCTAssertNotEqual(imageOnlyUpdate.pageHashes, forced.pageHashes)
        XCTAssertEqual(try store.content(for: key)?.pageHashes, imageOnlyUpdate.pageHashes)
        let count = await source.downloads
        XCTAssertEqual(count, 9)
    }
}

private enum RefreshFailure: Error { case failed }
private struct RefreshCredentials: CredentialStoring {
    func load() throws -> SchoolSession? { SchoolSession(accessToken: "fixture", refreshToken: "fixture", authorizationID: "fixture") }
    func save(_ session: SchoolSession) throws {}
    func clear() throws {}
}
private actor RefreshFixture: PaperContentFetching {
    private(set) var downloads = 0
    private var failing = false
    private var changed = false
    func changeBytes() { changed = true }
    private let bytes = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/BvsAAAAASUVORK5CYII=")!
    func fail() { failing = true }
    func recover() { failing = false }
    func wrongQuestions(answerUID: String, subjectID: Int, token: String) async throws -> [WrongQuestion] { [] }
    func pageSources(answerUID: String, token: String) async throws -> [PaperPageSource] {
        [PaperPageSource(number: 1, url: URL(string: "https://example.com/1")!),
         PaperPageSource(number: 2, url: URL(string: "https://example.com/2")!)]
    }
    func image(from source: PaperPageSource) async throws -> Data {
        if failing && source.number == 2 { throw RefreshFailure.failed }
        downloads += 1
        // Trailing bytes preserve PNG decoding but change the actual downloaded payload.
        return changed ? bytes + Data([0]) : bytes
    }
}
