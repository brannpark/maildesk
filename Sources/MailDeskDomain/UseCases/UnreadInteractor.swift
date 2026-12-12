import Combine
import Foundation

/// Unread counts (sidebar and Dock) and new-mail notifications.
///
/// An account with a page gets Gmail's own notifications only: Gmail knows what is new and
/// follows the account's choice (all, important, none). Don't add a fallback from the count:
/// it also rises when mail is marked unread, and a page's title counts only the current view.
/// Accounts without a page are checked through the feed every minute.
@MainActor
public final class UnreadInteractor: ObservableObject {
    @Published public private(set) var tally = UnreadTally()

    public static let firstCheckDelay: TimeInterval = 3
    public static let checkInterval: TimeInterval = 60

    private let accounts: AccountsInteractor
    private let pages: PagesInteractor
    private let stores: WebsiteDataStores
    private let feed: UnreadFeedSource
    private let notices: NoticeCenter
    private let badge: DockBadge
    private let clock: Clock
    private let log: EventLog
    /// Whether an account's Gmail notifications are known to be off; the feed follows that.
    private let gmailNotificationsOff: (UUID) -> Bool
    private var detector = NewMailDetector()
    private var polling: Task<Void, Never>?

    public init(
        accounts: AccountsInteractor, pages: PagesInteractor, stores: WebsiteDataStores,
        feed: UnreadFeedSource, notices: NoticeCenter, badge: DockBadge, clock: Clock, log: EventLog,
        gmailNotificationsOff: @escaping (UUID) -> Bool
    ) {
        self.accounts = accounts
        self.pages = pages
        self.stores = stores
        self.feed = feed
        self.notices = notices
        self.badge = badge
        self.clock = clock
        self.log = log
        self.gmailNotificationsOff = gmailNotificationsOff
    }

    /// Checks accounts without a page now and then every `checkInterval`, until `stopPolling`.
    public func startPolling() {
        polling?.cancel()
        polling = Task { [weak self, clock] in
            do {
                try await clock.sleep(for: Self.firstCheckDelay)
                while !Task.isCancelled {
                    await self?.checkAccountsWithoutPage()
                    try await clock.sleep(for: Self.checkInterval)
                }
            } catch {}
        }
    }

    public func stopPolling() {
        polling?.cancel()
        polling = nil
    }

    // MARK: Pages

    /// Gmail's page title changed (nil when it isn't a Gmail title). `view` is the location's
    /// hash without "#".
    public func titleChanged(_ title: PageTitle?, view: String, for id: UUID) {
        guard let title, accounts.account(id) != nil else { return }
        accounts.recordAddress(title.email, for: id)
        if let count = title.inboxCount(view: view) { setCount(count, for: id) }
    }

    /// Gmail raised its own desktop notification (forwarded by the page, which names it
    /// `note`). Without a title it says "Gmail", like Gmail's own.
    public func gmailNotification(title: String?, body: String?, note: String? = nil, for id: UUID) {
        guard let account = accounts.account(id) else { return }
        let title = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        notices.post(
            MailNotice(
                title: title.isEmpty ? "Gmail" : title, subtitle: account.displayName,
                body: body ?? "", accountID: id, pageNote: note))
    }

    /// The account's page closed: from now on the feed tells about its mail.
    public func pageClosed(_ id: UUID) {
        detector.pageClosed(id, at: clock.now)
    }

    /// The account has a page again: its notifications are Gmail's.
    public func pageOpened(_ id: UUID) {
        detector.forget(id)
    }

    /// The account was removed or signed out.
    public func forget(_ id: UUID) {
        detector.forget(id)
        setCount(nil, for: id)
    }

    // MARK: Feed

    public func checkAccountsWithoutPage() async {
        for account in accounts.accounts where !pages.hasPage(account.id) {
            let id = account.id
            let position = accounts.list.position(of: id)
            let cookies = await stores.cookies(for: id)
            guard let summary = await feed.summary(cookies: cookies, position: position),
                // The account may have gone, or got a page, while the feed was read.
                let current = accounts.account(id), !pages.hasPage(id)
            else { continue }
            setCount(summary.unread, for: id)
            feedChecked(summary, for: current)
        }
    }

    private func feedChecked(_ summary: FeedSummary, for account: Account) {
        let id = account.id
        guard let mail = detector.check(summary, for: id, at: clock.now) else { return }
        let position = accounts.list.position(of: id)
        // Gmail turned notifications off for this account; follow that here too.
        if gmailNotificationsOff(id) {
            log.note("Account \(position): \(mail.count) new in the feed, Gmail's notifications off")
            return
        }
        log.note("Account \(position): \(mail.count) new in the feed")
        notices.post(MailNotice(mail, accountName: account.displayName, accountID: id))
    }

    private func setCount(_ count: Int?, for id: UUID) {
        guard tally.set(count, for: id) else { return }
        badge.setBadge(tally.badgeLabel)
    }
}
