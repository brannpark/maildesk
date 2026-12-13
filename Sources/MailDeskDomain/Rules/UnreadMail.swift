import Foundation

/// What Gmail's window title tells about the account, e.g. "Inbox (12) - me@example.com - Gmail".
/// Gmail updates the title as mail arrives, which makes it the cheapest unread signal.
public struct PageTitle: Equatable, Sendable {
    /// Unread conversations in the current view; 0 when the title shows no count.
    public let unread: Int
    /// Whether the title shows a count at all: an open message's title is its subject.
    public let hasCount: Bool
    /// The signed-in address, when the title contains one.
    public let email: String?

    public init(unread: Int, hasCount: Bool, email: String?) {
        self.unread = max(unread, 0)
        self.hasCount = hasCount
        self.email = EmailAddress.normalized(email)
    }

    /// Whether this title's count is the inbox's unread count, for the page showing `view`
    /// (the location's hash without "#": "inbox", "starred", "inbox/<id>").
    ///
    /// The count is the current view's: another folder's title has none (read as 0), and coming
    /// back to the inbox would look like new mail. An open message's title is its subject, so
    /// there only a shown count counts. While loading the title is just "Gmail": no address, no
    /// count, and not a 0.
    public func inboxCount(view: String) -> Int? {
        guard email != nil else { return nil }
        let view = view.lowercased()
        let inInbox = view.isEmpty || view == "inbox" || view.hasPrefix("inbox?")
        guard inInbox || (view.hasPrefix("inbox/") && hasCount) else { return nil }
        return unread
    }
}

/// Unread count per account, and their sum for the Dock.
public struct UnreadTally: Equatable, Sendable {
    public private(set) var values: [UUID: Int] = [:]

    public init() {}

    /// The sum; it stops at `Int.max` rather than overflowing.
    public var total: Int {
        values.values.reduce(0) { sum, value in
            let (result, overflow) = sum.addingReportingOverflow(value)
            return overflow ? .max : result
        }
    }

    public func count(for id: UUID) -> Int { values[id] ?? 0 }

    /// Records a count (nil forgets the account; a negative count is 0).
    /// - Returns: whether it changed.
    @discardableResult
    public mutating func set(_ count: Int?, for id: UUID) -> Bool {
        let value = count.map { max($0, 0) }
        guard values[id] != value else { return false }
        values[id] = value
        return true
    }

    /// The Dock badge: the total, or nothing at 0.
    public var badgeLabel: String? {
        let total = total
        return total == 0 ? nil : String(total)
    }
}

/// Gmail's unread feed for an account without a page: the inbox's unread count and the newest
/// unread messages (Gmail lists at most 20).
public struct FeedSummary: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public let id: String
        public let arrived: Date?
        public let sender: String?
        public let subject: String?

        public init(id: String, arrived: Date?, sender: String?, subject: String?) {
            self.id = id
            self.arrived = arrived
            self.sender = sender.flatMap(Self.clean)
            self.subject = subject.flatMap(Self.clean)
        }

        private static func clean(_ text: String) -> String? {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    public let unread: Int
    /// Newest first, ids unique (a repeated id keeps its first entry).
    public let entries: [Entry]

    public init(unread: Int, entries: [Entry]) {
        self.unread = max(unread, 0)
        var seen = Set<String>()
        self.entries = entries.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
    }
}

/// New mail found in the feed: how many, and the newest one to name.
public struct NewMail: Equatable, Sendable {
    public let count: Int
    public let newest: FeedSummary.Entry
}

/// Tells new mail from the feed for an account without a page. A message is new if the last
/// check didn't list it and it arrived since. The count alone can't tell: it also rises when
/// mail is marked unread, and stays put when one message comes and another is read. The arrival
/// time keeps out mail marked unread again, and older mail that comes into view once newer mail
/// is read (the feed lists only the newest 20).
public struct NewMailDetector: Sendable {
    /// Within a few minutes the Mac's clock and Gmail's arrival times can disagree, and mail can
    /// show up in the feed a little after it arrived.
    public static let clockSlack: TimeInterval = 120

    private struct Seen: Sendable {
        let ids: Set<String>
        /// nil when the feed hasn't been read yet (the account's page just closed).
        let unread: Int?
        /// Mail that arrived before this isn't new.
        let since: Date
    }

    /// Kept in memory only: after launch the first check just notes what is there.
    private var seen: [UUID: Seen] = [:]

    public init() {}

    /// The account's page closed at `now`: Gmail's page told about mail until then, and the feed
    /// takes over from there.
    public mutating func pageClosed(_ id: UUID, at now: Date) {
        seen[id] = Seen(ids: [], unread: nil, since: now)
    }

    /// The account has a page again, or is gone: forget what the feed showed.
    public mutating func forget(_ id: UUID) {
        seen[id] = nil
    }

    /// Records a check and returns the mail that is new since the last one; nil for the first
    /// check (a baseline) and when nothing is new. Entries without an arrival time aren't new:
    /// there is no telling when they came.
    public mutating func check(_ summary: FeedSummary, for id: UUID, at now: Date) -> NewMail? {
        let before = seen[id]
        seen[id] = Seen(
            ids: Set(summary.entries.map(\.id)), unread: summary.unread,
            since: now.addingTimeInterval(-Self.clockSlack))
        guard let before else { return nil }
        let new = summary.entries.filter { entry in
            !before.ids.contains(entry.id) && (entry.arrived.map { $0 > before.since } ?? false)
        }
        guard let newest = new.first else { return nil }
        // Every listed entry is new: more may have come than the feed lists.
        var count = new.count
        if new.count == summary.entries.count, let unread = before.unread {
            count = max(count, summary.unread - unread)
        }
        return NewMail(count: count, newest: newest)
    }
}

/// A macOS notification about new mail.
public struct MailNotice: Equatable, Sendable {
    public let title: String
    /// The account the mail came to.
    public let subtitle: String
    public let body: String
    public let accountID: UUID
    /// Gmail's own notification it shows, as its page named it: clicking hands the click back to
    /// it, and Gmail opens the mail. nil for mail told from the feed.
    public let pageNote: String?
    /// For one message told from the feed, its conversation (`GmailLinks.conversation`): there is
    /// no Gmail notification to hand the click to, so the click opens it.
    public let conversation: String?

    public init(
        title: String, subtitle: String, body: String, accountID: UUID, pageNote: String? = nil,
        conversation: String? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.accountID = accountID
        self.pageNote = pageNote
        self.conversation = conversation
    }

    /// One message: its sender and subject. Several: how many, and the newest.
    public init(_ mail: NewMail, accountName: String, accountID: UUID) {
        if mail.count == 1 {
            self.init(
                title: mail.newest.sender ?? String(localized: "New message"), subtitle: accountName,
                body: mail.newest.subject ?? "", accountID: accountID,
                conversation: GmailLinks.conversation(feedEntryID: mail.newest.id))
        } else {
            // Several: the inbox, where they all are.
            let latest = [mail.newest.sender, mail.newest.subject].compactMap { $0 }.joined(separator: ": ")
            self.init(
                title: String(localized: "\(mail.count) new messages"), subtitle: accountName, body: latest,
                accountID: accountID)
        }
    }
}
