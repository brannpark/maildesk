import Combine
import Foundation

/// Ties the use cases together: what a selection, a sign-in, a sign-out or a removal means for
/// pages, counts, themes, stores and notification checks, and what pages report back.
@MainActor
public final class AppCoordinator {
    public let accounts: AccountsInteractor
    public let pages: PagesInteractor
    public let unread: UnreadInteractor
    public let theme: ThemeInteractor
    public let setup: NotificationSetupInteractor
    public let tutorial: TutorialInteractor
    /// Extensions' screens shown instead of Gmail.
    public let screens: Screens
    /// Extensions' buttons in Gmail's action bar.
    public let actionBarButtons = ActionBarButtons()

    /// The selected page's Gmail notification setting check waits this long after launch, so
    /// the selected page loads first (the check loads Gmail once more).
    public static let setupCheckDelay: TimeInterval = 8

    private let stores: WebsiteDataStores
    private let windows: AppWindows
    private let dialogs: Dialogs
    private let links: LinkOpener
    private let preferences: Preferences
    private let clock: Clock
    let log: EventLog
    private var launched = false
    /// The account whose page is on screen, and the countdowns of the others' pages.
    private var shownID: UUID?
    private var idleTimers: [UUID: Task<Void, Never>] = [:]
    private var explainedOneAccountRule = false
    private var subscriptions: Set<AnyCancellable> = []
    private var noticeHandlers: [String: (String) -> Void] = [:]
    /// Background work started here (store deletion, launch checks), so tests can wait for it.
    public private(set) var tasks: [Task<Void, Never>] = []

    public init(
        accounts: AccountsInteractor, pages: PagesInteractor, unread: UnreadInteractor,
        theme: ThemeInteractor, setup: NotificationSetupInteractor, stores: WebsiteDataStores,
        windows: AppWindows, dialogs: Dialogs, links: LinkOpener, preferences: Preferences, clock: Clock, log: EventLog
    ) {
        self.accounts = accounts
        self.pages = pages
        self.unread = unread
        self.theme = theme
        self.setup = setup
        screens = Screens(accounts: accounts)
        tutorial = TutorialInteractor(preferences: preferences)
        self.stores = stores
        self.windows = windows
        self.dialogs = dialogs
        self.links = links
        self.preferences = preferences
        self.clock = clock
        self.log = log
    }

    /// Called once the app has finished launching: web pages are made only from then on.
    public func start() {
        guard !launched else { return }
        launched = true
        if let id = accounts.selectedID { show(id) }
        accounts.$selectedID.dropFirst().removeDuplicates().sink { [weak self] id in
            self?.theme.selectionChanged(to: id)
            if let id { self?.show(id) }
        }.store(in: &subscriptions)
        unread.startPolling()
        // Accounts from before the tutorial existed (an update): it is shown once all the same.
        if !accounts.accounts.isEmpty { startTutorialSoon() }
        tasks.append(Task { [weak self] in await self?.deleteOrphanedStores() })
        tasks.append(
            Task { [weak self, setup, clock, tutorial] in
                // Alerts wait for the tutorial: they would cover it, and it would hide behind them.
                await tutorial.untilOver()
                guard !Task.isCancelled else { return }
                await setup.remindIfSystemOff()
                guard (try? await clock.sleep(for: Self.setupCheckDelay)) != nil, self != nil else { return }
                await setup.checkGmail()
                await tutorial.untilOver()
                guard !Task.isCancelled else { return }
                await setup.refreshSystem()
                setup.remindAboutGmail()
            })
    }

    /// Back from System Settings: show whether notifications are allowed now.
    public func appBecameActive() async {
        await setup.refreshSystem()
    }

    private func show(_ id: UUID) {
        idleTimers.removeValue(forKey: id)?.cancel()
        if let previous = shownID, previous != id { startIdleTimer(previous) }
        shownID = id
        unread.pageOpened(id)
        for closed in pages.show(id) { pageClosed(closed) }
        setup.accountSelected(id)
        // Chosen again, a page that couldn't reach Gmail tries again.
        if pages.unreachable.contains(id) { retryPage(id) }
    }

    // MARK: Memory

    /// The account's page went out of sight: it closes after `IdlePages.releaseAfter`, or later
    /// if it then shows something that would be lost.
    private func startIdleTimer(_ id: UUID) {
        idleTimers[id]?.cancel()
        idleTimers[id] = Task { [weak self, clock] in
            // Selecting, closing or forgetting the account cancels this; a page that shows
            // something that would be lost gets another round.
            while (try? await clock.sleep(for: IdlePages.releaseAfter)) != nil {
                guard let self else { return }
                if self.release(id, because: "out of sight for \(Int(IdlePages.releaseAfter / 60)) min") { return }
            }
        }
    }

