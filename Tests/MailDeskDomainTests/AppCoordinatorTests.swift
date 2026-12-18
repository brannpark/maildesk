import Foundation
import Testing

@testable import MailDeskDomain

private let a = UUID()
private let b = UUID()
private let c = UUID()

@MainActor
struct AppCoordinatorTests {
    private func world(
        _ ids: [UUID] = [a, b], last: UUID? = nil, themes: [UUID: Appearance] = [:],
        limit: Int = PagePool.defaultLimit
    ) -> World {
        World(
            accounts: ids.map { Account(id: $0, customName: "Name \(ids.firstIndex(of: $0)! + 1)") },
            lastSelection: last, themes: themes, confirmed: Set(ids), pageLimit: limit)
    }

    /// Waits for every task the coordinator started (that ends without the clock moving further).
    private func finish(_ world: World) async {
        for task in world.coordinator.tasks { await task.value }
    }

    // MARK: Launch

    @Test func startShowsTheSelectedAccountOnce() async {
        let world = world(last: b)
        #expect(world.pages.pageIDs.isEmpty)
        world.coordinator.start()
        world.coordinator.start()
        #expect(world.pages.pageIDs == [b])
        #expect(world.factory.made.count == 1)
        #expect(world.coordinator.tasks.count == 2)
        world.unread.stopPolling()
        world.coordinator.tasks.last?.cancel()
        await finish(world)
    }

    @Test func startWithoutAccountsMakesNoPage() async {
        let world = world([])
        world.coordinator.start()
        #expect(world.pages.pageIDs.isEmpty)
        world.unread.stopPolling()
        world.coordinator.tasks.last?.cancel()
        await finish(world)
    }

    @Test func selectionShowsPagesAndFollowsTheTheme() async {
        let world = world([a, b, c], themes: [a: .light, b: .dark], limit: 2)
        world.coordinator.start()
        #expect(world.theme.appearance == .light)
        world.accounts.select(b)
        #expect(world.pages.pageIDs == [a, b])
        #expect(world.theme.appearance == .dark)
        world.accounts.select(c)
        // a's page closed; its mail is now told by the feed.
        #expect(world.pages.pageIDs == [b, c])
        #expect(world.theme.appearance == .dark)
        #expect(world.factory.pages(for: a).first?.isTornDown == true)
        world.unread.stopPolling()
        world.coordinator.tasks.last?.cancel()
        await finish(world)
    }

    @Test func launchChecksNotificationsAfterTheDelay() async {
        let world = world([a, b])
        world.confirmations.confirmed = []
        world.reader.answers = [a: .on, b: .off]
        world.dialogs.gmailAnswer = (openSettings: true, dontAskAgain: false)
        world.coordinator.start()
        world.unread.stopPolling()
        #expect(await eventually { world.notices.authorizationRequests == 1 })
        #expect(await eventually { world.clock.requested.contains(AppCoordinator.setupCheckDelay) })
        await world.clock.advance(by: AppCoordinator.setupCheckDelay - 1)
        #expect(world.reader.reads.isEmpty)
        await world.clock.advance(by: 1)
        await finish(world)
        #expect(world.reader.reads == [a, b])
        #expect(world.dialogs.gmailReminders == [["Name 2"]])
        #expect(world.accounts.selectedID == b)
        #expect(world.fakePage(b)?.calls.last == .showNotificationSetting)
    }

    @Test func cancelledLaunchCheckReadsNothing() async {
        let world = world([a])
        world.confirmations.confirmed = []
        world.coordinator.start()
        world.unread.stopPolling()
        world.coordinator.tasks.last?.cancel()
        await finish(world)
        #expect(world.reader.reads.isEmpty)
    }

    @Test func releasedCoordinatorSkipsTheCheck() async {
        let world = world([a])
        world.confirmations.confirmed = []
        weak var released: AppCoordinator?
        var task: Task<Void, Never>?
        do {
            let coordinator = AppCoordinator(
                accounts: world.accounts, pages: world.pages, unread: world.unread,
                theme: world.theme, setup: world.setup, stores: world.stores,
                windows: world.windows, dialogs: world.dialogs, links: world.links,
                preferences: world.preferences, clock: world.clock, log: world.pageLog)
            released = coordinator
            coordinator.start()
            world.unread.stopPolling()
            task = coordinator.tasks.last
            for orphanCheck in coordinator.tasks.dropLast() { await orphanCheck.value }
        }
        #expect(released == nil)
        #expect(await eventually { world.clock.requested.contains(AppCoordinator.setupCheckDelay) })
        await world.clock.advance(by: AppCoordinator.setupCheckDelay)
        await task?.value
        #expect(world.reader.reads.isEmpty)
    }

