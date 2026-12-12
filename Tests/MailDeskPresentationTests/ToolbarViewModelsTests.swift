import Combine
import Foundation
import MailDeskDomain
import Testing

@testable import MailDeskPresentation

private let a = UUID()
private let b = UUID()
private let c = UUID()

// MARK: Reading pane

@MainActor
struct ReadingPaneViewModelTests {
    private func make(_ ids: [UUID] = [a, b]) -> (ReadingPaneViewModel, World) {
        let world = World(accounts: ids.map { Account(id: $0) })
        return (ReadingPaneViewModel(coordinator: world.coordinator), world)
    }

    @Test func noAccountsNothingToApply() async {
        let (model, world) = make([])
        #expect(model.current == nil)
        #expect(!model.isEnabled)
        await model.apply(.vertical)
        #expect(model.pending == nil)
        #expect(world.factory.made.isEmpty)
    }

    @Test func noPageNothingToApply() async {
        let (model, world) = make()
        #expect(!model.isEnabled)
        await model.apply(.horizontal)
        #expect(model.pending == nil)
        #expect(model.current == nil)
        #expect(world.factory.made.isEmpty)
    }

    @Test func currentFollowsWhatGmailShowed() {
        let (model, world) = make()
        world.showSelected()
        #expect(model.isEnabled)
        // Unknown until the quick settings panel has been open.
        #expect(model.current == nil)
        world.menuActive(a, readingPane: .vertical)
        #expect(model.current == .vertical)
        // Another account's layout isn't this one's.
        world.pages.openPage(for: b)
        world.menuActive(b, readingPane: .horizontal)
        #expect(model.current == .vertical)
        world.accounts.select(b)
        #expect(model.current == .horizontal)
    }

    @Test func applyPressesTheLayout() async throws {
        let (model, world) = make()
        let page = try #require(world.showSelected())
        await model.apply(.horizontal)
        #expect(page.calls == [.load(GmailLinks.inbox), .setReadingPane(.horizontal)])
        #expect(model.pending == nil)
        #expect(model.isEnabled)
    }

    @Test func applyingTheCurrentLayoutDoesNothing() async throws {
        let (model, world) = make()
        let page = try #require(world.showSelected())
        world.menuActive(a, readingPane: .nosplit)
        await model.apply(.nosplit)
        #expect(page.calls == [.load(GmailLinks.inbox)])
    }

    @Test func failedApplyShowsTheQuickSettings() async throws {
        let (model, world) = make()
        let page = try #require(world.showSelected())
        page.readingPaneAnswer = "no reading pane options"
        await model.apply(.vertical)
        #expect(page.calls.suffix(2) == [.setReadingPane(.vertical), .showQuickSettings])
        #expect(model.pending == nil)
        #expect(model.isEnabled)
    }

    @Test func applyWhilePendingIsIgnored() async throws {
        let (model, world) = make()
        let page = try #require(world.showSelected())
        page.holds = true
        let first = Task { await model.apply(.horizontal) }
        #expect(await eventually { page.waitingCount == 1 })
        #expect(model.pending == .horizontal)
        #expect(model.current == .horizontal)
        #expect(!model.isEnabled)
        await model.apply(.vertical)
        await model.apply(.horizontal)
        await model.apply(.nosplit)
        #expect(page.calls == [.load(GmailLinks.inbox), .setReadingPane(.horizontal)])
        page.release()
        await first.value
        #expect(model.pending == nil)
        #expect(model.isEnabled)
        // Pressed once more afterwards, it goes through.
        page.holds = false
        await model.apply(.vertical)
        #expect(page.calls.last == .setReadingPane(.vertical))
    }

    @Test func pendingSelectionShowsBeforeGmailReports() async throws {
        let (model, world) = make()
        let page = try #require(world.showSelected())
        world.menuActive(a, readingPane: .nosplit)
        page.holds = true
        let task = Task { await model.apply(.vertical) }
        #expect(await eventually { page.waitingCount == 1 })
        #expect(model.current == .vertical)
        page.release()
        await task.value
        // Until Gmail reports the new layout, the control shows what Gmail last showed.
        #expect(model.current == .nosplit)
        world.menuActive(a, readingPane: .vertical)
        #expect(model.current == .vertical)
    }

