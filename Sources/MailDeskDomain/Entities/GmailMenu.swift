import Foundation

/// What an account's Gmail page reported about its left menu (see the Platform's Gmail menu
/// script). Gmail's markup changes without notice, so the menu only moves into the sidebar
/// once a probe has confirmed the layout.
public struct GmailMenuSnapshot: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        /// Not probed yet, or Gmail is re-rendering.
        case pending
        /// The menu is in the sidebar.
        case active
        /// The probe failed; Gmail's own menu stays visible. Carries the reason.
        case unavailable(String)
        /// The user turned the feature off.
        case disabled

        /// The probe has seen Gmail's mail list (or given up on the layout): Gmail is drawn.
        public var pageIsDrawn: Bool {
            switch self {
            case .active, .unavailable: true
            case .pending, .disabled: false
            }
        }
    }

    public struct Item: Equatable, Sendable {
        /// The link's hash as Gmail wrote it, used to navigate.
        public let hash: String
        /// Decoded hash, used to compare with the current location.
        public let key: String
        public let name: String
        public let count: Int

        /// nil unless both hashes start with "#"; a negative count becomes 0.
        public init?(hash: String, key: String, name: String, count: Int) {
            guard hash.hasPrefix("#"), key.hasPrefix("#"), key.count > 1 else { return nil }
            self.hash = hash
            self.key = key
            self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            self.count = max(count, 0)
        }
    }

    public var status: Status
    public var items: [Item]
    /// Decoded `location.hash`.
    public var current: String
    /// Gmail's page language, e.g. "ko", for folders that aren't in the page.
    public var language: String
    /// Gmail's reading pane layout; nil until the quick settings panel has been open once.
    public var readingPane: ReadingPane?
    /// The mail list's pages; nil when no paged list is shown (a conversation, settings).
    public var pager: GmailPager?

    public init(
        status: Status = .pending, items: [Item] = [], current: String = "#inbox",
        language: String = "", readingPane: ReadingPane? = nil, pager: GmailPager? = nil
    ) {
        self.status = status
        self.items = items
        self.current = current
        self.language = language
        self.readingPane = readingPane
        self.pager = pager
    }

    /// At most this many items are kept: a page can't flood the sidebar.
    public static let maxItems = 500

    /// Applies a status. Unavailable and disabled clear the items; pending keeps them while
    /// Gmail re-renders, so the sidebar doesn't jump.
    public mutating func apply(status: Status) {
        self.status = status
        switch status {
        case .unavailable, .disabled: items = []
        case .pending, .active: break
        }
    }

    /// Applies a reported menu; items past `maxItems` are dropped.
    public mutating func apply(items: [Item], current: String?, language: String?) {
        self.items = Array(items.prefix(Self.maxItems))
        if let current, current.hasPrefix("#") { self.current = current }
        if let language { self.language = language }
    }
}

/// Gmail's reading pane layouts, as named by the quick settings radios (`data-reading-pane-mode`).
public enum ReadingPane: String, CaseIterable, Identifiable, Sendable {
    case nosplit, vertical, horizontal

    public var id: String { rawValue }
}

/// Where the shown mail list is among its pages, as Gmail's pager says: its range ("51–100 of
/// 1,234", in the page's language, shown as is) and whether there are older or newer pages.
public struct GmailPager: Equatable, Sendable {
    public let range: String
    public let hasOlder: Bool
    public let hasNewer: Bool

    /// Longer ranges are cut; the range is one line, trimmed (it may be empty).
    public static let maxRange = 40

    public init(range: String, hasOlder: Bool, hasNewer: Bool) {
        let line = range.split(whereSeparator: \.isNewline).joined(separator: " ")
        self.range = String(line.trimmingCharacters(in: .whitespaces).prefix(Self.maxRange))
        self.hasOlder = hasOlder
        self.hasNewer = hasNewer
    }
}