    @Test func appBecameActiveRefreshes() async {
        let world = world()
        world.notices.blocks = true
        await world.coordinator.appBecameActive()
        #expect(world.setup.systemOff)
    }

    // MARK: Orphaned stores

    @Test func orphansAreDeletedAsFoldersWhileNoStoreIsOpen() async {
        let world = world([a])
        let orphan = UUID()
        world.stores.folders = [a.uuidString, orphan.uuidString, "junk", orphan.uuidString.lowercased()]
        await world.coordinator.deleteOrphanedStores()
        #expect(world.stores.deletedFolders == [orphan])
        #expect(world.stores.removeAttempts.isEmpty)
    }

    @Test func orphansAreRemovedThroughWebKitOnceAStoreIsOpen() async {
        let world = world([a])
        let orphan = UUID()
        let failing = UUID()
        let open = UUID()
        world.stores.openStoreIDs = [a, open]
        world.stores.failuresLeft[failing] = 1
        world.stores.folders = [failing.uuidString, orphan.uuidString, open.uuidString, a.uuidString]
        await world.coordinator.deleteOrphanedStores()
        #expect(world.stores.deletedFolders.isEmpty)
        #expect(world.stores.removeAttempts == [failing, orphan])
        #expect(world.stores.removed == [orphan])
    }

    // MARK: Adding and discarding

    @Test func addAccountOpensSignIn() {
        let world = world()
        world.coordinator.addAccount()
        #expect(world.windows.signIns == 1)
    }

    @Test func signInCompletedAddsAndShowsTheAccount() async {
        let world = world([a])
        world.coordinator.start()
        world.unread.stopPolling()
        world.coordinator.tasks.last?.cancel()
        world.coordinator.signInCompleted(b)
        world.coordinator.signInCompleted(b)
        #expect(world.accounts.list.ids == [a, b])
        #expect(world.accounts.selectedID == b)
        #expect(world.pages.hasPage(b))
        #expect(world.factory.pages(for: b).count == 1)
        await finish(world)
    }

    @Test func discardedSignInDeletesItsStore() async {
        let world = world([a])
        world.stores.openStoreIDs = [c]
        world.coordinator.signInDiscarded(c)
        #expect(world.stores.closed == [c])
        #expect(!world.stores.openStoreIDs.contains(c))
        await world.clock.advance(by: 1)
        await finish(world)
        #expect(world.stores.removed == [c])
    }

    @Test func discardingAnAccountsStoreIsRefused() async {
        let world = world([a])
        world.coordinator.signInDiscarded(a)
        #expect(world.stores.closed.isEmpty)
        #expect(world.coordinator.tasks.isEmpty)
    }

    @Test func storeRemovalIsRetriedUntilItWorks() async {
        let world = world([a])
        world.stores.failuresLeft[c] = 3
        world.coordinator.signInDiscarded(c)
        for delay in OrphanStores.removalDelays.prefix(4) { await world.clock.advance(by: delay) }
        await finish(world)
        #expect(world.stores.removeAttempts == [c, c, c, c])
        #expect(world.stores.removed == [c])
    }

    @Test func storeRemovalGivesUpAfterTheLastTry() async {
        let world = world([a])
        world.stores.failuresLeft[c] = 99
        world.coordinator.signInDiscarded(c)
        for delay in OrphanStores.removalDelays { await world.clock.advance(by: delay) }
        await finish(world)
        #expect(world.stores.removeAttempts.count == OrphanStores.removalDelays.count)
        #expect(world.stores.removed.isEmpty)
    }

    @Test func storeRemovalStopsWhenTheAccountComesBack() async {
        let world = world([a])
        world.stores.failuresLeft[c] = 1
        world.coordinator.signInDiscarded(c)
        await world.clock.advance(by: OrphanStores.removalDelays[0])
        #expect(await eventually { world.stores.removeAttempts == [c] })
        world.coordinator.signInCompleted(c)
        await world.clock.advance(by: OrphanStores.removalDelays[1])
        await finish(world)
        #expect(world.stores.removeAttempts == [c])
        #expect(world.accounts.list.contains(c))
    }

