import AppKit
import SwiftUI
import WebKit

/// The app's state: accounts, their web pages, unread counts and the window theme.
///
/// Memory: a loaded Gmail page costs roughly 0.5–1.5 GB, so only the `livePages` most recently
/// selected accounts keep one. The rest are checked through Gmail's Atom feed every minute.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    static let livePages = 3

    @Published private(set) var accounts: [Account]
    /// Accounts just added whose address Gmail hasn't shown yet: the sidebar shows a placeholder
    /// for them instead of "New Account" and "Not signed in".
    @Published private(set) var awaitingAddress: Set<UUID> = []
    @Published var selectedID: UUID? {
        didSet {
            AccountStorage.lastSelection = selectedID
            if launched, let selectedID {
                show(selectedID)
                notificationSetup.accountSelected(selectedID)
            }
        }
    }

    // Published separately: Gmail changes its title often, and only the views that show counts,
    // folders or the theme should re-render, not the whole window and its menus.
    let unreadCounts = UnreadCounts()
    let windowTheme = WindowTheme()
    let gmailNav = GmailNavStore()
    let notificationSetup = NotificationSetup()

    private var pages: [UUID: WebSession] = [:]
    /// Most recently selected first.
    private var recentlySelected: [UUID] = []
    private var stores: [UUID: WKWebsiteDataStore] = [:]
    private var themes = ThemeMemory()
    /// What the feed last showed for each account without a page; see `feedChecked`.
    private var feedSeen: [UUID: FeedSeen] = [:]
    private var feedTask: Task<Void, Never>?
    /// Web views are created only once the app has finished launching.
    private var launched = false
    private var explainedOneAccountRule = false

    private init() {
        accounts = AccountStorage.load()
        selectedID = AccountStorage.lastSelection.flatMap { id in accounts.first { $0.id == id }?.id }
            ?? accounts.first?.id
        // Open in the theme this account's Gmail had last time, not the system's.
        windowTheme.scheme = selectedID.flatMap { themes[$0] }.map { $0 ? .dark : .light }
    }

    func start() {
        launched = true
        if let selectedID { show(selectedID) }
        feedTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            while !Task.isCancelled {
                await self?.checkUnloadedAccounts()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        Task { await deleteOrphanedStores() }
        Task { [weak self] in
            // After the selected page has had time to load: the check loads Gmail once more.
            try? await Task.sleep(for: .seconds(8))
            guard let setup = self?.notificationSetup else { return }
            await setup.refreshSystem()
            await setup.checkGmail()
            setup.remindAboutGmail()
        }
        // Back from System Settings: show whether notifications are allowed now.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in await AppModel.shared.notificationSetup.refreshSystem() }
        }
    }

    func account(_ id: UUID) -> Account? { accounts.first { $0.id == id } }

    var selectedSession: WebSession? { selectedID.flatMap(session(for:)) }

    func dataStore(for id: UUID) -> WKWebsiteDataStore {
        if let store = stores[id] { return store }
        let store = WKWebsiteDataStore(forIdentifier: id)
        stores[id] = store
        return store
    }

    /// The account's Gmail page, loading it if needed.
    func session(for id: UUID) -> WebSession? {
        guard account(id) != nil else { return nil }
        if let page = pages[id] { return page }
        let page = WebSession(accountID: id, role: .main)
        page.load(GmailLinks.inbox)
        pages[id] = page
        return page
    }

    private func show(_ id: UUID) {
        recentlySelected = [id] + recentlySelected.filter { $0 != id }
        _ = session(for: id)
        feedSeen[id] = nil
        let keep = Set(recentlySelected.prefix(Self.livePages))
        for (pageID, page) in pages where !keep.contains(pageID) {
            page.tearDown()
            pages[pageID] = nil
            gmailNav.values[pageID] = nil
            // Gmail's page told about mail until now; the feed takes over from here.
            feedSeen[pageID] = FeedSeen(ids: [], unread: nil, since: .now)
        }
        applyTheme()
    }

    // MARK: Accounts

    /// Sign-in happens in its own window; the account appears once it is signed in.
    func addAccount() {
        SignInWindow.open()
    }

    /// The sign-in window's store (named by `id`) is signed in: it becomes an account.
    func addSignedInAccount(_ id: UUID) {
        guard account(id) == nil else { return }
        accounts.append(Account(id: id))
        AccountStorage.save(accounts)
        awaitingAddress.insert(id)
        Task {
            // If Gmail never says, the row stops waiting.
            try? await Task.sleep(for: .seconds(30))
            awaitingAddress.remove(id)
        }
        // Selecting it also reads its Gmail notification setting once the page has loaded.
        selectedID = id
    }

    /// The sign-in window closed before signing in: its store goes.
    func discardSignIn(_ id: UUID) {
        guard account(id) == nil else { return }
        stores[id] = nil
        deleteStoreSoon(id)
    }

    func rename(_ id: UUID, to name: String) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // An empty name, or the address itself, goes back to showing the address.
        accounts[index].customName = trimmed.isEmpty || trimmed == accounts[index].email ? nil : trimmed
        AccountStorage.save(accounts)
    }

    /// Drag in the sidebar; ⌘1…⌘9 follow the order.
    func moveAccounts(from offsets: IndexSet, to destination: Int) {
        accounts.move(fromOffsets: offsets, toOffset: destination)
        AccountStorage.save(accounts)
    }

    /// Move Up (-1) and Move Down (+1) in the context menu.
    func moveAccount(_ id: UUID, by step: Int) {
        guard let from = accounts.firstIndex(where: { $0.id == id }) else { return }
        let to = from + step
        guard accounts.indices.contains(to) else { return }
        accounts.swapAt(from, to)
        AccountStorage.save(accounts)
    }

    func select(index: Int) {
        if accounts.indices.contains(index) { selectedID = accounts[index].id }
    }

    /// ⌃Tab and ⌃⇧Tab, wrapping around.
    func selectAdjacent(_ step: Int) {
        guard !accounts.isEmpty else { return }
        let here = accounts.firstIndex { $0.id == selectedID } ?? 0
        select(index: (here + step % accounts.count + accounts.count) % accounts.count)
    }

    /// Whether the account's store holds a Google sign-in.
    func isSignedIn(_ id: UUID) async -> Bool {
        let cookies = await dataStore(for: id).savedCookies()
        return cookies.contains { $0.name == "SID" && $0.domain.lowercased().hasSuffix("google.com") }
    }

    func confirmSignOut(_ id: UUID) {
        guard let account = account(id) else { return }
        let alert = NSAlert()
        alert.messageText = "Sign out of \(account.displayName)?"
        alert.informativeText = "Other accounts stay signed in. This one stays in the sidebar, so you can sign in to it again."
        alert.addButton(withTitle: "Sign Out")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { signOut(id) }
    }

    /// Clears the account's cookies and website data; its page then shows Google's sign-in.
    func signOut(_ id: UUID) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        forgetPage(of: id)
        notificationSetup.forget(id)
        if accounts[index].email != nil {
            accounts[index].email = nil
            AccountStorage.save(accounts)
        }
        let store = dataStore(for: id)
        Task {
            await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            if selectedID == id {
                _ = session(for: id)
                objectWillChange.send()
            }
        }
    }

    func confirmRemove(_ id: UUID) {
        guard let account = account(id) else { return }
        let alert = NSAlert()
        alert.messageText = "Remove \(account.displayName)?"
        alert.informativeText = "MailDesk deletes this account's cookies and stored data. The Google account itself is not changed."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn { remove(id) }
    }

    func remove(_ id: UUID) {
        forgetPage(of: id)
        notificationSetup.forget(id)
        stores[id] = nil
        recentlySelected.removeAll { $0 == id }
        accounts.removeAll { $0.id == id }
        AccountStorage.save(accounts)
        if selectedID == id || selectedID == nil { selectedID = accounts.first?.id }
        deleteStoreSoon(id)
    }

    /// Google's own account switcher can't be used inside one entry; say once how to add one.
    func explainOneAccountPerTab() {
        guard !explainedOneAccountRule else { return }
        explainedOneAccountRule = true
        let alert = NSAlert()
        alert.messageText = "One Google account per sidebar entry"
        alert.informativeText = "Each entry keeps its own sign-in, so signing out of one leaves the others alone. To use another Google account, choose Add Account at the bottom of the sidebar."
        alert.runModal()
    }

    private func forgetPage(of id: UUID) {
        pages.removeValue(forKey: id)?.tearDown()
        unreadCounts.set(nil, for: id)
        feedSeen[id] = nil
        themes[id] = nil
        gmailNav.values[id] = nil
        updateDockBadge()
    }

    /// WebKit refuses to delete a store a web view still uses, and a torn-down Gmail page can
    /// take a few seconds to let go: try again a few times. One still left is deleted at launch.
    private func deleteStoreSoon(_ id: UUID) {
        Task {
            for attempt in 1...5 {
                try? await Task.sleep(for: .seconds(attempt == 1 ? 1 : 3))
                guard account(id) == nil else { return }
                if (try? await WKWebsiteDataStore.remove(forIdentifier: id)) != nil { return }
            }
        }
    }

    /// A sign-in window still open at quit leaves a store behind. Only accounts and the sign-in
    /// window create stores, so one that belongs to neither is deleted at launch.
    /// The stores are found by their folders: `WKWebsiteDataStore.allDataStoreIdentifiers`
    /// crashes inside WebKit when this process hasn't opened a store yet (no accounts), and so
    /// does `remove(forIdentifier:)`. With no store opened, WebKit isn't using any of the
    /// folders, so they are deleted directly instead.
    private func deleteOrphanedStores() async {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let folder = library.appending(path: "WebKit/WebsiteDataStore")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        let owned = Set(accounts.map(\.id))
        let noStoreOpened = stores.isEmpty
        for name in names {
            guard let id = UUID(uuidString: name), !owned.contains(id), stores[id] == nil else { continue }
            if noStoreOpened {
                try? FileManager.default.removeItem(at: folder.appending(path: name))
            } else {
                try? await WKWebsiteDataStore.remove(forIdentifier: id)
            }
        }
    }

    // MARK: Gmail's menu in the sidebar

    func updateGmailNav(for id: UUID, _ change: (inout GmailNavSnapshot) -> Void) {
        var snapshot = gmailNav.values[id] ?? GmailNavSnapshot()
        change(&snapshot)
        if gmailNav.values[id] != snapshot { gmailNav.values[id] = snapshot }
    }

    /// Applies the setting to loaded pages at once; pages loaded later read the preference.
    func setGmailMenuInSidebar(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Prefs.gmailMenuInSidebar)
        pages.values.forEach { $0.setGmailMenuInSidebar(enabled) }
    }

    // MARK: Window theme follows Gmail's

    /// Gmail's theme is an account setting, independent of the system appearance.
    func pageAppearanceChanged(_ isDark: Bool, for id: UUID) {
        themes[id] = isDark
        if id == selectedID { applyTheme() }
    }

    /// An account whose theme isn't known yet (new, or on a sign-in page) keeps the current
    /// theme: falling back to the system's would flash.
    private func applyTheme() {
        guard let id = selectedID, let isDark = themes[id] else { return }
        let scheme: ColorScheme = isDark ? .dark : .light
        guard windowTheme.scheme != scheme else { return }
        fadeMainWindow()
        windowTheme.scheme = scheme
    }

    /// Lets the next rendering of the window fade in, so a theme change doesn't snap.
    private func fadeMainWindow() {
        guard let window = MainWindow.current, window.isVisible,
              let layer = window.contentView?.superview?.layer ?? window.contentView?.layer else { return }
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.45
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(fade, forKey: "theme")
    }

    // MARK: Unread mail and notifications

    /// Gmail's page title changed: it carries the address and, in the inbox, the unread count.
    /// `view` is the page's hash without "#" ("inbox", "starred", "inbox/<id>").
    func titleChanged(_ title: String, view: String, for id: UUID) {
        guard let info = GmailTitle(title) else { return }
        if let email = info.email, let index = accounts.firstIndex(where: { $0.id == id }),
           accounts[index].email == nil {
            accounts[index].email = email
            AccountStorage.save(accounts)
        }
        if info.email != nil { awaitingAddress.remove(id) }
        // The count is the current view's: another folder's title has none (read as 0), and
        // coming back to the inbox would look like new mail. An open message's title is its
        // subject, so there only a shown count counts.
        // While loading the title is just "Gmail": no address, no count, and not a 0.
        let inInbox = view.isEmpty || view == "inbox" || view.hasPrefix("inbox?")
        guard info.email != nil, inInbox || (view.hasPrefix("inbox/") && info.hasCount) else { return }
        countChanged(info.unread, for: id)
    }

    /// Gmail raised its own desktop notification (forwarded by the page shim). For an account
    /// with a page these are the only new-mail notifications: Gmail knows what is new and
    /// follows the account's choice (all new mail, important only, or none).
    func pageNotification(title: String, body: String, accountID: UUID) {
        Notifier.shared.post(title: title, subtitle: account(accountID)?.displayName ?? "", body: body,
                             accountID: accountID)
    }

    private func checkUnloadedAccounts() async {
        for (index, account) in accounts.enumerated() where pages[account.id] == nil {
            let id = account.id
            guard let summary = await UnreadFeed.check(dataStore(for: id), position: index + 1),
                  self.account(id) != nil, pages[id] == nil else { continue }
            countChanged(summary.unread, for: id)
            feedChecked(summary, for: id, position: index + 1)
        }
    }

    private func countChanged(_ count: Int, for id: UUID) {
        guard unreadCounts.set(count, for: id) else { return }
        updateDockBadge()
    }

    /// New mail for an account without a page, told from the feed. A message is new if the feed
    /// didn't show it last time and it arrived since then. The count alone can't tell: it also
    /// rises when mail is marked unread, and stays put when one message comes and another is read.
    /// The arrival time keeps out mail marked unread again, and older mail that comes into view
    /// once newer mail is read (the feed lists only the newest 20).
    private func feedChecked(_ summary: UnreadFeed.Summary, for id: UUID, position: Int) {
        let now = Date.now
        let seen = feedSeen[id]
        // Kept in memory only: after launch the first check just notes what is there.
        feedSeen[id] = FeedSeen(ids: Set(summary.entries.map(\.id)), unread: summary.unread,
                                since: now.addingTimeInterval(-FeedSeen.clockSlack))
        guard let seen else { return }
        let new = summary.entries.filter { entry in
            !seen.ids.contains(entry.id) && (entry.arrived.map { $0 > seen.since } ?? false)
        }
        guard let newest = new.first else { return }
        // Gmail turned notifications off for this account; follow that here too.
        if notificationSetup.gmailOff.contains(id) {
            Notifier.log.info("Account \(position): \(new.count) new in the feed, Gmail's notifications off")
            return
        }
        // Every entry is new: more may have come than the feed lists.
        var count = new.count
        if new.count == summary.entries.count, let before = seen.unread {
            count = max(count, summary.unread - before)
        }
        Notifier.log.info("Account \(position): \(count) new in the feed")
        let subtitle = account(id)?.displayName ?? "MailDesk"
        if count == 1 {
            Notifier.shared.post(title: newest.sender ?? "New message", subtitle: subtitle,
                                 body: newest.subject ?? "", accountID: id)
        } else {
            let latest = [newest.sender, newest.subject].compactMap { $0 }.joined(separator: ": ")
            Notifier.shared.post(title: "\(count) new messages", subtitle: subtitle, body: latest, accountID: id)
        }
    }

    private func updateDockBadge() {
        let total = unreadCounts.total
        NSApp.dockTile.badgeLabel = total == 0 ? nil : String(total)
    }

    // MARK: Compose

    func compose(mailto: URL? = nil) {
        guard let id = selectedID else { return }
        let url = GmailLinks.compose(from: mailto)
        if Prefs.flag(Prefs.composeInWindow, default: true) {
            AuxWindows.openCompose(url, accountID: id)
        } else {
            session(for: id)?.load(url)
            NSApp.activate()
        }
    }
}

