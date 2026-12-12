import Foundation

/// Which accounts keep their Gmail page. A loaded Gmail page costs roughly 0.5–1.5 GB, so only
/// the most recently selected few keep one; the rest are checked through the feed.
public struct PagePool: Equatable, Sendable {
    public static let defaultLimit = 3

    /// At least 1: the selected account always has its page.
    public let limit: Int
    /// Most recently selected first.
    public private(set) var recent: [UUID] = []

    public init(limit: Int = PagePool.defaultLimit) {
        self.limit = max(limit, 1)
    }

    /// The account was selected. - Returns: the accounts that lose their page now.
    @discardableResult
    public mutating func select(_ id: UUID) -> [UUID] {
        recent = [id] + recent.filter { $0 != id }
        let dropped = Array(recent.dropFirst(limit))
        recent = Array(recent.prefix(limit))
        return dropped
    }

    public func keeps(_ id: UUID) -> Bool { recent.contains(id) }

    /// The account was removed.
    public mutating func remove(_ id: UUID) {
        recent.removeAll { $0 == id }
    }
}

/// Pages of accounts out of sight are closed after a while (or at once when macOS runs short of
/// memory): a Gmail page holds 0.5–1.5 GB, and an account without a page is still counted and
/// notified through its feed. Coming back loads Gmail again.
public enum IdlePages {
    /// How long an account's page stays after another account is selected.
    public static let releaseAfter: TimeInterval = 10 * 60

    /// Whether a page showing `view` (its location hash) may be closed: not while it shows
    /// Gmail's settings (unsaved changes) or a message being written in the page.
    public static func mayRelease(view: String) -> Bool {
        let view = view.lowercased()
        return !view.hasPrefix("#settings") && !view.contains("compose=")
    }
}
