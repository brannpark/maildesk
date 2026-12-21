import Combine
import Foundation
import MailDeskDomain
import Testing

@testable import MailDeskPresentation

private let a = UUID()
private let b = UUID()
private let c = UUID()

@MainActor
struct MainWindowViewModelTests {
    private func make(
        _ accounts: [Account] = [
            Account(id: a, customName: "Work", email: "me@work.com"),
            Account(id: b, email: "me@home.com"), Account(id: c),
        ],
        last: UUID? = nil, themes: [UUID: Appearance] = [:]
    ) -> (MainWindowViewModel, World) {
        let world = World(accounts: accounts, lastSelection: last, themes: themes)
        return (MainWindowViewModel(coordinator: world.coordinator), world)
    }

    // MARK: Without accounts

    @Test func noAccountsShowTheWelcomeScreen() {
        let (model, world) = make([])
        #expect(!model.hasAccounts)
        #expect(model.selectedAccountID == nil)
        #expect(model.title == "MailDesk")
        #expect(model.appearance == nil)
        #expect(model.accountMenu.isEmpty)
        #expect(model.selectedPage == nil)
        #expect(!model.hasSelectedPage)
        #expect(world.showSelected() == nil)
    }

    @Test func noAccountsMakeEveryActionANoOp() {
        let (model, world) = make([])
        model.compose()
        model.showAllSettings()
        model.reload()
        model.goBack()
        model.goForward()
        model.goToInbox()
        model.selectNext()
        model.selectPrevious()
        for index in [0, 1, -1, Int.min, Int.max] { model.select(index: index) }
        model.signOutSelected()
        model.removeSelected()
        #expect(model.selectedAccountID == nil)
        #expect(world.windows.composed.isEmpty)
        #expect(world.factory.made.isEmpty)
        #expect(world.dialogs.signOutAsked.isEmpty)
        #expect(world.dialogs.removeAsked.isEmpty)
        #expect(world.accountStore.saves.isEmpty)
        // Adding is the one thing to do.
        model.addAccount()
        #expect(world.windows.signIns == 1)
    }

    // MARK: Title and appearance

    @Test func titleIsTheSelectedAccountsName() {
        let (model, world) = make()
        #expect(model.hasAccounts)
        #expect(model.selectedAccountID == a)
        #expect(model.title == "Work")
        world.accounts.select(b)
        #expect(model.title == "me@home.com")
        world.accounts.select(c)
        #expect(model.title == Account.unnamed)
    }

    @Test func titleWaitsForANewAccountsAddress() async {
        let (model, world) = make([Account(id: a, customName: "Work")])
        world.coordinator.signInCompleted(b)
        #expect(model.selectedAccountID == b)
        #expect(model.title == "MailDesk")
        world.accounts.recordAddress("new@example.com", for: b)
        #expect(model.title == "new@example.com")
    }

    @Test func titleShowsANewAccountOnceTheWaitIsOver() async {
        let (model, world) = make([])
        world.coordinator.signInCompleted(b)
        #expect(model.title == "MailDesk")
        await world.clock.advance(by: AccountsInteractor.addressWait)
        #expect(model.title == Account.unnamed)
    }

    @Test func appearanceFollowsTheSelectedAccountsTheme() {
        let (model, world) = make(themes: [a: .dark, b: .light])
        #expect(model.appearance == .dark)
        // What the coordinator does on a selection once started.
        world.theme.selectionChanged(to: b)
        #expect(model.appearance == .light)
        // Unknown theme keeps the current one.
        world.theme.selectionChanged(to: c)
        #expect(model.appearance == .light)
    }

    @Test func appearanceIsSystemWithoutAKnownTheme() {
        #expect(make().0.appearance == nil)
    }

    // MARK: Account menu

    @Test func accountMenuHasShortcutsForTheFirstNine() {
        let ids = (0..<11).map { _ in UUID() }
        let (model, _) = make(ids.enumerated().map { Account(id: $1, customName: "Account \($0 + 1)") })
        let menu = model.accountMenu
        #expect(menu.map(\.id) == ids)
        #expect(menu.map(\.index) == Array(0..<11))
        #expect(menu.map(\.title) == (1...11).map { "Account \($0)" })
        #expect(menu.map(\.shortcut) == ["1", "2", "3", "4", "5", "6", "7", "8", "9", nil, nil])
    }