    /// macOS is short of memory: every page but the one on screen closes now.
    public func memoryIsLow() {
        let others = pages.pageIDs.filter { $0 != shownID }
        for id in others.sorted(by: { $0.uuidString < $1.uuidString }) {
            release(id, because: "memory is low")
        }
    }

    @discardableResult
    private func release(_ id: UUID, because reason: String) -> Bool {
        guard pages.release(id) else { return false }
        pageClosed(id)
        log.note("Account \(accounts.list.position(of: id)): page closed, \(reason); \(pages.pageIDs.count) open")
        return true
    }

    /// From now on the account is counted and notified through its feed.
    private func pageClosed(_ id: UUID) {
        idleTimers.removeValue(forKey: id)?.cancel()
        unread.pageClosed(id)
    }

    // MARK: Accounts

    /// Sign-in happens in its own window; the account appears once it is signed in.
    public func addAccount() {
        windows.openSignIn()
    }

    /// The sign-in window's store (named by `id`) is signed in: it becomes an account.
    public func signInCompleted(_ id: UUID) {
        let first = accounts.accounts.isEmpty
        accounts.addSignedIn(id)
        if first { startTutorialSoon() }
    }

    /// The tutorial, unless it was seen, once Gmail has had a moment to load.
    private func startTutorialSoon() {
        guard tutorial.startsByItself else { return }
        tutorial.isDue = true
        tasks.append(
            Task { [weak self, clock, tutorial] in
                let waited = (try? await clock.sleep(for: TutorialInteractor.startDelay)) != nil
                guard waited, let self, tutorial.startsByItself, !self.accounts.accounts.isEmpty else {
                    tutorial.isDue = false
                    return
                }
                tutorial.start()
            })
    }

    /// The sign-in window closed before signing in: its store goes.
    public func signInDiscarded(_ id: UUID) {
        guard accounts.account(id) == nil else { return }
        deleteStoreSoon(id)
    }

    public func confirmSignOut(_ id: UUID) {
        guard let account = accounts.account(id), dialogs.confirmSignOut(accountName: account.displayName) else {
            return
        }
        signOut(id)
    }

    /// Clears the account's cookies and website data; its page then shows Google's sign-in.
    public func signOut(_ id: UUID) {
        guard accounts.account(id) != nil else { return }
        forgetPage(of: id)
        accounts.clearAddress(id)
        tasks.append(
            Task { [weak self, stores] in
                await stores.clear(id)
                guard let self, self.accounts.selectedID == id else { return }
                self.show(id)
            })
    }

    public func confirmRemove(_ id: UUID) {
        guard let account = accounts.account(id), dialogs.confirmRemove(accountName: account.displayName) else {
            return
        }
        remove(id)
    }

    public func remove(_ id: UUID) {
        guard accounts.account(id) != nil else { return }
        forgetPage(of: id)
        accounts.remove(id)
        deleteStoreSoon(id)
    }

    private func forgetPage(of id: UUID) {
        idleTimers.removeValue(forKey: id)?.cancel()
        pages.forget(id)
        unread.forget(id)
        setup.forget(id)
        theme.forget(id)
    }

    /// WebKit refuses to delete a store a web view still uses: try a few times.
    private func deleteStoreSoon(_ id: UUID) {
        stores.close(id)
        tasks.append(
            Task { [weak self, stores, clock] in
                for delay in OrphanStores.removalDelays {
                    guard (try? await clock.sleep(for: delay)) != nil,
                        let self, self.accounts.account(id) == nil
                    else { return }
                    if (try? await stores.remove(id)) != nil { return }
                }
            })
    }

    /// A sign-in window still open at quit leaves a store behind; one that belongs to no
    /// account is deleted at launch. With no store opened yet, WebKit uses none of the folders
    /// (and crashes deleting stores by id), so they are deleted directly.
    public func deleteOrphanedStores() async {
        let open = stores.openStoreIDs
        let orphans = OrphanStores.find(folderNames: stores.folderNames(), accounts: Set(accounts.list.ids), open: open)
        for id in orphans {
            if open.isEmpty {
                stores.deleteFolder(id)
            } else {
                try? await stores.remove(id)
            }
        }
    }

    // MARK: What pages ask for

    /// Whether the account's store holds a Google sign-in.
    public func isSignedIn(_ id: UUID) async -> Bool {
        SignInCookies.isSignedIn(await stores.cookies(for: id))
    }

    public func compose(mailto: URL? = nil) {
        guard let id = accounts.selectedID else { return }
        let url = GmailLinks.compose(from: mailto)
        if preferences.composeInWindow {
            windows.openCompose(url, accountID: id)
        } else {
            pages.openPage(for: id).load(url)
            windows.bringMainWindowToFront()
        }
    }

    public func openInBrowser(_ url: URL) {
        links.openInBrowser(url, preferChrome: preferences.openLinksInChrome)
    }

