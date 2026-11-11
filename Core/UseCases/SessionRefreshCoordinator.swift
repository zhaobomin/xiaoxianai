import Foundation

/// One refresh per expired session, shared by score and content requests.
actor SessionRefreshCoordinator {
    static let shared = SessionRefreshCoordinator()
    private struct Active {
        let session: SchoolSession
        let task: Task<SchoolSession, Error>
    }
    private var running: [UUID: Active] = [:]

    func refresh(_ expired: SchoolSession, credentials: any CredentialStoring,
                 authentication: any SchoolAuthenticating) async throws -> SchoolSession {
        if await AuthenticationRecovery.shared.required,
           await AuthenticationRecovery.shared.expiredScope == expired.accountScope { throw SchoolAuthError.expired }
        guard let current = try credentials.load() else { throw SchoolAuthError.expired }
        if current != expired {
            guard let scope = expired.accountScope, current.accountScope == scope else { throw SchoolAuthError.expired }
            return current
        }
        if let active = running.values.first(where: { $0.session == expired }) {
            return try await active.task.value
        }
        let id = UUID()
        let task = Task {
            let result: SchoolSession
            do { result = try await authentication.refresh(expired) }
            catch SchoolAuthError.expired {
                if try credentials.load() == expired {
                    await AuthenticationRecovery.shared.report(scope: expired.accountScope)
                }
                throw SchoolAuthError.expired
            }
            var refreshed = result
            refreshed.accountScope = expired.accountScope
            try credentials.replace(expired, with: refreshed)
            return refreshed
        }
        running[id] = Active(session: expired, task: task)
        defer { running[id] = nil }
        return try await task.value
    }
}