    @Test func cancelledRemovalStops() async {
        let world = world([a])
        world.coordinator.signInDiscarded(c)
        world.coordinator.tasks.last?.cancel()
        await finish(world)
        #expect(world.stores.removeAttempts.isEmpty)
    }

    // MARK: Signing out

    @Test func signOutNeedsConfirmation() async {
        let world = world()
        world.dialogs.confirmSignOutAnswer = false
        world.coordinator.confirmSignOut(a)
        world.coordinator.confirmSignOut(c)
        #expect(world.dialogs.signOutAsked == ["Name 1"])
        #expect(world.stores.cleared.isEmpty)
        world.dialogs.confirmSignOutAnswer = true
        world.coordinator.confirmSignOut(a)
        await finish(world)
        #expect(world.stores.cleared == [a])
    }

    @Test func signOutClearsTheStoreAndReloadsTheSelectedPage() async {
        let world = World(accounts: [Account(id: a, email: "me@example.com"), Account(id: b)], confirmed: [a])
        world.coordinator.start()
        world.unread.stopPolling()
        world.coordinator.tasks.last?.cancel()
        world.unread.titleChanged(PageTitle(unread: 3, hasCount: true, email: "me@example.com"), view: "inbox", for: a)
        world.theme.pageAppearance(.dark, for: a)
        let first = world.fakePage(a)
        world.coordinator.signOut(a)
        #expect(first?.isTornDown == true)
        #expect(world.accounts.account(a)?.email == nil)
        #expect(world.accounts.account(a) != nil)
        #expect(world.unread.tally.values[a] == nil)
        #expect(world.confirmations.confirmed.isEmpty)
        #expect(world.themeStore.themes[a] == nil)
        await finish(world)
        #expect(world.stores.cleared == [a])
        // A new page shows Google's sign-in.
        #expect(world.factory.pages(for: a).count == 2)
        #expect(world.pages.hasPage(a))
    }

    @Test func signOutOfAnotherAccountMakesNoPage() async {
        let world = world()
        world.coordinator.start()
        world.unread.stopPolling()
        world.coordinator.tasks.last?.cancel()
        world.coordinator.signOut(b)
        await finish(world)
        #expect(world.stores.cleared == [b])
        #expect(!world.pages.hasPage(b))
    }

    @Test func signOutOfUnknownAccountDoesNothing() {
        let world = world()
        world.coordinator.signOut(c)
        #expect(world.coordinator.tasks.isEmpty)
    }

    // MARK: Removing

    @Test func removeNeedsConfirmation() async {
        let world = world()
        world.dialogs.confirmRemoveAnswer = false
        world.coordinator.confirmRemove(a)
        world.coordinator.confirmRemove(c)
        #expect(world.dialogs.removeAsked == ["Name 1"])
        #expect(world.accounts.list.contains(a))
        world.dialogs.confirmRemoveAnswer = true
        world.coordinator.confirmRemove(a)
        #expect(!world.accounts.list.contains(a))
        world.coordinator.tasks.last?.cancel()
        await finish(world)
    }

    @Test func removeTearsDownSelectsTheNextAndDeletesTheStore() async {
        let world = world()
        world.coordinator.start()
        world.unread.stopPolling()
        world.coordinator.tasks.last?.cancel()
        let page = world.fakePage(a)
        world.coordinator.remove(a)
        world.coordinator.remove(a)
        #expect(page?.isTornDown == true)
        #expect(world.accounts.selectedID == b)
        #expect(world.pages.pageIDs == [b])
        #expect(world.stores.closed == [a])
        await world.clock.advance(by: OrphanStores.removalDelays[0])
        await finish(world)
        #expect(world.stores.removed == [a])
        // Calls for the removed account change nothing.
        world.coordinator.signOut(a)
        world.coordinator.showGmailNotificationSetting(a)
        world.coordinator.titleChanged(PageTitle(unread: 1, hasCount: true, email: "x@y.com"), view: "inbox", for: a)
        #expect(world.stores.cleared.isEmpty)
        #expect(world.unread.tally.values.isEmpty)
        #expect(!world.pages.hasPage(a))
    }

