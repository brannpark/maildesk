import Combine
import Foundation
import MailDeskDomain

// Test doubles for the Domain's ports, copied from Tests/MailDeskDomainTests/Fakes.swift (test
// targets can't import each other) and adapted: pages can hold a reading pane change, and the
// World opens pages without starting the coordinator's background work.

// MARK: Waiting for background tasks

/// Lets the main actor run other jobs (tasks the use cases started) until `condition` holds.
/// Bounded, so a broken expectation fails instead of hanging. - Returns: whether it held.
@MainActor
@discardableResult
func eventually(_ limit: Int = 20_000, _ condition: () -> Bool) async -> Bool {
    for _ in 0..<limit {
        if condition() { return true }
        await Task.yield()
    }
    return condition()
}

/// Lets queued main-actor jobs run, for checks that something did *not* happen.
@MainActor
func settle(_ rounds: Int = 200) async {
    for _ in 0..<rounds { await Task.yield() }
}

// MARK: Time

/// A clock that only moves when the test says. `sleep(for:)` suspends until `advance(by:)` passes
/// its deadline, and throws `CancellationError` when its task is cancelled.
@MainActor
final class FakeClock: Clock {
    private struct Sleeper {
        let id: Int
        let deadline: Date
        let continuation: CheckedContinuation<Void, Error>
    }

    private(set) var now: Date
    private var sleepers: [Sleeper] = []
    private var nextID = 0
    /// Every requested sleep, in order.
    private(set) var requested: [TimeInterval] = []

    init(now: Date = Date(timeIntervalSinceReferenceDate: 800_000_000)) {
        self.now = now
    }

    var sleeping: Int { sleepers.count }
    /// Runs as a sleep ends, before its task goes on (e.g. to cancel it just then).
    var onWake: (() -> Void)?

    func sleep(for seconds: TimeInterval) async throws {
        requested.append(seconds)
        let id = nextID
        nextID += 1
        let deadline = now.addingTimeInterval(seconds.isNaN ? 0 : seconds)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else if deadline <= now {
                    continuation.resume()
                } else {
                    sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
                }
            }
        } onCancel: {
            Task { @MainActor in self.cancel(id) }
        }
    }

    private func cancel(_ id: Int) {
        guard let index = sleepers.firstIndex(where: { $0.id == id }) else { return }
        sleepers.remove(at: index).continuation.resume(throwing: CancellationError())
    }

    /// Moves time forward and wakes the sleepers that are due, earliest first; between wake-ups
    /// the woken tasks run until they sleep again or finish, so a loop sleeping in steps
    /// shorter than `seconds` wakes once per step.
    func advance(by seconds: TimeInterval) async {
        // Tasks started just before get to their sleep first.
        await settle()
        let target = now.addingTimeInterval(seconds)
        while let next = sleepers.filter({ $0.deadline <= target }).min(by: { $0.deadline < $1.deadline }) {
            sleepers.removeAll { $0.id == next.id }
            now = max(now, next.deadline)
            onWake?()
            next.continuation.resume()
            await settle()
        }
        now = max(now, target)
        await settle()
    }

    /// Sets the time without waking anyone (a clock going backwards or jumping).
    func set(_ date: Date) {
        now = date
    }
}

// MARK: Storage

@MainActor
final class MemoryAccountStore: AccountStore {
    var saved: [Account]
    var saves: [[Account]] = []
    var lastSelection: UUID?
    var selections: [UUID?] = []

    init(_ accounts: [Account] = [], lastSelection: UUID? = nil) {
        saved = accounts
        self.lastSelection = lastSelection
    }

    func loadAccounts() -> [Account] { saved }

    func saveAccounts(_ accounts: [Account]) {
        saved = accounts
        saves.append(accounts)
    }
}

@MainActor
final class MemoryThemeStore: ThemeStore {
    var themes: [UUID: Appearance]
    var saves = 0

    init(_ themes: [UUID: Appearance] = [:]) { self.themes = themes }

