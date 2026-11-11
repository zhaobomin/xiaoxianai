import XCTest
@testable import XiaoXian

final class IncrementalSyncTests: XCTestCase {
    @MainActor
    func testStoppedStartDoesNotPublishLateChildren() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try SQLitePaperRepository(database: Database(url: root.appending(path: "late.sqlite")))
        try repo.saveChildren([SchoolChild(id: "cached", name: "cached")])
        let source = LateChildrenSchool()
        let model = PaperPreviewModel(credentials: CountingCredentials(), upstream: source, repository: repo)
        let start = Task { await model.start() }
        while !(await source.started) { await Task.yield() }
        await model.stop()
        await source.release()
        await start.value
        XCTAssertEqual(model.children.map(\.id), ["cached"])
        XCTAssertEqual(try repo.cachedChildren().map(\.id), ["cached"])
    }

    @MainActor
    func testForegroundContinuationDoesNotPollSchoolDuringPendingBackoff() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try SQLitePaperRepository(database: Database(url: root.appending(path: "retry.sqlite")))
        try repo.saveChildren([SchoolChild(id: "child", name: "fixture")])
        let paper = SchoolPaper(answerUID: "retry", subjectID: 1, title: "待重试", uploadTime: .distantPast, listScore: 90)
        try repo.stage([paper], childID: "child")
        var state = PaperSyncState()
        state.discoveredAt = Date(); state.historyDiscoveredAt = Date()
        state.checks["retry"] = PaperCheckState(year: 2024, checkedAt: nil, retryAt: Date().addingTimeInterval(3600), attempts: 1)
        try repo.saveSyncState(state, childID: "child")
        let source = HistorySchool()
        await source.enableChild()
        let model = PaperPreviewModel(credentials: CountingCredentials(), upstream: source, repository: repo, historyDelay: .milliseconds(10))
        await model.start()
        let initial = await source.latestRequests
        try await Task.sleep(for: .milliseconds(80))
        let later = await source.latestRequests
        XCTAssertEqual(later, initial)
        XCTAssertEqual(try repo.pending(childID: "child").count, 1)
        await model.stop()
    }

    @MainActor
    func testForegroundHistoryContinuesAllBatchesAndStopsWhenSuspended() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try SQLitePaperRepository(database: Database(url: root.appending(path: "history.sqlite")))
        try repo.saveChildren([SchoolChild(id: "child", name: "fixture")])
        let snapshots = (0..<23).map { index in
            PaperSnapshot(key: PaperKey(childID: "child", answerUID: "old-\(index)"), subjectID: 1,
                title: "历史卷", rawScore: 90, degreeScore: nil, classRank: nil, gradeRank: nil,
                wrongCount: nil, uploadTime: Date(timeIntervalSince1970: 100))
        }
        _ = try repo.merge(snapshots)
        var state = PaperSyncState()
        state.discoveredAt = Date(); state.historyDiscoveredAt = Date()
        for paper in snapshots { state.checks[paper.key.answerUID] = PaperCheckState(year: 2024, checkedAt: .distantPast) }
        try repo.saveSyncState(state, childID: "child")
        let source = HistorySchool()
        await source.enableChild()
        let model = PaperPreviewModel(credentials: CountingCredentials(), upstream: source, repository: repo, historyDelay: .milliseconds(10))
        await model.start()
        for _ in 0..<200 {
            if await source.requests.count >= 23 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let requests = await source.requests
        XCTAssertEqual(Set(requests.map(\.0)).count, 23)
        await model.stop()
        try await Task.sleep(for: .milliseconds(40))
        let stopped = await source.requests.count
        XCTAssertEqual(stopped, requests.count)
    }

    @MainActor
    func testRecoverySuspensionRejectsRefreshUntilExplicitResume() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try SQLitePaperRepository(database: Database(url: root.appending(path: "papers.sqlite")))
        try repo.saveChildren([SchoolChild(id: "child", name: "fixture")])
        let snapshot = PaperSnapshot(key: PaperKey(childID: "child", answerUID: "p"), subjectID: 1,
            title: "离线卷", rawScore: 90, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: nil)
        _ = try repo.merge([snapshot])
        let model = PaperPreviewModel(credentials: CountingCredentials(), upstream: OfflineSchool(), repository: repo)
        await model.start()
        await model.stop()
        let status = model.status
        await model.start()
        await model.refresh(full: true)
        XCTAssertEqual(model.status, status)
        do { _ = try await model.refreshPaper(snapshot); XCTFail("Suspended detail must not refresh") }
        catch is CancellationError { }
        model.resume()
        await model.start()
        XCTAssertEqual(model.papers, [snapshot])
        XCTAssertTrue(model.status.contains("本机成绩仍可查看"))
    }

    @MainActor
    func testOfflineStartWithoutCacheShowsFirstSyncRequirement() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try SQLitePaperRepository(database: Database(url: root.appending(path: "empty.sqlite")))
        let model = PaperPreviewModel(credentials: CountingCredentials(), upstream: OfflineSchool(), repository: repo)
        await model.start()
        XCTAssertTrue(model.papers.isEmpty)
        XCTAssertNil(model.selectedChild)
        XCTAssertTrue(model.status.contains("首次获取成绩需要联网"))
        XCTAssertFalse(model.status.contains("仍可查看"))
    }

    @MainActor
    func testOfflineStartRestoresCachedResultsAndUnreadNotice() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "offline.sqlite")
        let repo = try SQLitePaperRepository(database: Database(url: url))
        try repo.saveChildren([SchoolChild(id: "child", name: "测试孩子")])
        let paper = SchoolPaper(answerUID: "p", subjectID: 1, title: "离线卷", uploadTime: Date(), listScore: 90)
        let snapshot = PaperSnapshot(key: PaperKey(childID: "child", answerUID: "p"), subjectID: 1,
            title: "离线卷", rawScore: 90, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: nil)
        _ = try repo.complete(paper, childID: "child", snapshot: snapshot)
        let reopened = try SQLitePaperRepository(database: Database(url: url))
        let model = PaperPreviewModel(credentials: CountingCredentials(), upstream: OfflineSchool(), repository: reopened)
        await model.start()
        XCTAssertEqual(model.papers, [snapshot])
        XCTAssertEqual(model.selectedChild?.id, "child")
        XCTAssertEqual(model.updateNotice?.inserted, 1)
        XCTAssertTrue(model.status.contains("本机成绩仍可查看"))
    }

    func testHistoricalRotationChecksTenThenResumesRemainingAfterReopen() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "sync.sqlite")
        let repo = try SQLitePaperRepository(database: Database(url: url))
        let snapshots = (0..<23).map { index in
            PaperSnapshot(key: PaperKey(childID: "child", answerUID: "old-\(index)"), subjectID: 1,
                title: "历史卷", rawScore: 90, degreeScore: nil, classRank: nil, gradeRank: nil,
                wrongCount: nil, uploadTime: Date(timeIntervalSince1970: 100))
        }
        _ = try repo.merge(snapshots)
        var state = PaperSyncState()
        state.discoveredAt = Date()
        state.historyDiscoveredAt = Date()
        for paper in snapshots {
            state.checks[paper.key.answerUID] = PaperCheckState(year: 2024, checkedAt: Date(timeIntervalSince1970: 100))
        }
        try repo.saveSyncState(state, childID: "child")
        let source = HistorySchool()
        let first = SyncPapers(upstream: source, repository: repo, credentialStore: CountingCredentials())
        let report10 = try await first.run(childID: "child", years: [2026, 2024], full: false)
        XCTAssertEqual(report10.checked, 10)
        let reopened = try SQLitePaperRepository(database: Database(url: url))
        let next = SyncPapers(upstream: source, repository: reopened, credentialStore: CountingCredentials())
        let secondReport = try await next.run(childID: "child", years: [2026, 2024], full: false)
        XCTAssertEqual(secondReport.checked, 10)
        let report3 = try await next.run(childID: "child", years: [2026, 2024], full: false)
        XCTAssertEqual(report3.checked, 3)
        let requests = await source.requests
        XCTAssertEqual(Set(requests.map(\.0)).count, 23)
        XCTAssertTrue(requests.allSatisfy { $0.1 == 2024 })
        XCTAssertEqual(try reopened.all(childID: "child").count, 23)
    }

    func testDetailFailurePersistsBackoffAndResumesInOriginalYear() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "sync.sqlite")
        let repo = try SQLitePaperRepository(database: Database(url: url))
        let paper = PaperSnapshot(key: PaperKey(childID: "child", answerUID: "old"), subjectID: 1,
            title: "历史卷", rawScore: 90, degreeScore: nil, classRank: nil, gradeRank: nil,
            wrongCount: nil, uploadTime: Date(timeIntervalSince1970: 100))
        _ = try repo.merge([paper])
        var state = PaperSyncState()
        state.checks["old"] = PaperCheckState(year: 2024)
        try repo.saveSyncState(state, childID: "child")
        let source = HistorySchool()
        await source.setFailing(true)
        let sync = SyncPapers(upstream: source, repository: repo, credentialStore: CountingCredentials())
        let failure = try await sync.run(childID: "child", years: [2026], full: false)
        XCTAssertEqual(failure.failures, 1)
        let reopened = try SQLitePaperRepository(database: Database(url: url))
        state = try reopened.syncState(childID: "child")
        XCTAssertEqual(state.checks["old"]?.attempts, 1)
        XCTAssertGreaterThan(try XCTUnwrap(state.checks["old"]?.retryAt), Date())
        let retry = SyncPapers(upstream: source, repository: reopened, credentialStore: CountingCredentials())
        let early = try await retry.run(childID: "child", years: [2026], full: false)
        XCTAssertEqual(early.checked, 0)
        state.checks["old"]?.retryAt = .distantPast
        try reopened.saveSyncState(state, childID: "child")
        await source.setFailing(false)
        let recovered = try await retry.run(childID: "child", years: [2026], full: false)
        XCTAssertEqual(recovered.checked, 1)
        XCTAssertNil(try reopened.syncState(childID: "child").checks["old"]?.retryAt)
        XCTAssertEqual(try reopened.syncState(childID: "child").checks["old"]?.attempts, 0)
        let requests = await source.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertTrue(requests.allSatisfy { $0.1 == 2024 })
    }

    func testConcurrentChildrenKeepSeparateReportsAndSnapshots() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try SQLitePaperRepository(database: Database(url: root.appending(path: "sync.sqlite")))
        let source = CountingSchool()
        let sync = SyncPapers(upstream: source, repository: repo, credentialStore: CountingCredentials())
        async let first = sync.run(childID: "child-a", years: [2026], full: false)
        async let second = sync.run(childID: "child-b", years: [2025], full: false)
        let reports = try await [first, second]
        XCTAssertEqual(reports.map(\.inserted), [1, 1])
        XCTAssertEqual(try repo.all(childID: "child-a").map(\.key.childID), ["child-a"])
        XCTAssertEqual(try repo.all(childID: "child-b").map(\.key.childID), ["child-b"])
        XCTAssertEqual(try repo.syncState(childID: "child-a").checks["one"]?.year, 2026)
        XCTAssertEqual(try repo.syncState(childID: "child-b").checks["one"]?.year, 2025)
        let requests = await source.details
        XCTAssertEqual(requests, 2)
    }

    func testLatestDetailFailureIsAttemptedOnceAndRespectsBackoff() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try SQLitePaperRepository(database: Database(url: root.appending(path: "sync.sqlite")))
        let source = HistorySchool()
        await source.setFailing(true)
        await source.enableLatest()
        let sync = SyncPapers(upstream: source, repository: repo, credentialStore: CountingCredentials())
        _ = try await sync.run(childID: "child", years: [2026], full: false)
        _ = try await sync.run(childID: "child", years: [2026], full: false)
        let requests = await source.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(try repo.syncState(childID: "child").checks["latest"]?.attempts, 1)
        XCTAssertNotNil(try repo.syncState(childID: "child").checks["latest"]?.retryAt)
    }

    func testCancelledFullAuditWaiterDoesNotStartAnotherScan() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try SQLitePaperRepository(database: Database(url: root.appending(path: "sync.sqlite")))
        let source = GatedSchool()
        let sync = SyncPapers(upstream: source, repository: repo, credentialStore: CountingCredentials())
        let daily = Task { try await sync.run(childID: "child", years: [2024], full: false) }
        while await source.details == 0 { await Task.yield() }
        let audit = Task { try await sync.run(childID: "child", years: [2024], full: true) }
        audit.cancel()
        let release = Task {
            for _ in 0..<100 {
                await source.release()
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        defer { release.cancel() }
        _ = try await daily.value
        do {
            _ = try await audit.value
            XCTFail("Cancelled audit must not succeed")
        } catch is CancellationError { }
        let count = await source.details
        XCTAssertEqual(count, 1)
    }

    func testFullAuditRequestedDuringDailyScanRunsAfterIt() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try SQLitePaperRepository(database: Database(url: root.appending(path: "sync.sqlite")))
        let source = CountingSchool()
        let sync = SyncPapers(upstream: source, repository: repo, credentialStore: CountingCredentials())
        let daily = Task { try await sync.run(childID: "child", years: [2026], full: false) }
        // Wait for evidence the daily task has entered its first request.
        while !(await source.started) { await Task.yield() }
        let audit = Task { try await sync.run(childID: "child", years: [2026], full: true) }
        _ = try await daily.value
        _ = try await audit.value
        let count = await source.details
        XCTAssertEqual(count, 2)
        XCTAssertEqual(try repo.all(childID: "child").count, 1)
    }

    func testMissingListMarkerRequiresSuccessfulMatchingListAndClearsOnReturn() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try SQLitePaperRepository(database: Database(url: root.appending(path: "sync.sqlite")))
        let old = PaperSnapshot(key: PaperKey(childID: "child", answerUID: "missing"), subjectID: 1,
            title: "保留卷", rawScore: 80, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: nil)
        _ = try repo.merge([old])
        var state = PaperSyncState()
        state.checks["missing"] = PaperCheckState(year: 2024)
        try repo.saveSyncState(state, childID: "child")
        let source = MissingListSchool()
        let sync = SyncPapers(upstream: source, repository: repo, credentialStore: CountingCredentials())
        _ = try await sync.run(childID: "child", years: [2026])
        XCTAssertNil(try repo.syncState(childID: "child").missingFromList?["missing"])
        await source.configure(fail: true, present: false)
        _ = try await sync.run(childID: "child", years: [2024])
        XCTAssertNil(try repo.syncState(childID: "child").missingFromList?["missing"])
        await source.configure(fail: false, present: false)
        _ = try await sync.run(childID: "child", years: [2024])
        XCTAssertNotNil(try repo.syncState(childID: "child").missingFromList?["missing"])
        XCTAssertEqual(try repo.all(childID: "child").count, 1)
        await source.configure(fail: false, present: true)
        _ = try await sync.run(childID: "child", years: [2024])
        XCTAssertNil(try repo.syncState(childID: "child").missingFromList?["missing"])
    }

    func testScanAndOpenShareInFlightDetailAndCommitOnce() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try SQLitePaperRepository(database: Database(url: root.appending(path: "sync.sqlite")))
        let old = PaperSnapshot(key: PaperKey(childID: "child", answerUID: "shared"), subjectID: 1,
            title: "同一张卷", rawScore: 80, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: nil)
        _ = try repo.merge([old])
        var state = PaperSyncState()
        state.checks["shared"] = PaperCheckState(year: 2024, checkedAt: .distantPast)
        try repo.saveSyncState(state, childID: "child")
        let source = GatedSchool()
        let sync = SyncPapers(upstream: source, repository: repo, credentialStore: CountingCredentials())
        let scan = Task { try await sync.run(childID: "child", years: [2024]) }
        while await source.details == 0 { await Task.yield() }
        let opened = Task { try await sync.refreshPaper(old) }
        // Allow the open request to join while the network response is held.
        try await Task.sleep(for: .milliseconds(100))
        let concurrentRequests = await source.details
        await source.release()
        _ = try await scan.value
        let result = try await opened.value
        XCTAssertEqual(concurrentRequests, 1)
        XCTAssertEqual(result.rawScore, 95)
        XCTAssertEqual(try repo.all(childID: "child").first?.rawScore, 95)
        XCTAssertEqual(try repo.syncState(childID: "child").notice?.revised, 1)
        XCTAssertEqual(try repo.syncState(childID: "child").checks["shared"]?.year, 2024)
    }

    func testOpeningPaperFailureKeepsCachedScoreAndPersistsBackoff() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try Database(url: root.appending(path: "sync.sqlite"))
        let repo = try SQLitePaperRepository(database: database)
        let old = PaperSnapshot(key: PaperKey(childID: "child", answerUID: "old"), subjectID: 1,
            title: "旧卷", rawScore: 80, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: nil)
        _ = try repo.merge([old])
        var state = PaperSyncState()
        state.checks["old"] = PaperCheckState(year: 2024, checkedAt: .distantPast)
        try repo.saveSyncState(state, childID: "child")
        let source = HistorySchool()
        await source.setFailing(true)
        let sync = SyncPapers(upstream: source, repository: repo, credentialStore: CountingCredentials())
        do { _ = try await sync.refreshPaper(old); XCTFail("Expected detail failure") } catch { }
        let reopened = try SQLitePaperRepository(database: database)
        XCTAssertEqual(try reopened.all(childID: "child").first?.rawScore, 80)
        XCTAssertEqual(try reopened.pending(childID: "child").count, 1)
        XCTAssertEqual(try reopened.syncState(childID: "child").checks["old"]?.attempts, 1)
        XCTAssertNil(try reopened.syncState(childID: "child").notice)
        _ = try await sync.refreshPaper(old)
        let requests = await source.requests
        XCTAssertEqual(requests.count, 1)
    }

    func testOpeningStalePaperRefreshesOriginalYearAndUsesCooldown() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try SQLitePaperRepository(database: Database(url: root.appending(path: "sync.sqlite")))
        let old = PaperSnapshot(key: PaperKey(childID: "child", answerUID: "old"), subjectID: 1,
            title: "旧卷", rawScore: 80, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: nil)
        _ = try repo.merge([old])
        var state = PaperSyncState()
        state.checks["old"] = PaperCheckState(year: 2024, checkedAt: .distantPast)
        try repo.saveSyncState(state, childID: "child")
        let source = HistorySchool()
        let sync = SyncPapers(upstream: source, repository: repo, credentialStore: CountingCredentials())
        let updated = try await sync.refreshPaper(old)
        XCTAssertEqual(updated.rawScore, 90)
        _ = try await sync.refreshPaper(old)
        let requests = await source.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.1, 2024)
        XCTAssertEqual(try repo.all(childID: "child").count, 1)
        XCTAssertEqual(try repo.syncState(childID: "child").notice?.revised, 1)
    }

    func testImmediateRefreshDoesNotRepeatNetworkAndFullCheckBypassesCooldown() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try SQLitePaperRepository(database: Database(url: root.appending(path: "sync.sqlite")))
        let source = CountingSchool()
        let sync = SyncPapers(upstream: source, repository: repo, credentialStore: CountingCredentials())
        _ = try await sync.run(childID: "child", years: [2026], full: false)
        let first = await source.details
        XCTAssertEqual(first, 1)
        let notice = try XCTUnwrap(repo.syncState(childID: "child").notice)
        XCTAssertEqual(notice.inserted, 1)
        XCTAssertEqual(notice.revised, 0)
        let second = try await sync.run(childID: "child", years: [2026], full: false)
        XCTAssertEqual(second.checked, 0)
        let unchanged = await source.details
        XCTAssertEqual(unchanged, first)
        _ = try await sync.run(childID: "child", years: [2026], full: true)
        let forced = await source.details
        XCTAssertEqual(forced, 2)
        XCTAssertEqual(try repo.syncState(childID: "child").notice?.id, notice.id)
        try repo.acknowledgeUpdates(childID: "child", noticeID: notice.id)
        _ = try await sync.run(childID: "child", years: [2026], full: true)
        XCTAssertNil(try repo.syncState(childID: "child").notice)
        XCTAssertEqual(try repo.all(childID: "child").count, 1)
        XCTAssertEqual(try repo.syncState(childID: "child").checks["one"]?.year, 2026)
    }
}