    @Test func switchingAccountsMeanwhileAnswersOnTheFirstPage() async throws {
        let (model, world) = make()
        let pageA = try #require(world.showSelected())
        pageA.holds = true
        pageA.readingPaneAnswer = "failed"
        let task = Task { await model.apply(.horizontal) }
        #expect(await eventually { pageA.waitingCount == 1 })
        world.accounts.select(b)
        let pageB = try #require(world.showSelected())
        // Still disabled: one change at a time.
        #expect(!model.isEnabled)
        pageA.release()
        await task.value
        #expect(pageA.calls.last == .showQuickSettings)
        #expect(pageB.calls == [.load(GmailLinks.inbox)])
        #expect(model.isEnabled)
    }

    @Test func forwardsAccountAndPageChanges() async throws {
        let (model, world) = make()
        let changes = Counter(model.objectWillChange)
        world.accounts.select(b)
        #expect(changes.count == 1)
        world.showSelected()
        world.menuActive(b, readingPane: .vertical)
        #expect(changes.count == 2)
        // Its own pending state too: set and cleared.
        await model.apply(.horizontal)
        #expect(changes.count == 4)
    }

    @Test func stopsForwardingOnceReleased() {
        let world = World(accounts: [Account(id: a), Account(id: b)])
        var model: ReadingPaneViewModel? = ReadingPaneViewModel(coordinator: world.coordinator)
        weak var weakModel = model
        model = nil
        #expect(weakModel == nil)
        world.accounts.select(b)
        world.showSelected()
        world.menuActive(b)
    }
}

// MARK: Pager

@MainActor
struct PagerViewModelTests {
    private func make() -> (PagerViewModel, World) {
        let world = World(accounts: [Account(id: a), Account(id: b)])
        return (PagerViewModel(coordinator: world.coordinator), world)
    }

    private let middle = GmailPager(range: "51–100 of 1,234", hasOlder: true, hasNewer: true)

    @Test func nothingShownNothingToTurn() {
        let (model, world) = make()
        #expect(model.pager == nil)
        #expect(model.range == "")
        #expect(!model.canShowOlder && !model.canShowNewer)
        model.showOlder()
        model.showNewer()
        #expect(world.factory.made.isEmpty)
    }

    @Test func followsTheSelectedAccountsList() throws {
        let (model, world) = make()
        world.showSelected()
        world.menuActive(a, pager: middle)
        #expect(model.pager == middle)
        #expect(model.range == "51–100 of 1,234")
        #expect(model.canShowOlder && model.canShowNewer)
        // Another account's list isn't this one's.
        world.pages.openPage(for: b)
        world.menuActive(b, pager: GmailPager(range: "1–50 of 60", hasOlder: true, hasNewer: false))
        #expect(model.pager == middle)
        world.accounts.select(b)
        #expect(model.range == "1–50 of 60")
        #expect(model.canShowOlder && !model.canShowNewer)
    }

    @Test func turnsThePageOfTheSelectedAccount() throws {
        let (model, world) = make()
        let page = try #require(world.showSelected())
        world.menuActive(a, pager: middle)
        model.showOlder()
        model.showNewer()
        #expect(page.calls == [.load(GmailLinks.inbox), .turnPage(older: true), .turnPage(older: false)])
    }

    @Test func aMissingPageOrButtonTurnsNothing() throws {
        let (model, world) = make()
        let page = try #require(world.showSelected())
        world.menuActive(a, pager: GmailPager(range: "1–20 of 20", hasOlder: false, hasNewer: false))
        model.showOlder()
        model.showNewer()
        #expect(page.calls == [.load(GmailLinks.inbox)])
        // An account without a page has no list to turn.
        world.menuActive(b, pager: middle)
        world.accounts.select(b)
        #expect(model.pager == nil)
        #expect(!model.canShowOlder && !model.canShowNewer)
        model.showOlder()
        #expect(world.factory.made.count == 1)
    }