    func loadThemes() -> [UUID: Appearance] { themes }

    func saveThemes(_ themes: [UUID: Appearance]) {
        self.themes = themes
        saves += 1
    }
}

@MainActor
final class MemoryConfirmations: NotificationConfirmationStore {
    var confirmed: Set<UUID>
    var foundOff: [UUID: Date] = [:]
    init(_ confirmed: Set<UUID> = []) { self.confirmed = confirmed }
}

@MainActor
final class MemoryPreferences: Preferences {
    var composeInWindow = true
    var openLinksInChrome = false
    var gmailMenuInSidebar = true
    var skipNotificationReminder = false
    var skipGmailNotificationReminder = false
    var tutorialSeen = false
    var checkForUpdates = false
    var askedAboutUpdates = false
    var skippedUpdate: String?
}

// MARK: Pages

@MainActor
final class FakePage: GmailPage {
    enum Call: Equatable {
        case load(URL)
        case reload, goBack, goForward, tearDown
        case openMailbox(String)
        case openFolder(String)
        case showQuickSettings
        case setReadingPane(ReadingPane)
        case showNotificationSetting
        case setGmailMenuInSidebar(Bool)
        case turnPage(older: Bool)
        case clickNotification(String)
        case toggleRead, focusSearch, focusMailList
    }

    let accountID: UUID
    private(set) var calls: [Call] = []
    var readingPaneAnswer: String?

    init(accountID: UUID) { self.accountID = accountID }

    var isTornDown: Bool { calls.contains(.tearDown) }

    func load(_ url: URL) { calls.append(.load(url)) }
    func reload() { calls.append(.reload) }
    func goBack() { calls.append(.goBack) }
    func goForward() { calls.append(.goForward) }
    func tearDown() { calls.append(.tearDown) }
    func openMailbox(_ hash: String) { calls.append(.openMailbox(hash)) }
    func openFolder(_ hash: String) { calls.append(.openFolder(hash)) }
    func showQuickSettings() { calls.append(.showQuickSettings) }
    /// When set, a reading pane change waits for `release()`.
    var holds = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    var waitingCount: Int { waiting.count }

    func setReadingPane(_ pane: ReadingPane) async -> String? {
        calls.append(.setReadingPane(pane))
        if holds { await withCheckedContinuation { waiting.append($0) } }
        return readingPaneAnswer
    }

    func release() {
        let all = waiting
        waiting = []
        for continuation in all { continuation.resume() }
    }
    func showNotificationSetting() { calls.append(.showNotificationSetting) }
    func turnPage(older: Bool) { calls.append(.turnPage(older: older)) }
    func clickNotification(_ note: String) { calls.append(.clickNotification(note)) }
    func toggleRead() { calls.append(.toggleRead) }
    func focusSearch() { calls.append(.focusSearch) }
    func focusMailList() { calls.append(.focusMailList) }
    func setGmailMenuInSidebar(_ enabled: Bool) { calls.append(.setGmailMenuInSidebar(enabled)) }
}

@MainActor
final class FakePageFactory: GmailPageFactory {
    private(set) var made: [FakePage] = []

    func makePage(for accountID: UUID) -> GmailPage {
        let page = FakePage(accountID: accountID)
        made.append(page)
        return page
    }

    func pages(for id: UUID) -> [FakePage] { made.filter { $0.accountID == id } }
}

struct StoreInUse: Error {}

@MainActor
final class FakeDataStores: WebsiteDataStores {
    var cookies: [UUID: [SignInCookies.Cookie]] = [:]
    var cookieReads: [UUID] = []
    var cleared: [UUID] = []
    /// Ids removed successfully, and every attempt.
    var removed: [UUID] = []
    var removeAttempts: [UUID] = []
    /// How many more removals of an id fail before one works.
    var failuresLeft: [UUID: Int] = [:]
    var openStoreIDs: Set<UUID> = []
    var closed: [UUID] = []
    var folders: [String] = []
    var deletedFolders: [UUID] = []