    @Test func accountMenuFollowsTheSidebarOrderAndNames() {
        let (model, world) = make()
        world.accounts.move(c, by: -2)
        world.accounts.rename(b, to: "Home")
        #expect(model.accountMenu.map(\.id) == [c, a, b])
        #expect(model.accountMenu.map(\.title) == [Account.unnamed, "Work", "Home"])
        #expect(model.accountMenu.map(\.shortcut) == ["1", "2", "3"])
    }

    // MARK: Selection

    @Test func selectByIndex() {
        let (model, _) = make()
        model.select(index: 2)
        #expect(model.selectedAccountID == c)
        model.select(index: 0)
        #expect(model.selectedAccountID == a)
        // Switching puts the keyboard on the mail; the account shown again, in the sidebar.
        #expect(model.mailListFocusRequests == 2 && model.sidebarFocusRequests == 0)
        model.select(index: 0)
        #expect(model.mailListFocusRequests == 2 && model.sidebarFocusRequests == 1)
    }

    @Test func anAccountScreenSaysWhoseItIs() {
        let (model, world) = make()
        world.coordinator.screens.addAccountScreen(Screen(id: "kept", title: "Kept", systemImage: "tray"))
        #expect(model.shownScreenAccount == nil)
        world.coordinator.showAccountScreen("kept", of: b)
        #expect(model.shownScreen?.id == "kept" && model.shownScreenAccount == b && model.title == "Kept")
    }

    @Test func aPluginsScreenTakesTheDetailUntilAnAccountIsChosen() throws {
        let (model, world) = make()
        let page = try #require(world.showSelected())
        let screens = world.coordinator.screens
        screens.add(Screen(id: "plan", title: "Plan", systemImage: "star"))
        var changes = 0
        let watch = model.objectWillChange.sink { changes += 1 }
        #expect(model.showsMail && model.canGoToList && model.canReload)
        screens.show("plan")
        #expect(model.shownScreen?.id == "plan" && model.title == "Plan" && changes == 1)
        // The mail's actions are off over the screen: they'd act on a page out of sight.
        #expect(!model.showsMail && model.canGoToList && model.canReload)
        let calls = page.calls
        model.reload()
        model.goBack()
        model.goForward()
        model.goToInbox()
        model.toggleRead()
        model.focusSearch()
        model.focusMailList()
        #expect(model.shownScreen?.id == "plan" && page.calls == calls)
        // ⌘L is the screen's own: its start, the keyboard on it; ⌘R reads its data again.
        #expect(model.screenHomeRequests == 1 && model.screenReloadRequests == 1)
        // Its view is told to take the keyboard.
        screens.focus()
        #expect(model.screenFocusRequests == 1 && changes == 4)
        // ⌘1 of the account shown: its mail back, the keyboard on it.
        model.select(index: 0)
        #expect(model.shownScreen == nil && model.mailListFocusRequests == 1 && model.sidebarFocusRequests == 0)
        #expect(model.showsMail)
        watch.cancel()
    }

    @Test func theScreensHaveTheNumberRowsKeysAfterTheAccounts() {
        let (model, world) = make()
        #expect(model.screenMenu.isEmpty)
        for id in ["plan", "more", "third", "fourth"] {
            world.coordinator.screens.add(Screen(id: id, title: id, systemImage: "star"))
        }
        #expect(model.screenMenu.map(\.shortcut) == ["0", "-", "=", nil])
        #expect(model.screenMenu.first == ScreenMenuItem(id: "plan", title: "plan", shortcut: "0"))
        // ⌘0: the screen, the keyboard on its sidebar row.
        model.showScreen("more")
        #expect(model.shownScreen?.id == "more" && model.sidebarFocusRequests == 1)
    }

