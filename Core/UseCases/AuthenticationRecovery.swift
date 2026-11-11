import Foundation

/// Account-scoped recovery signal. A cancelled prompt is shown again only on explicit retry.
@MainActor @Observable
final class AuthenticationRecovery {
    static let shared = AuthenticationRecovery()
    private(set) var expiredScope: String?
    private(set) var required = false
    var presented = false
    func report(scope: String?) {
        guard let scope else { return }
        if expiredScope != scope { required = false }
        expiredScope = scope
        if !required { required = true; presented = true }
    }
    func retry() { if required { presented = true } }
    func resolved() { required = false; presented = false; expiredScope = nil }
}