    static let signedIn = [SignInCookies.Cookie(name: "SID", domain: ".google.com", value: "x")]

    func signIn(_ id: UUID) { cookies[id] = Self.signedIn }

    func cookies(for id: UUID) async -> [SignInCookies.Cookie] {
        cookieReads.append(id)
        return cookies[id] ?? []
    }

    func clear(_ id: UUID) async {
        cleared.append(id)
        cookies[id] = nil
    }

    func remove(_ id: UUID) async throws {
        removeAttempts.append(id)
        if let left = failuresLeft[id], left > 0 {
            failuresLeft[id] = left - 1
            throw StoreInUse()
        }
        removed.append(id)
    }

    func close(_ id: UUID) {
        closed.append(id)
        openStoreIDs.remove(id)
    }

    func folderNames() -> [String] { folders }

    func deleteFolder(_ id: UUID) { deletedFolders.append(id) }
}

// MARK: Gmail data

@MainActor
final class FakeFeed: UnreadFeedSource {
    /// Answers per account, taken from the front; the last one repeats. Keyed by the session
    /// cookie's value, which tests set to the account's id.
    var answers: [String: [FeedSummary?]] = [:]
    private(set) var reads: [(cookies: [SignInCookies.Cookie], position: Int)] = []
    /// Runs while a read is in progress (the account can go or get a page meanwhile).
    var during: (() -> Void)?

    func summary(cookies: [SignInCookies.Cookie], position: Int) async -> FeedSummary? {
        reads.append((cookies, position))
        during?()
        guard let key = cookies.first?.value, var list = answers[key], !list.isEmpty else { return nil }
        let answer = list.removeFirst()
        answers[key] = list.isEmpty ? [answer] : list
        return answer
    }
}

@MainActor
final class FakeSettingReader: GmailSettingReader {
    var answers: [UUID: GmailNotificationSetting?] = [:]
    private(set) var reads: [UUID] = []
    /// When set, a read waits for `release()`.
    var holds = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    var during: ((UUID) -> Void)?

    var waitingCount: Int { waiting.count }

    func notificationSetting(for id: UUID) async -> GmailNotificationSetting? {
        reads.append(id)
        if holds { await withCheckedContinuation { waiting.append($0) } }
        during?(id)
        return answers[id] ?? nil
    }

    func release() {
        let all = waiting
        waiting = []
        for continuation in all { continuation.resume() }
    }
}

// MARK: The system

@MainActor
final class FakeNoticeCenter: NoticeCenter {
    var blocks = false
    private(set) var authorizationRequests = 0
    private(set) var posted: [MailNotice] = []
    private(set) var openedSettings = 0

    func requestAuthorization() async { authorizationRequests += 1 }
    func post(_ notice: MailNotice) { posted.append(notice) }
    func systemBlocksNotifications() async -> Bool { blocks }
    func openSystemNotificationSettings() { openedSettings += 1 }
}

@MainActor
final class FakeDockBadge: DockBadge {
    private(set) var labels: [String?] = []
    var current: String? { labels.last ?? nil }
    func setBadge(_ label: String?) { labels.append(label) }
}

@MainActor
final class FakeLinkOpener: LinkOpener {
    private(set) var browser: [(url: URL, chrome: Bool)] = []
    private(set) var other: [URL] = []
    func openInBrowser(_ url: URL, preferChrome: Bool) { browser.append((url, preferChrome)) }
    func openInOtherApp(_ url: URL) { other.append(url) }
}

@MainActor
final class FakeWindows: AppWindows {
    private(set) var signIns = 0
    private(set) var composed: [(url: URL, id: UUID)] = []
    private(set) var broughtToFront = 0
    private(set) var fades = 0
    func openSignIn() { signIns += 1 }
    func openCompose(_ url: URL, accountID: UUID) { composed.append((url, accountID)) }
    func bringMainWindowToFront() { broughtToFront += 1 }
    func prepareAppearanceFade() { fades += 1 }
}