    @Test func withoutAccountsNoScreenIsShown() {
        let world = World()
        let model = MainWindowViewModel(coordinator: world.coordinator)
        world.coordinator.screens.add(Screen(id: "plan", title: "Plan", systemImage: "star"))
        model.showScreen("plan")
        #expect(model.shownScreen == nil)
    }

    @Test(arguments: [-1, 3, 9, Int.min, Int.max])
    func selectOutsideTheListChangesNothing(index: Int) {
        let (model, world) = make(last: b)
        model.select(index: index)
        #expect(model.selectedAccountID == b)
        #expect(world.accountStore.lastSelection == b)
        #expect(model.sidebarFocusRequests == 0 && model.mailListFocusRequests == 0)
    }

    @Test func otherWaysOfSwitchingLeaveTheKeyboardWhereItIs() {
        let (model, _) = make()
        model.selectNext()
        model.selectPrevious()
        #expect(model.sidebarFocusRequests == 0 && model.mailListFocusRequests == 0)
    }

    @Test func nextAndPreviousWrapAround() {
        let (model, _) = make()
        model.selectPrevious()
        #expect(model.selectedAccountID == c)
        model.selectNext()
        #expect(model.selectedAccountID == a)
        model.selectNext()
        #expect(model.selectedAccountID == b)
    }

    @Test func nextWithOneAccountStays() {
        let (model, _) = make([Account(id: a)])
        model.selectNext()
        model.selectPrevious()
        #expect(model.selectedAccountID == a)
    }

    // MARK: Page actions

