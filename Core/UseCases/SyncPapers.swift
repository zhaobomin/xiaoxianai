import Foundation

struct SyncReport: Sendable {
    let discovered: Int
    let checked: Int
    let inserted: Int
    let revised: Int
    let failures: Int
}

enum SyncProgress: Sendable {
    case latestChecked
    case discovered(Int)
    case checked(Int, Int)
}

actor SyncPapers {
    private let upstream: any SchoolPaperFetching
    private let repository: any PaperStoring
    private let credentialStore: any CredentialStoring
    private let authentication: any SchoolAuthenticating
    private var running: [String: (id: UUID, full: Bool, task: Task<SyncReport, Error>)] = [:]

    init(upstream: any SchoolPaperFetching, repository: any PaperStoring, credentialStore: any CredentialStoring,
         authentication: any SchoolAuthenticating) {
        self.upstream = upstream
        self.repository = repository
        self.credentialStore = credentialStore
        self.authentication = authentication
    }

    func run(childID: String, year: Int, onProgress: (@Sendable (SyncProgress) async -> Void)? = nil) async throws -> SyncReport {
        try await run(childID: childID, years: [year], onProgress: onProgress)
    }

    func run(childID: String, years: [Int], full: Bool = true, onProgress: (@Sendable (SyncProgress) async -> Void)? = nil) async throws -> SyncReport {
        try Task.checkCancellation()
        if let active = running[childID] {
            let report = try await active.task.value
            try Task.checkCancellation()
            if !full || active.full { return report }
            // A full audit arriving during a daily scan must still audit all papers.
            if running[childID]?.id == active.id { running[childID] = nil }
            return try await run(childID: childID, years: years, full: true, onProgress: onProgress)
        }
        let id = UUID()
        let task = Task { try await self.perform(childID: childID, years: years, full: full, onProgress: onProgress) }
        running[childID] = (id, full, task)
        defer { if running[childID]?.id == id { running[childID] = nil } }
        return try await task.value
    }

    private var detailTasks: [PaperKey: Task<PaperSnapshot, Error>] = [:]
    private var requests: [PaperKey: (id: UUID, task: Task<PaperSnapshot, Error>)] = [:]

    private func fetchDetail(_ paper: SchoolPaper, childID: String, year: Int, session: SchoolSession) async throws -> PaperSnapshot {
        let key = PaperKey(childID: childID, answerUID: paper.answerUID)
        if let active = requests[key] { return try await active.task.value }
        let id = UUID()
        let task = Task { try await upstream.detail(paper, childID: childID, year: year, accessToken: session.accessToken) }
        requests[key] = (id, task)
        defer { if requests[key]?.id == id { requests[key] = nil } }
        return try await task.value
    }


    func refreshPaper(_ paper: PaperSnapshot) async throws -> PaperSnapshot {
        if let task = detailTasks[paper.key] { return try await task.value }
        let task = Task { try await self.checkPaper(paper) }
        detailTasks[paper.key] = task
        defer { detailTasks[paper.key] = nil }
        return try await task.value
    }

    private func checkPaper(_ paper: PaperSnapshot) async throws -> PaperSnapshot {
        let childID = paper.key.childID
        let now = Date()
        var state = try repository.syncState(childID: childID)
        let current = try repository.all(childID: childID).first { $0.key == paper.key } ?? paper
        if let checked = state.checks[paper.key.answerUID]?.checkedAt, now.timeIntervalSince(checked) < 300 { return current }
        if let retry = state.checks[paper.key.answerUID]?.retryAt, retry > now { return current }
        // Never guess a school year for an imported record without discovery metadata.
        guard let check = state.checks[paper.key.answerUID] else { return current }
        guard var session = try credentialStore.load() else { throw SchoolAuthError.expired }
        let source = SchoolPaper(answerUID: current.key.answerUID, subjectID: current.subjectID,
            title: current.title, uploadTime: current.uploadTime ?? .distantPast, listScore: current.rawScore)
        try repository.stage([source], childID: childID)
        do {
            let snapshot: PaperSnapshot
            do { snapshot = try await fetchDetail(source, childID: childID, year: check.year, session: session) }
            catch SchoolAuthError.expired {
                session = try await SessionRefreshCoordinator.shared.refresh(session, credentials: credentialStore, authentication: authentication)
                snapshot = try await fetchDetail(source, childID: childID, year: check.year, session: session)
            }
            try Task.checkCancellation()
            _ = try repository.complete(source, childID: childID, snapshot: snapshot)
            state = try repository.syncState(childID: childID)
            state.checks[paper.key.answerUID] = PaperCheckState(year: check.year, checkedAt: now)
            try repository.saveSyncState(state, childID: childID)
            return snapshot
        } catch is CancellationError { throw CancellationError() }
        catch {
            state = try repository.syncState(childID: childID)
            let attempts = (state.checks[paper.key.answerUID]?.attempts ?? 0) + 1
            state.checks[paper.key.answerUID] = PaperCheckState(year: check.year, checkedAt: check.checkedAt,
                retryAt: now.addingTimeInterval(min(3600, 30 * pow(2, Double(min(attempts, 7))))), attempts: attempts)
            try repository.saveSyncState(state, childID: childID)
            throw error
        }
    }

    func cancelAll() async {
        let network = requests.values.map(\.task)
        let details = Array(detailTasks.values)
        let scans = running.values.map(\.task)
        for task in network { task.cancel() }
        for task in details { task.cancel() }
        for task in scans { task.cancel() }
        for task in network { _ = try? await task.value }
        for task in details { _ = try? await task.value }
        for task in scans { _ = try? await task.value }
    }

    private func perform(childID: String, years: [Int], full: Bool, onProgress: (@Sendable (SyncProgress) async -> Void)?) async throws -> SyncReport {
        guard let session = try credentialStore.load() else { throw SchoolAuthError.expired }
        do { return try await performWithSession(childID: childID, years: years, full: full, session: session, onProgress: onProgress) }
        catch SchoolAuthError.expired {
            let refreshed = try await SessionRefreshCoordinator.shared.refresh(session, credentials: credentialStore, authentication: authentication)
            return try await performWithSession(childID: childID, years: years, full: full, session: refreshed, onProgress: onProgress)
        }
    }

    private func performWithSession(childID: String, years: [Int], full: Bool, session: SchoolSession,
                                    onProgress: (@Sendable (SyncProgress) async -> Void)?) async throws -> SyncReport {
        let orderedYears = Array(Set(years)).sorted(by: >)
        guard let latestYear = orderedYears.first else { throw SchoolAuthError.invalidResponse }
        let now = Date()
        var state = try repository.syncState(childID: childID)
        let stored = try repository.all(childID: childID)
        let backlogAtStart = try repository.pending(childID: childID)
        let overdueHistory = state.checks.values.contains { $0.checkedAt.map { now.timeIntervalSince($0) >= 86400 } ?? true }
        if !full, backlogAtStart.isEmpty, !overdueHistory, let last = state.discoveredAt, now.timeIntervalSince(last) < 300 {
            return SyncReport(discovered: stored.count, checked: 0, inserted: 0, revised: 0, failures: 0)
        }
        var discovered: [String: SchoolPaper] = [:]
        var checked = 0, inserted = 0, revised = 0, failures = 0
        let includeHistory = full || state.historyDiscoveredAt.map { now.timeIntervalSince($0) >= 86400 } ?? true
        let latest = try await upstream.latest(childID: childID, accessToken: session.accessToken)
        if let latest { discovered[latest.answerUID] = latest }
        // The newest result is committed before listing history.
        var attemptedLatest: String?
        if let latest, (full || state.checks[latest.answerUID]?.checkedAt == nil),
           full || (state.checks[latest.answerUID]?.retryAt.map { $0 <= now } ?? true) {
            attemptedLatest = latest.answerUID
            if state.checks[latest.answerUID] == nil { state.checks[latest.answerUID] = PaperCheckState(year: latestYear) }
            let year = state.checks[latest.answerUID]?.year ?? latestYear
            try repository.stage([latest], childID: childID)
            do {
                let snapshot = try await fetchDetail(latest, childID: childID, year: year, session: session)
                try Task.checkCancellation()
                let change = try repository.complete(latest, childID: childID, snapshot: snapshot)
                inserted += change.inserted.count; revised += change.revised.count; checked += 1

                state.checks[latest.answerUID] = PaperCheckState(year: year, checkedAt: now)
                try repository.saveSyncState(state, childID: childID)
                await onProgress?(.latestChecked)
            } catch SchoolAuthError.expired { throw SchoolAuthError.expired }
            catch is CancellationError { throw CancellationError() }
            catch {
                failures += 1
                let attempts = (state.checks[latest.answerUID]?.attempts ?? 0) + 1
                state.checks[latest.answerUID] = PaperCheckState(year: year,
                    checkedAt: state.checks[latest.answerUID]?.checkedAt,
                    retryAt: now.addingTimeInterval(min(3600, 30 * pow(2, Double(min(attempts, 7))))), attempts: attempts)
                try repository.saveSyncState(state, childID: childID)
            }
        }
        let failuresBeforeLists = failures
        var verifiedLists: [Int: [Int: Set<String>]] = [:]
        for year in orderedYears where year == latestYear || includeHistory {
            for subjectID in 1...9 {
                try Task.checkCancellation()
                do {
                    let papers = try await upstream.papers(childID: childID, subjectID: subjectID, year: year, accessToken: session.accessToken)
                    verifiedLists[year, default: [:]][subjectID] = Set(papers.map(\.answerUID))
                    for paper in papers {
                        discovered[paper.answerUID] = paper
                        if state.checks[paper.answerUID] == nil { state.checks[paper.answerUID] = PaperCheckState(year: year) }
                        else { state.checks[paper.answerUID]?.year = year }
                    }
                } catch SchoolAuthError.expired { throw SchoolAuthError.expired }
                catch is CancellationError { throw CancellationError() }
                catch { failures += 1 }
            }
        }
        let listsSucceeded = failures == failuresBeforeLists
        var missing = state.missingFromList ?? [:]
        for snapshot in stored {
            let id = snapshot.key.answerUID
            guard let year = state.checks[id]?.year,
                  let listed = verifiedLists[year]?[snapshot.subjectID] else { continue }
            if listed.contains(id) { missing[id] = nil }
            else if missing[id] == nil { missing[id] = now }
        }
        state.missingFromList = missing
        state.listPresenceCheckedAt = now
        let backlog = try repository.pending(childID: childID)
        for paper in backlog where discovered[paper.answerUID] == nil { discovered[paper.answerUID] = paper }
        // Known records absent from a list remain eligible for revision checks.
        for snapshot in stored where discovered[snapshot.key.answerUID] == nil {
            discovered[snapshot.key.answerUID] = SchoolPaper(answerUID: snapshot.key.answerUID,
                subjectID: snapshot.subjectID, title: snapshot.title, uploadTime: snapshot.uploadTime ?? .distantPast,
                listScore: snapshot.rawScore)
        }
        let indexed = Dictionary(uniqueKeysWithValues: stored.map { ($0.key.answerUID, $0) })
        let alreadyChecked = latest.flatMap { state.checks[$0.answerUID]?.checkedAt == now ? $0.answerUID : nil }
        let eligible = discovered.values.filter { paper in
            if paper.answerUID == attemptedLatest { return false }
            return full || state.checks[paper.answerUID]?.retryAt.map { $0 <= now } ?? true
        }
        let immediate = eligible.filter { paper in
            guard let old = indexed[paper.answerUID] else { return true }
            return full || paper.uploadTime > now.addingTimeInterval(-30 * 86400) ||
                old.title != paper.title || (paper.listScore != nil && old.rawScore != paper.listScore)
        }
        let immediateIDs = Set(immediate.map(\.answerUID))
        let historical = eligible.filter { !immediateIDs.contains($0.answerUID) &&
            (state.checks[$0.answerUID]?.checkedAt.map { now.timeIntervalSince($0) >= 86400 } ?? true)
        }.sorted { (state.checks[$0.answerUID]?.checkedAt ?? .distantPast) < (state.checks[$1.answerUID]?.checkedAt ?? .distantPast) }
        let selected = immediate.sorted { $0.uploadTime > $1.uploadTime } + Array(historical.prefix(10))
        try repository.stage(selected, childID: childID)
        // Save discovered years before any potentially interrupted detail request.
        try repository.saveSyncState(state, childID: childID)
        await onProgress?(.discovered(discovered.count))
        for paper in selected {
            try Task.checkCancellation()
            let year = state.checks[paper.answerUID]?.year ?? latestYear
            do {
                let snapshot = try await fetchDetail(paper, childID: childID, year: year, session: session)
                try Task.checkCancellation()
                let change = try repository.complete(paper, childID: childID, snapshot: snapshot)
                inserted += change.inserted.count; revised += change.revised.count; checked += 1

                state.checks[paper.answerUID] = PaperCheckState(year: year, checkedAt: now)
                try repository.saveSyncState(state, childID: childID)
                await onProgress?(.checked(checked, selected.count + (alreadyChecked == nil ? 0 : 1)))
            } catch SchoolAuthError.expired { throw SchoolAuthError.expired }
            catch is CancellationError { throw CancellationError() }
            catch {
                failures += 1
                let attempts = (state.checks[paper.answerUID]?.attempts ?? 0) + 1
                state.checks[paper.answerUID] = PaperCheckState(year: year,
                    checkedAt: state.checks[paper.answerUID]?.checkedAt,
                    retryAt: now.addingTimeInterval(min(3600, 30 * pow(2, Double(min(attempts, 7))))), attempts: attempts)
                try repository.saveSyncState(state, childID: childID)
            }
        }
        if listsSucceeded {
            state.discoveredAt = now
            if includeHistory { state.historyDiscoveredAt = now }
        }
        try repository.saveSyncState(state, childID: childID)
        return SyncReport(discovered: discovered.count, checked: checked, inserted: inserted, revised: revised, failures: failures)
    }
}