/// The feed's last view of an account's unread mail.
private struct FeedSeen {
    /// Within a few minutes the Mac's clock and Gmail's arrival times can disagree, and mail can
    /// show up in the feed a little after it arrived.
    static let clockSlack: TimeInterval = 120

    let ids: Set<String>
    /// Nil when the feed hasn't been read yet (the account's page just closed).
    let unread: Int?
    /// Mail that arrived before this isn't new.
    let since: Date
}

/// Unread count per account.
@MainActor
final class UnreadCounts: ObservableObject {
    @Published private(set) var values: [UUID: Int] = [:]

    var total: Int { values.values.reduce(0, +) }

    /// Records a count. Returns whether it changed.
    @discardableResult
    func set(_ count: Int?, for id: UUID) -> Bool {
        guard values[id] != count else { return false }
        values[id] = count
        return true
    }
}

/// The window's color scheme; nil follows the system.
@MainActor
final class WindowTheme: ObservableObject {
    @Published var scheme: ColorScheme?
}

/// Each account's last known Gmail theme (true is dark), kept across launches.
private struct ThemeMemory {
    private static let key = "gmailThemeIsDark"
    private var values: [UUID: Bool]

    init() {
        let saved = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: Bool] ?? [:]
        values = Dictionary(uniqueKeysWithValues: saved.compactMap { key, value in
            UUID(uuidString: key).map { ($0, value) }
        })
    }

    subscript(id: UUID) -> Bool? {
        get { values[id] }
        set {
            guard values[id] != newValue else { return }
            values[id] = newValue
            let saved = Dictionary(uniqueKeysWithValues: values.map { ($0.key.uuidString, $0.value) })
            UserDefaults.standard.set(saved, forKey: Self.key)
        }
    }
}

/// The app's single main window (SwiftUI `Window` with id "main").
@MainActor
enum MainWindow {
    static var current: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.contains("main") == true }
    }
}

extension WKWebsiteDataStore {
    /// The store's cookies, also before any web view has used it since launch: WebKit then
    /// returns none from `allCookies()` although they are on disk, until something makes it
    /// open the store. Listing its data records does that without loading a page.
    @MainActor
    func savedCookies() async -> [HTTPCookie] {
        _ = await dataRecords(ofTypes: [WKWebsiteDataTypeCookies])
        return await httpCookieStore.allCookies()
    }
}
