import Foundation

// Pages without a connection to Gmail: the window shows why (or an extension's view) instead of
// a blank page, and they try again when the connection comes back.
extension AppCoordinator {
    /// A page's load failed; `offline` when it was for want of a connection
    /// (`NetworkFailure.isOffline`), otherwise nothing changes.
    public func pageFailed(for id: UUID, offline: Bool) {
        guard offline, pages.hasPage(id), !pages.unreachable.contains(id) else { return }
        pages.markUnreachable(id)
        log.note("Account \(accounts.list.position(of: id)) can't reach Gmail")
    }

    /// A page reached Gmail (or Google's sign-in).
    public func pageArrived(for id: UUID) {
        pages.markReached(id)
    }

    /// The Mac is online again: every page that couldn't reach Gmail tries again.
    public func networkReturned() {
        for id in pages.unreachable { retryPage(id) }
    }

    /// Loads the account's page again (Try Again).
    public func retryPage(_ id: UUID) {
        pages.page(for: id)?.reload()
    }
}

/// Which failed loads mean the Mac couldn't reach Gmail at all, by `URLError`'s codes (not a
/// page Gmail refused or a load stopped on purpose).
public enum NetworkFailure {
    static let offlineCodes: Set<URLError.Code> = [
        .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
        .dnsLookupFailed, .timedOut, .internationalRoamingOff, .dataNotAllowed, .callIsActive,
        .secureConnectionFailed,
    ]

    public static func isOffline(domain: String, code: Int) -> Bool {
        domain == NSURLErrorDomain && offlineCodes.contains(URLError.Code(rawValue: code))
    }
}