private struct CountingCredentials: CredentialStoring {
    func load() throws -> SchoolSession? { SchoolSession(accessToken: "fixture", refreshToken: "fixture", authorizationID: "fixture") }
    func save(_ session: SchoolSession) throws {}
    func clear() throws {}
}
private actor CountingSchool: SchoolPaperFetching {
    private(set) var details = 0
    private(set) var started = false
    func children(accessToken: String) async throws -> [SchoolChild] { [] }
    func years(childID: String, accessToken: String) async throws -> [Int] { [2026] }
    func latest(childID: String, accessToken: String) async throws -> SchoolPaper? {
        started = true
        try await Task.sleep(for: .milliseconds(50))
        return nil
    }
    func papers(childID: String, subjectID: Int, year: Int, accessToken: String) async throws -> [SchoolPaper] {
        subjectID == 1 ? [SchoolPaper(answerUID: "one", subjectID: 1, title: "语文", uploadTime: Date(timeIntervalSince1970: 100), listScore: 90)] : []
    }
    func detail(_ paper: SchoolPaper, childID: String, year: Int, accessToken: String) async throws -> PaperSnapshot {
        details += 1
        return PaperSnapshot(key: PaperKey(childID: childID, answerUID: paper.answerUID), subjectID: 1,
                             title: paper.title, rawScore: 90, degreeScore: nil, classRank: nil,
                             gradeRank: nil, wrongCount: nil, uploadTime: paper.uploadTime)
    }
}