@MainActor
final class FakeDialogs: Dialogs {
    var confirmSignOutAnswer = true
    var confirmRemoveAnswer = true
    var gmailAnswer = (openSettings: false, dontAskAgain: false)
    var systemAnswer = (openSettings: false, dontAskAgain: false)
    private(set) var signOutAsked: [String] = []
    private(set) var removeAsked: [String] = []
    private(set) var explained = 0
    private(set) var gmailReminders: [[String]] = []
    private(set) var systemReminders = 0

    func confirmSignOut(accountName: String) -> Bool {
        signOutAsked.append(accountName)
        return confirmSignOutAnswer
    }
    func confirmRemove(accountName: String) -> Bool {
        removeAsked.append(accountName)
        return confirmRemoveAnswer
    }
    func explainOneAccountPerEntry() { explained += 1 }
    func remindGmailNotificationsOff(accountNames: [String]) -> (openSettings: Bool, dontAskAgain: Bool) {
        gmailReminders.append(accountNames)
        return gmailAnswer
    }
    func remindSystemNotificationsOff() -> (openSettings: Bool, dontAskAgain: Bool) {
        systemReminders += 1
        return systemAnswer
    }
    var updateAnswer = true
    var announceAnswer = (download: false, skip: false)
    private(set) var updateQuestions = 0
    private(set) var announced: [(version: String, current: String)] = []
    private(set) var upToDate: [String] = []
    private(set) var checkFailures = 0
    func askToCheckForUpdates() -> Bool {
        updateQuestions += 1
        return updateAnswer
    }
    func announceUpdate(version: String, current: String) -> (download: Bool, skip: Bool) {
        announced.append((version, current))
        return announceAnswer
    }
    func tellUpToDate(version: String) { upToDate.append(version) }
    func tellUpdateCheckFailed() { checkFailures += 1 }
}

@MainActor
final class FakeLog: EventLog {
    private(set) var notes: [String] = []
    func note(_ message: String) { notes.append(message) }
}

// MARK: Building the use cases

/// Accounts whose session cookie's value is their id, so `FakeFeed` can tell them apart.
@MainActor
func signedInCookies(_ id: UUID) -> [SignInCookies.Cookie] {
    [SignInCookies.Cookie(name: "SID", domain: ".google.com", value: id.uuidString)]
}

/// Everything wired as the app does, with fakes outside.
@MainActor
final class World {
    let clock = FakeClock()
    let accountStore: MemoryAccountStore
    let themeStore: MemoryThemeStore
    let confirmations: MemoryConfirmations
    let preferences = MemoryPreferences()
    let factory = FakePageFactory()
    let stores = FakeDataStores()
    let feed = FakeFeed()
    let reader = FakeSettingReader()
    let notices = FakeNoticeCenter()
    let badge = FakeDockBadge()
    let links = FakeLinkOpener()
    let windows = FakeWindows()
    let dialogs = FakeDialogs()
    let log = FakeLog()
    let pageLog = FakeLog()

    let accounts: AccountsInteractor
    let pages: PagesInteractor
    let theme: ThemeInteractor
    let setup: NotificationSetupInteractor
    let unread: UnreadInteractor
    let coordinator: AppCoordinator