    @Test func removingTheLastAccountLeavesNothingSelected() async {
        let world = world([a])
        world.coordinator.start()
        world.unread.stopPolling()
        world.coordinator.tasks.last?.cancel()
        world.coordinator.remove(a)
        #expect(world.accounts.selectedID == nil)
        #expect(world.pages.pageIDs.isEmpty)
        world.coordinator.tasks.last?.cancel()
        await finish(world)
    }

    // MARK: What pages ask for

    @Test func isSignedInReadsTheStoresCookies() async {
        let world = world()
        #expect(await world.coordinator.isSignedIn(a))
        #expect(!(await world.coordinator.isSignedIn(c)))
        world.stores.cookies[c] = [SignInCookies.Cookie(name: "SID", domain: "notgoogle.com", value: "x")]
        #expect(!(await world.coordinator.isSignedIn(c)))
    }

    @Test func composeInAWindow() {
        let world = world()
        let mailto = URL(string: "mailto:x@y.com")!
        world.coordinator.compose(mailto: mailto)
        #expect(world.windows.composed.map(\.url) == [GmailLinks.compose(from: mailto)])
        #expect(world.windows.composed.map(\.id) == [a])
        #expect(world.pages.pageIDs.isEmpty)
    }

    @Test func composeInTheMainWindow() {
        let world = world()
        world.preferences.composeInWindow = false
        world.coordinator.compose()
        #expect(world.windows.composed.isEmpty)
        #expect(world.fakePage(a)?.calls == [.load(GmailLinks.inbox), .load(GmailLinks.compose())])
        #expect(world.windows.broughtToFront == 1)
    }

    @Test func composeWithoutAccountsDoesNothing() {
        let world = world([])
        world.coordinator.compose(mailto: URL(string: "mailto:x@y.com"))
        #expect(world.windows.composed.isEmpty)
        #expect(world.windows.broughtToFront == 0)
    }

    @Test func linksFollowTheChromePreference() {
        let world = world()
        let link = URL(string: "https://example.com")!
        world.coordinator.openInBrowser(link)
        world.preferences.openLinksInChrome = true
        world.coordinator.openInBrowser(link)
        #expect(world.links.browser.map(\.chrome) == [false, true])
        world.coordinator.openInOtherApp(URL(string: "tel:123")!)
        #expect(world.links.other == [URL(string: "tel:123")!])
    }

    @Test func accountSwitchIsExplainedOnce() {
        let world = world()
        world.pages.openPage(for: a)
        world.coordinator.refuseAccountSwitch(reloadInboxOf: a)
        world.coordinator.refuseAccountSwitch(reloadInboxOf: nil)
        world.coordinator.refuseAccountSwitch(reloadInboxOf: c)
        #expect(world.dialogs.explained == 1)
        #expect(world.fakePage(a)?.calls == [.load(GmailLinks.inbox), .load(GmailLinks.inbox)])
        // Without a page nothing is made for it.
        #expect(!world.pages.hasPage(c))
    }

    @Test func noticeClickBringsTheAccountUp() {
        let world = world()
        world.coordinator.noticeClicked(accountID: b)
        #expect(world.accounts.selectedID == b)
        world.coordinator.noticeClicked(accountID: nil)
        world.coordinator.noticeClicked(accountID: c)
        #expect(world.accounts.selectedID == b)
        #expect(world.windows.broughtToFront == 3)
        // Over an extension's screen, the notice of the account shown brings its mail back.
        world.coordinator.screens.add(Screen(id: "plan", title: "Plan", systemImage: "star"))
        world.coordinator.screens.show("plan")
        world.coordinator.noticeClicked(accountID: nil)
        #expect(world.coordinator.screens.shownID == "plan")
        world.coordinator.noticeClicked(accountID: b)
        #expect(world.coordinator.screens.shownID == nil && world.accounts.selectedID == b)
    }

    @Test func clickingGmailsNotificationOpensItsMail() {
        let world = world()
        world.pages.openPage(for: a)
        world.coordinator.noticeClicked(accountID: a, pageNote: "n3")
        #expect(world.accounts.selectedID == a)
        #expect(world.fakePage(a)?.calls.last == .clickNotification("n3"))
        // The page that raised it is gone: the account still comes up, no page is made for it.
        world.coordinator.noticeClicked(accountID: b, pageNote: "n4")
        #expect(world.accounts.selectedID == b)
        #expect(world.fakePage(b)?.calls.contains(.clickNotification("n4")) != true)
        // A note without an account goes nowhere.
        world.coordinator.noticeClicked(accountID: nil, pageNote: "n5")
        #expect(world.fakePage(a)?.calls.filter { $0 == .clickNotification("n5") }.isEmpty == true)
    }