private actor HistorySchool: SchoolPaperFetching {
    private var childEnabled = false
    func enableChild() { childEnabled = true }
    private(set) var latestRequests = 0
    private var failing = false
    private var latestEnabled = false
    func enableLatest() { latestEnabled = true }
    func setFailing(_ value: Bool) { failing = value }
    private(set) var requests: [(String, Int)] = []
    func children(accessToken: String) async throws -> [SchoolChild] { childEnabled ? [SchoolChild(id: "child", name: "fixture")] : [] }
    func years(childID: String, accessToken: String) async throws -> [Int] { [2026, 2024] }
    func latest(childID: String, accessToken: String) async throws -> SchoolPaper? {
        latestRequests += 1
        return latestEnabled ? SchoolPaper(answerUID: "latest", subjectID: 1, title: "最新卷", uploadTime: Date(), listScore: 90) : nil
    }
    func papers(childID: String, subjectID: Int, year: Int, accessToken: String) async throws -> [SchoolPaper] { [] }
    func detail(_ paper: SchoolPaper, childID: String, year: Int, accessToken: String) async throws -> PaperSnapshot {
        requests.append((paper.answerUID, year))
        if failing { throw SchoolAuthError.transport }
        return PaperSnapshot(key: PaperKey(childID: childID, answerUID: paper.answerUID), subjectID: 1,
            title: paper.title, rawScore: 90, degreeScore: nil, classRank: nil, gradeRank: nil,
            wrongCount: nil, uploadTime: paper.uploadTime)
    }
}