    @Test func pageActionsNeedAPage() throws {
        let (model, world) = make()
        // Accounts, but no page yet (before launch finished).
        #expect(model.selectedPage == nil)
        #expect(!model.hasSelectedPage)
        model.showAllSettings()
        model.reload()
        model.goBack()
        model.goForward()
        model.goToInbox()
        model.toggleRead()
        model.focusSearch()
        model.focusMailList()
        #expect(world.factory.made.isEmpty)

        let page = try #require(world.showSelected())
        #expect(model.selectedPage === page)
        #expect(model.hasSelectedPage)
        model.showAllSettings()
        model.reload()
        model.goBack()
        model.goForward()
        model.goToInbox()
        model.toggleRead()
        model.focusSearch()
        model.focusMailList()
        #expect(
            page.calls == [
                .load(GmailLinks.inbox), .openMailbox("#settings/general"), .reload, .goBack, .goForward,
                .load(GmailLinks.inbox), .toggleRead, .focusSearch, .focusMailList,
            ])
    }

    @Test func pageActionsGoToTheSelectedAccountsPageOnly() throws {
        let (model, world) = make()
        let pageA = try #require(world.showSelected())
        world.accounts.select(b)
        // b has no page yet: nothing happens, and a's page isn't touched.
        #expect(!model.hasSelectedPage)
        model.reload()
        #expect(pageA.calls == [.load(GmailLinks.inbox)])
        let pageB = try #require(world.showSelected())
        model.reload()
        #expect(pageB.calls.last == .reload)
        #expect(pageA.calls == [.load(GmailLinks.inbox)])
    }

    @Test func composeUsesTheSelectedAccount() {
        let (model, world) = make(last: b)
        model.compose()
        #expect(world.windows.composed.map(\.id) == [b])
        world.preferences.composeInWindow = false
        model.compose()
        #expect(world.fakePage(b)?.calls.last == .load(GmailLinks.compose(from: nil)))
        #expect(world.windows.broughtToFront == 1)
    }

    @Test func addAccountOpensSignIn() {
        let (model, world) = make()
        model.addAccount()
        #expect(world.windows.signIns == 1)
    }

    // MARK: Sign out and remove

    @Test func signOutAsksAboutTheSelectedAccount() async {
        let (model, world) = make(last: a)
        world.dialogs.confirmSignOutAnswer = false
        model.signOutSelected()
        #expect(world.dialogs.signOutAsked == ["Work"])
        #expect(world.accounts.account(a)?.email == "me@work.com")
        world.dialogs.confirmSignOutAnswer = true
        model.signOutSelected()
        #expect(world.accounts.account(a)?.email == nil)
        for task in world.coordinator.tasks { await task.value }
        #expect(world.stores.cleared == [a])
    }

    @Test func removeAsksAboutTheSelectedAccount() {
        let (model, world) = make(last: b)
        world.dialogs.confirmRemoveAnswer = false
        model.removeSelected()
        #expect(world.dialogs.removeAsked == ["me@home.com"])
        #expect(world.accounts.accounts.count == 3)
        world.dialogs.confirmRemoveAnswer = true
        model.removeSelected()
        #expect(world.accounts.list.ids == [a, c])
        #expect(model.selectedAccountID == a)
        for task in world.coordinator.tasks { task.cancel() }
    }

    @Test func removingTheLastAccountGoesBackToWelcome() {
        let (model, world) = make([Account(id: a)])
        model.removeSelected()
        #expect(!model.hasAccounts)
        #expect(model.title == "MailDesk")
        // Again, with nothing selected: nothing more is asked.
        model.removeSelected()
        #expect(world.dialogs.removeAsked.count == 1)
        for task in world.coordinator.tasks { task.cancel() }
    }

    // MARK: Updates

    @Test func forwardsAccountsThemeAndPageChanges() {
        let (model, world) = make()
        let changes = Counter(model.objectWillChange)
        world.accounts.rename(a, to: "Job")
        #expect(changes.count == 1)
        world.coordinator.appearanceChanged(.dark, for: a)
        #expect(changes.count == 2)
        world.showSelected()
        #expect(changes.count == 3)
        world.pages.forget(a)
        #expect(changes.count == 4)
    }

    @Test func ignoresMenuAndUnreadUpdates() async {
        // They have their own view models, so the window and its menus don't re-render for them.
        let (model, world) = make()
        world.showSelected()
        let changes = Counter(model.objectWillChange)
        world.menuActive(a, current: "#starred")
        world.menuActive(a, current: "#sent")
        await world.feedUnread([b: 5, c: 7])
        #expect(world.unread.tally.total == 12)
        #expect(changes.count == 0)
    }

    @Test func anUnreachablePageIsToldAndTriedAgain() {
        let (model, world) = make(last: a)
        world.coordinator.start()
        world.unread.stopPolling()
        var changes = 0
        let watch = model.objectWillChange.sink { changes += 1 }
        #expect(model.unreachableAccount == nil)
        world.coordinator.pageFailed(for: a, offline: true)
        #expect(model.unreachableAccount == a)
        #expect(changes == 1)
        model.retryPage()
        #expect(world.fakePage(a)?.calls.last == .reload)
        // Another account selected: its page is fine.
        world.accounts.select(b)
        #expect(model.unreachableAccount == nil)
        watch.cancel()
        // Without accounts Try Again has nothing to load.
        make([]).0.retryPage()
    }

    @Test func titleUpdatesDontReRenderTheWindow() {
        // Every Gmail title (each count change) reaches `AccountsInteractor.recordAddress`. It
        // must not publish when no address was awaited, or the window and its menus would
        // re-render on every unread change.
        let (model, world) = make()
        world.showSelected()
        let changes = Counter(model.objectWillChange)
        world.setUnread(5, for: a, email: "me@work.com")
        #expect(world.unread.tally.count(for: a) == 5)
        #expect(changes.count == 0)
    }

    @Test func stopsForwardingOnceReleased() {
        let world = World(accounts: [Account(id: a), Account(id: b)])
        var model: MainWindowViewModel? = MainWindowViewModel(coordinator: world.coordinator)
        weak var weakModel = model
        model = nil
        #expect(weakModel == nil)
        world.accounts.select(b)
        world.coordinator.appearanceChanged(.dark, for: b)
        world.showSelected()
    }

    @Test func menuItemsCompare() {
        let item = AccountMenuItem(id: a, index: 0, title: "Work", shortcut: "1")
        #expect(item == AccountMenuItem(id: a, index: 0, title: "Work", shortcut: "1"))
        #expect(item != AccountMenuItem(id: a, index: 0, title: "Work", shortcut: nil))
    }
}