    public func openInOtherApp(_ url: URL) {
        links.openInOtherApp(url)
    }

    /// Google's own account switcher can't be used inside one entry; say once how to add one,
    /// and a main page goes back to its own inbox.
    public func refuseAccountSwitch(reloadInboxOf id: UUID?) {
        if let id { pages.page(for: id)?.load(GmailLinks.inbox) }
        guard !explainedOneAccountRule else { return }
        explainedOneAccountRule = true
        dialogs.explainOneAccountPerEntry()
    }

    /// A notification was clicked: its account comes up, and a notification Gmail raised gets
    /// the click, so Gmail opens the mail (if the page that raised it is still open). One told
    /// from the feed opens its conversation: in the page if there was one, else the new page
    /// loads at it.
    public func noticeClicked(accountID: UUID?, pageNote: String? = nil, conversation: String? = nil) {
        let hadPage = accountID.map { pages.hasPage($0) } ?? false
        if let accountID {
            accounts.select(accountID)
            // The mail, not an extension's screen: choosing the account shown changes no
            // selection, so the screen wouldn't go by itself (and Gmail's popout wants the page
            // on screen).
            screens.hide()
        }
        windows.bringMainWindowToFront()
        let page = accountID.flatMap { pages.page(for: $0) }
        let opens = conversation.map(GmailLinks.isConversation) ?? false
        let position = accountID.map { "\(accounts.list.position(of: $0))" } ?? "none"
        let source = pageNote != nil ? "from Gmail" : opens ? "from the feed, one message" : "from the feed"
        log.note(
            "Notification clicked: account \(position), \(source), \(hadPage ? "had a page" : "no page before")")
        guard let page else { return }
        if let pageNote {
            page.clickNotification(pageNote)
        } else if opens, let conversation {
            if hadPage { page.openMailbox(conversation) } else { page.load(GmailLinks.inbox(at: conversation)) }
        }
    }

    /// An account screen (`Screens.addAccountScreen`) of an account, which comes up selected.
    public func showAccountScreen(_ id: String, of accountID: UUID) {
        guard accounts.account(accountID) != nil else { return }
        accounts.select(accountID)
        screens.show(id, for: accountID)
    }

    /// An extension's link to a conversation (one kept for reading offline): its account comes
    /// up in the window with it, in its page if it had one, else in the page made for it.
    public func showConversation(threadID: String, of accountID: UUID) {
        guard let hash = GmailLinks.conversation(threadID: threadID), accounts.account(accountID) != nil else { return }
        let hadPage = pages.hasPage(accountID)
        accounts.select(accountID)
        screens.hide()
        windows.bringMainWindowToFront()
        let page = pages.page(for: accountID)
        if hadPage { page?.openMailbox(hash) } else { page?.load(GmailLinks.inbox(at: hash)) }
    }

    /// A link from an extension (an event's page), in the browser like links from mail.
    public func openLink(_ url: URL) {
        links.openInBrowser(url, preferChrome: preferences.openLinksInChrome)
    }

    /// What happens when an extension's scheduled notification is clicked; one handler a group.
    public func onScheduledNoticeClick(group: String, _ handler: @escaping (_ id: String) -> Void) {
        noticeHandlers[group] = handler
    }

    /// A scheduled notification was clicked: the window comes up, then its group's handler.
    public func scheduledNoticeClicked(group: String, id: String) {
        windows.bringMainWindowToFront()
        noticeHandlers[group]?(id)
    }

    /// The account comes up in the main window at Gmail's "Desktop notifications" setting.
    public func showGmailNotificationSetting(_ id: UUID) {
        guard accounts.account(id) != nil else { return }
        accounts.select(id)
        windows.bringMainWindowToFront()
        pages.openPage(for: id).showNotificationSetting()
    }

    // MARK: What pages report

    public func titleChanged(_ title: PageTitle?, view: String, for id: UUID) {
        unread.titleChanged(title, view: view, for: id)
    }

    public func appearanceChanged(_ appearance: Appearance, for id: UUID) {
        theme.pageAppearance(appearance, for: id)
    }

    public func gmailNotification(title: String?, body: String?, note: String? = nil, for id: UUID) {
        unread.gmailNotification(title: title, body: body, note: note, for: id)
    }

    /// Gmail's menu changed. Leaving Gmail's settings (usually Save Changes) may have changed
    /// the notification setting: it is read again.
    public func menuChanged(for id: UUID, _ change: (inout GmailMenuSnapshot) -> Void) {
        let wasInSettings = pages.menus[id]?.current.hasPrefix("#settings") == true
        pages.updateMenu(for: id, change)
        if wasInSettings, pages.menus[id]?.current.hasPrefix("#settings") == false {
            setup.settingsLeft(id)
        }
    }

    public func setGmailMenuInSidebar(_ enabled: Bool) {
        pages.setGmailMenuInSidebar(enabled)
    }
}