private actor GatedSchool: SchoolPaperFetching {
    private(set) var details = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func children(accessToken: String) async throws -> [SchoolChild] { [] }
    func years(childID: String, accessToken: String) async throws -> [Int] { [2024] }
    func latest(childID: String, accessToken: String) async throws -> SchoolPaper? { nil }
    func papers(childID: String, subjectID: Int, year: Int, accessToken: String) async throws -> [SchoolPaper] {
        subjectID == 1 ? [SchoolPaper(answerUID: "shared", subjectID: 1, title: "同一张卷", uploadTime: .distantPast, listScore: 95)] : []
    }
    func detail(_ paper: SchoolPaper, childID: String, year: Int, accessToken: String) async throws -> PaperSnapshot {
        details += 1
        await withCheckedContinuation { waiters.append($0) }
        return PaperSnapshot(key: PaperKey(childID: childID, answerUID: paper.answerUID), subjectID: 1,
            title: paper.title, rawScore: 95, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: nil)
    }
    func release() { let pending = waiters; waiters = []; for waiter in pending { waiter.resume() } }
}

private actor MissingListSchool: SchoolPaperFetching {
    private var fail = false
    private var present = false
    func configure(fail: Bool, present: Bool) { self.fail = fail; self.present = present }
    func children(accessToken: String) async throws -> [SchoolChild] { [] }
    func years(childID: String, accessToken: String) async throws -> [Int] { [2024] }
    func latest(childID: String, accessToken: String) async throws -> SchoolPaper? { nil }
    func papers(childID: String, subjectID: Int, year: Int, accessToken: String) async throws -> [SchoolPaper] {
        if fail && subjectID == 1 { throw SchoolAuthError.invalidResponse }
        return present && subjectID == 1 ? [SchoolPaper(answerUID: "missing", subjectID: 1, title: "保留卷", uploadTime: .distantPast, listScore: 80)] : []
    }
    func detail(_ paper: SchoolPaper, childID: String, year: Int, accessToken: String) async throws -> PaperSnapshot {
        PaperSnapshot(key: PaperKey(childID: childID, answerUID: paper.answerUID), subjectID: paper.subjectID,
            title: paper.title, rawScore: 80, degreeScore: nil, classRank: nil, gradeRank: nil, wrongCount: nil)
    }
}