    init(
        accounts list: [Account] = [], lastSelection: UUID? = nil, themes: [UUID: Appearance] = [:],
        confirmed: Set<UUID> = [], pageLimit: Int = PagePool.defaultLimit
    ) {
        accountStore = MemoryAccountStore(list, lastSelection: lastSelection)
        themeStore = MemoryThemeStore(themes)
        confirmations = MemoryConfirmations(confirmed)
        accounts = AccountsInteractor(store: accountStore, clock: clock)
        pages = PagesInteractor(factory: factory, preferences: preferences, limit: pageLimit)
        theme = ThemeInteractor(store: themeStore, windows: windows, selectedID: accounts.selectedID)
        var showSetting: (UUID) -> Void = { _ in }
        setup = NotificationSetupInteractor(
            accounts: accounts, stores: stores, reader: reader, notices: notices, confirmations: confirmations,
            preferences: preferences, dialogs: dialogs, clock: clock, log: log,
            showGmailSetting: { showSetting($0) })
        let setup = setup
        unread = UnreadInteractor(
            accounts: accounts, pages: pages, stores: stores, feed: feed, notices: notices,
            badge: badge, clock: clock, log: log,
            gmailNotificationsOff: { setup.gmailOff.contains($0) })
        coordinator = AppCoordinator(
            accounts: accounts, pages: pages, unread: unread, theme: theme, setup: setup,
            stores: stores, windows: windows, dialogs: dialogs, links: links,
            preferences: preferences, clock: clock, log: pageLog)
        let coordinator = coordinator
        showSetting = { coordinator.showGmailNotificationSetting($0) }
        for account in list { stores.cookies[account.id] = signedInCookies(account.id) }
    }

    func fakePage(_ id: UUID) -> FakePage? { pages.page(for: id) as? FakePage }

    /// The selected account's page, as `AppCoordinator.start()` would open it (without the
    /// polling and launch checks it starts too).
    @discardableResult
    func showSelected() -> FakePage? {
        guard let id = accounts.selectedID else { return nil }
        pages.show(id)
        return fakePage(id)
    }

    /// Gmail's menu moved into the sidebar on the account's page, showing `current`.
    func menuActive(
        _ id: UUID, items: [GmailMenuSnapshot.Item] = [], current: String = "#inbox",
        language: String = "en", readingPane: ReadingPane? = nil, pager: GmailPager? = nil
    ) {
        coordinator.menuChanged(for: id) {
            $0.apply(status: .active)
            $0.apply(items: items, current: current, language: language)
            $0.readingPane = readingPane
            $0.pager = pager
        }
    }

    /// Unread counts as the feed tells them for accounts without a page (no address recorded,
    /// unlike a title).
    func feedUnread(_ counts: [UUID: Int]) async {
        for (id, count) in counts { feed.answers[id.uuidString] = [FeedSummary(unread: count, entries: [])] }
        await unread.checkAccountsWithoutPage()
    }

    /// A Gmail title for the account with this inbox count (and its address).
    func setUnread(_ count: Int, for id: UUID, email: String = "someone@example.com") {
        coordinator.titleChanged(PageTitle(unread: count, hasCount: true, email: email), view: "inbox", for: id)
    }
}

/// Counts a publisher's events (e.g. `objectWillChange`) from now on.
@MainActor
final class Counter {
    private(set) var count = 0
    private var subscription: AnyCancellable?

    init<P: Publisher>(_ publisher: P) where P.Failure == Never {
        subscription = publisher.sink { [weak self] _ in self?.count += 1 }
    }
}

/// Runs a mutating call outside `#expect`, which can't mutate the values it inspects.
@discardableResult
func run<T>(_ body: () -> T) -> T { body() }

@MainActor
final class FakeProblemReportStore: ProblemReportStore {
    var saved: (version: String, signatures: Set<String>) = ("", [])
    private(set) var saves = 0
    init(version: String = "", signatures: Set<String> = []) { saved = (version, signatures) }
    func handledProblems() -> (version: String, signatures: Set<String>) { saved }
    func saveHandledProblems(version: String, signatures: Set<String>) {
        saved = (version, signatures)
        saves += 1
    }
}

@MainActor
final class MemoryShortcutStore: ShortcutStore {
    var saved: [String: String] = [:]
    func shortcutOverrides() -> [String: String] { saved }
    func saveShortcutOverrides(_ overrides: [String: String]) { saved = overrides }
}

@MainActor
final class MemoryScreenShortcutStore: ScreenShortcutStore {
    var saved: [String: [String]] = [:]
    func screenShortcutOverrides() -> [String: [String]] { saved }
    func saveScreenShortcutOverrides(_ overrides: [String: [String]]) { saved = overrides }
}