    @Test func changesOnlyWhenThePagerDoes() {
        let (model, world) = make()
        world.showSelected()
        let changes = Counter(model.objectWillChange)
        world.menuActive(a, pager: middle)
        #expect(changes.count == 1)
        // Folders and counts changing don't redraw the pager.
        world.menuActive(a, current: "#sent", pager: middle)
        #expect(changes.count == 1)
    }
}

// MARK: Notification setup

@MainActor
struct NotificationSetupViewModelTests {
    private func make(
        _ accounts: [Account] = [
            Account(id: a, customName: "Work"), Account(id: b, email: "me@home.com"),
            Account(id: c),
        ]
    ) -> (NotificationSetupViewModel, World) {
        let world = World(accounts: accounts)
        return (NotificationSetupViewModel(coordinator: world.coordinator), world)
    }

    @Test func allSetUpNeedsNoAttention() async {
        let (model, world) = make()
        world.reader.answers = [a: .on, b: .on, c: .on]
        await model.checkAgain()
        #expect(!model.needsAttention)
        #expect(!model.systemOff)
        #expect(!model.checking)
        #expect(model.gmailOffAccounts.isEmpty)
        #expect(world.reader.reads == [a, b, c])
    }

    @Test func noAccountsChecksOnlyTheSystem() async {
        let (model, world) = make([])
        world.notices.blocks = true
        await model.checkAgain()
        #expect(model.systemOff)
        #expect(model.needsAttention)
        #expect(model.gmailOffAccounts.isEmpty)
        #expect(world.reader.reads.isEmpty)
    }

    @Test func systemOffAndBackOn() async {
        let (model, world) = make()
        world.notices.blocks = true
        await model.checkAgain()
        #expect(model.systemOff)
        #expect(model.needsAttention)
        world.notices.blocks = false
        await model.checkAgain()
        #expect(!model.systemOff)
        #expect(!model.needsAttention)
    }

    @Test func gmailOffAccountsInSidebarOrder() async {
        let (model, world) = make()
        world.reader.answers = [a: .off, b: .on, c: .off]
        await model.checkAgain()
        #expect(model.needsAttention)
        #expect(!model.systemOff)
        #expect(model.gmailOffAccounts == [.init(id: a, name: "Work"), .init(id: c, name: Account.unnamed)])
        world.accounts.move(c, by: -2)
        world.accounts.rename(c, to: "Side")
        #expect(model.gmailOffAccounts.map(\.id) == [c, a])
        #expect(model.gmailOffAccounts.map(\.name) == ["Side", "Work"])
    }

    @Test func removedAccountsLeaveTheList() async {
        let (model, world) = make()
        world.reader.answers = [a: .off, b: .off]
        await model.checkAgain()
        world.coordinator.remove(b)
        #expect(model.gmailOffAccounts.map(\.id) == [a])
        for task in world.coordinator.tasks { task.cancel() }
    }

    @Test func unreadableSettingIsNotReportedOff() async {
        let (model, world) = make()
        // nil: the page didn't load; signed out: nothing to say.
        world.reader.answers = [a: .signedOut]
        world.stores.cookies[c] = []
        await model.checkAgain()
        #expect(model.gmailOffAccounts.isEmpty)
        #expect(!model.needsAttention)
    }

    @Test func checkingWhileGmailIsRead() async {
        let (model, world) = make()
        world.reader.holds = true
        let task = Task { await model.checkAgain() }
        #expect(await eventually { world.reader.waitingCount == 1 })
        #expect(model.checking)
        world.reader.release()
        #expect(await eventually { world.reader.waitingCount == 1 && world.reader.reads.count == 2 })
        world.reader.holds = false
        world.reader.release()
        await task.value
        #expect(!model.checking)
    }