private struct OfflineSchool: SchoolPaperFetching {
    func children(accessToken: String) async throws -> [SchoolChild] { throw URLError(.notConnectedToInternet) }
    func years(childID: String, accessToken: String) async throws -> [Int] { throw URLError(.notConnectedToInternet) }
    func latest(childID: String, accessToken: String) async throws -> SchoolPaper? { throw URLError(.notConnectedToInternet) }
    func papers(childID: String, subjectID: Int, year: Int, accessToken: String) async throws -> [SchoolPaper] { throw URLError(.notConnectedToInternet) }
    func detail(_ paper: SchoolPaper, childID: String, year: Int, accessToken: String) async throws -> PaperSnapshot { throw URLError(.notConnectedToInternet) }
}

private actor LateChildrenSchool: SchoolPaperFetching {
    private(set) var started = false
    private var continuation: CheckedContinuation<Void, Never>?
    func children(accessToken: String) async throws -> [SchoolChild] {
        started = true
        await withCheckedContinuation { continuation = $0 }
        return [SchoolChild(id: "late", name: "late")]
    }
    func release() { continuation?.resume(); continuation = nil }
    func years(childID: String, accessToken: String) async throws -> [Int] { [] }
    func latest(childID: String, accessToken: String) async throws -> SchoolPaper? { nil }
    func papers(childID: String, subjectID: Int, year: Int, accessToken: String) async throws -> [SchoolPaper] { [] }
    func detail(_ paper: SchoolPaper, childID: String, year: Int, accessToken: String) async throws -> PaperSnapshot { throw SchoolAuthError.invalidResponse }
}