    @Test func clickingAFeedNotificationOpensItsConversation() async {
        let world = world(last: a)
        // The account has a page: Gmail goes there.
        world.coordinator.start()
        world.coordinator.noticeClicked(accountID: a, conversation: "#inbox/1a2")
        #expect(world.accounts.selectedID == a)
        #expect(world.fakePage(a)?.calls.last == .openMailbox("#inbox/1a2"))
        // It had none: its new page loads at it.
        world.coordinator.noticeClicked(accountID: b, conversation: "#inbox/3b4")
        #expect(world.fakePage(b)?.calls.last == .load(GmailLinks.inbox(at: "#inbox/3b4")))
        // Anything else that comes back as a conversation is ignored.
        world.coordinator.noticeClicked(accountID: a, conversation: "#settings/general")
        #expect(world.fakePage(a)?.calls.last == .openMailbox("#inbox/1a2"))
        // Gmail's own notification wins.
        world.coordinator.noticeClicked(accountID: a, pageNote: "n1", conversation: "#inbox/1a2")
        #expect(world.fakePage(a)?.calls.last == .clickNotification("n1"))
        world.coordinator.noticeClicked(accountID: nil, conversation: "#inbox/1a2")
        #expect(
            world.pageLog.notes.filter { $0.hasPrefix("Notification clicked") } == [
                "Notification clicked: account 1, from the feed, one message, had a page",
                "Notification clicked: account 2, from the feed, one message, no page before",
                "Notification clicked: account 1, from the feed, had a page",
                "Notification clicked: account 1, from Gmail, had a page",
                "Notification clicked: account none, from the feed, one message, no page before",
            ])
        world.unread.stopPolling()
        world.coordinator.tasks.last?.cancel()
        await finish(world)
    }

    @Test func gmailNotificationSettingIsShown() {
        let world = world()
        world.coordinator.showGmailNotificationSetting(b)
        #expect(world.accounts.selectedID == b)
        #expect(world.windows.broughtToFront == 1)
        #expect(world.fakePage(b)?.calls.last == .showNotificationSetting)
        world.coordinator.showGmailNotificationSetting(c)
        #expect(world.windows.broughtToFront == 1)
    }

    // MARK: What pages report

    @Test func reportsReachTheirUseCases() {
        let world = world()
        world.coordinator.titleChanged(PageTitle(unread: 2, hasCount: true, email: "me@x.com"), view: "inbox", for: a)
        #expect(world.unread.tally.count(for: a) == 2)
        world.coordinator.appearanceChanged(.dark, for: a)
        #expect(world.theme.appearance == .dark)
        world.coordinator.gmailNotification(title: "T", body: "B", note: "n1", for: a)
        #expect(world.notices.posted.map(\.title) == ["T"])
        #expect(world.notices.posted.map(\.pageNote) == ["n1"])
        world.coordinator.setGmailMenuInSidebar(false)
        #expect(!world.preferences.gmailMenuInSidebar)
    }

    @Test func leavingGmailsSettingsRereadsTheSetting() async {
        let world = world([a])
        world.confirmations.confirmed = []
        world.reader.answers[a] = .off
        await world.setup.checkGmail()
        world.pages.openPage(for: a)
        world.reader.answers[a] = .on
        // Menu changes outside the settings, and inside them, read nothing.
        world.coordinator.menuChanged(for: a) { $0.apply(items: [], current: "#inbox", language: nil) }
        world.coordinator.menuChanged(for: a) { $0.apply(items: [], current: "#settings/general", language: nil) }
        world.coordinator.menuChanged(for: a) { $0.apply(items: [], current: "#settings/labels", language: nil) }
        await settle()
        #expect(world.reader.reads == [a])
        world.coordinator.menuChanged(for: a) { $0.apply(items: [], current: "#inbox", language: nil) }
        #expect(await eventually { world.reader.reads == [a, a] })
        #expect(await eventually { world.setup.gmailOff.isEmpty })
    }

    @Test func menuOfAnAccountWithoutAPageIsIgnored() async {
        let world = world([a])
        world.coordinator.menuChanged(for: a) { $0.apply(items: [], current: "#settings", language: nil) }
        #expect(world.pages.menus.isEmpty)
    }
}