    @Test func openGmailSettingBringsUpTheAccount() {
        let (model, world) = make()
        model.openGmailSetting(c)
        #expect(world.accounts.selectedID == c)
        #expect(world.fakePage(c)?.calls.last == .showNotificationSetting)
        #expect(world.windows.broughtToFront == 1)
    }

    @Test func openGmailSettingOfAnUnknownAccountDoesNothing() {
        let (model, world) = make()
        model.openGmailSetting(UUID())
        #expect(world.accounts.selectedID == a)
        #expect(world.factory.made.isEmpty)
        #expect(world.windows.broughtToFront == 0)
    }

    @Test func openSystemSettings() {
        let (model, world) = make()
        model.openSystemSettings()
        #expect(world.notices.openedSettings == 1)
    }

    @Test func forwardsSetupAndAccountChanges() async {
        let (model, world) = make()
        let changes = Counter(model.objectWillChange)
        world.accounts.rename(a, to: "Job")
        #expect(changes.count == 1)
        world.notices.blocks = true
        await world.setup.refreshSystem()
        #expect(changes.count == 2)
    }

    @Test func stopsForwardingOnceReleased() async {
        let world = World(accounts: [Account(id: a)])
        var model: NotificationSetupViewModel? = NotificationSetupViewModel(coordinator: world.coordinator)
        weak var weakModel = model
        model = nil
        #expect(weakModel == nil)
        world.accounts.rename(a, to: "Job")
        world.notices.blocks = true
        await world.setup.refreshSystem()
    }
}

// MARK: Settings

@MainActor
private final class FakeDefaultEmailApp: DefaultEmailApp {
    var error: Error?
    private(set) var calls = 0

    func makeDefault() async throws {
        calls += 1
        if let error { throw error }
    }
}

private struct Refused: LocalizedError {
    var errorDescription: String? { "MailDesk couldn't become the default email app." }
}

private struct Plain: Error {}

@MainActor
private final class FakeUpdateSource: UpdateSource {
    func latestVersion() async -> AppVersion? { AppVersion("2.0") }
}

@MainActor
struct SettingsViewModelTests {
    private func make() -> (SettingsViewModel, World, FakeDefaultEmailApp) {
        let world = World(accounts: [Account(id: a), Account(id: b)])
        let app = FakeDefaultEmailApp()
        let updates = UpdatesInteractor(
            source: FakeUpdateSource(), preferences: world.preferences, dialogs: world.dialogs, links: world.links,
            accounts: world.accounts, tutorial: world.coordinator.tutorial, clock: world.clock, log: world.log,
            currentVersion: "1.0")
        return (
            SettingsViewModel(
                preferences: world.preferences, coordinator: world.coordinator, defaultApp: app,
                updates: updates),
            world, app
        )
    }

    @Test func updateChecksAreASettingAndAMenuItem() async {
        let (model, world, _) = make()
        #expect(!model.checkForUpdates)
        model.checkForUpdates = true
        // Chosen here, it isn't asked about any more.
        #expect(world.preferences.checkForUpdates && world.preferences.askedAboutUpdates)
        model.checkForUpdates = false
        #expect(!model.checkForUpdates && !world.preferences.checkForUpdates)
        await model.checkForUpdatesNow()
        #expect(world.dialogs.announced.map(\.version) == ["2.0"])
    }

    @Test func readsThePreferences() {
        let (model, world, _) = make()
        #expect(model.composeInWindow)
        #expect(!model.openLinksInChrome)
        #expect(model.gmailMenuInSidebar)
        world.preferences.composeInWindow = false
        world.preferences.openLinksInChrome = true
        world.preferences.gmailMenuInSidebar = false
        #expect(!model.composeInWindow)
        #expect(model.openLinksInChrome)
        #expect(!model.gmailMenuInSidebar)
        #expect(model.defaultAppResult == nil)
    }

    @Test func writesThePreferencesAndPublishes() {
        let (model, world, _) = make()
        let changes = Counter(model.objectWillChange)
        model.composeInWindow = false
        #expect(!world.preferences.composeInWindow)
        model.openLinksInChrome = true
        #expect(world.preferences.openLinksInChrome)
        #expect(changes.count == 2)
        // The same value again is harmless.
        model.openLinksInChrome = true
        #expect(world.preferences.openLinksInChrome)
    }

    @Test func gmailMenuSettingAppliesToOpenPages() {
        let (model, world, _) = make()
        let page = world.showSelected()
        let changes = Counter(model.objectWillChange)
        model.gmailMenuInSidebar = false
        #expect(!world.preferences.gmailMenuInSidebar)
        #expect(page?.calls.last == .setGmailMenuInSidebar(false))
        #expect(changes.count == 1)
        model.gmailMenuInSidebar = true
        #expect(model.gmailMenuInSidebar)
        #expect(page?.calls.last == .setGmailMenuInSidebar(true))
    }

    @Test func gmailMenuSettingWithoutPagesIsSavedForLater() {
        let (model, world, _) = make()
        model.gmailMenuInSidebar = false
        #expect(!world.preferences.gmailMenuInSidebar)
        #expect(world.factory.made.isEmpty)
    }

    @Test func makeDefaultSaysSo() async {
        let (model, _, app) = make()
        await model.makeDefaultEmailApp()
        #expect(app.calls == 1)
        #expect(model.defaultAppResult == "Email links now open in MailDesk.")
    }

    @Test func makeDefaultFailureSaysWhy() async {
        let (model, _, app) = make()
        app.error = Refused()
        await model.makeDefaultEmailApp()
        #expect(model.defaultAppResult == "MailDesk couldn't become the default email app.")
    }

    @Test func failureWithoutADescriptionStillSaysSomething() async throws {
        let (model, _, app) = make()
        app.error = Plain()
        await model.makeDefaultEmailApp()
        let text = try #require(model.defaultAppResult)
        #expect(!text.isEmpty)
        #expect(text != "Email links now open in MailDesk.")
    }

    @Test func aLaterTryReplacesTheResult() async {
        let (model, _, app) = make()
        app.error = Refused()
        await model.makeDefaultEmailApp()
        app.error = nil
        await model.makeDefaultEmailApp()
        #expect(model.defaultAppResult == "Email links now open in MailDesk.")
        app.error = Refused()
        await model.makeDefaultEmailApp()
        #expect(model.defaultAppResult == "MailDesk couldn't become the default email app.")
        #expect(app.calls == 3)
    }
}

// MARK: Loading cover

@MainActor
struct LoadingCoverViewModelTests {
    @Test func followsThePagesLoading() async {
        let clock = FakeClock()
        let loading = PageLoading(clock: clock)
        let model = LoadingCoverViewModel(loading: loading)
        #expect(!model.isShown)
        let changes = Counter(model.objectWillChange)
        loading.start()
        #expect(model.isShown)
        #expect(changes.count == 1)
        loading.finish()
        // Shown at least `minimumShown`.
        #expect(model.isShown)
        await clock.advance(by: PageLoading.minimumShown)
        #expect(!model.isShown)
        #expect(changes.count == 2)
    }

    @Test func finishWithoutStartChangesNothing() {
        let loading = PageLoading(clock: FakeClock())
        let model = LoadingCoverViewModel(loading: loading)
        let changes = Counter(model.objectWillChange)
        loading.finish(after: -1)
        loading.finish(after: .nan)
        #expect(!model.isShown)
        #expect(changes.count == 0)
    }

    @Test func timesOutWithoutAnAnswer() async {
        let clock = FakeClock()
        let loading = PageLoading(clock: clock)
        let model = LoadingCoverViewModel(loading: loading)
        loading.start()
        await clock.advance(by: PageLoading.timeout - 1)
        #expect(model.isShown)
        await clock.advance(by: 1)
        #expect(!model.isShown)
    }

    @Test func stopsForwardingOnceReleased() {
        let loading = PageLoading(clock: FakeClock())
        var model: LoadingCoverViewModel? = LoadingCoverViewModel(loading: loading)
        weak var weakModel = model
        model = nil
        #expect(weakModel == nil)
        loading.start()
    }
}
