import Combine
import Foundation
import Testing

@testable import MailDeskDomain

private let a = UUID()
private let b = UUID()
private let c = UUID()

@MainActor
struct AccountsInteractorTests {
    private func make(_ ids: [UUID] = [a, b, c], last: UUID? = nil) -> (
        AccountsInteractor, MemoryAccountStore, FakeClock
    ) {
        let store = MemoryAccountStore(ids.map { Account(id: $0) }, lastSelection: last)
        let clock = FakeClock()
        return (AccountsInteractor(store: store, clock: clock), store, clock)
    }

    @Test func loadsAndSelectsTheLastSelection() {
        let (accounts, _, _) = make(last: b)
        #expect(accounts.accounts.map(\.id) == [a, b, c])
        #expect(accounts.selectedID == b)
        #expect(accounts.selectedAccount?.id == b)
        #expect(accounts.account(c)?.id == c)
        #expect(accounts.account(UUID()) == nil)
    }

    @Test func unknownLastSelectionSelectsTheFirst() {
        #expect(make(last: UUID()).0.selectedID == a)
        #expect(make(last: nil).0.selectedID == a)
    }

    @Test func noAccountsSelectNothing() {
        let (accounts, _, _) = make([], last: a)
        #expect(accounts.selectedID == nil)
        #expect(accounts.selectedAccount == nil)
        #expect(!accounts.selectAdjacent(1))
        #expect(!accounts.select(index: 0))
    }

    @Test func damagedSavedListLosesDuplicates() {
        let store = MemoryAccountStore([Account(id: a), Account(id: a, customName: "dupe"), Account(id: b)])
        let accounts = AccountsInteractor(store: store, clock: FakeClock())
        #expect(accounts.list.ids == [a, b])
        #expect(accounts.account(a)?.customName == nil)
    }

    @Test func selectChangesOnlyForAnotherListedAccount() {
        let (accounts, store, _) = make()
        #expect(!accounts.select(a))
        #expect(!accounts.select(UUID()))
        #expect(store.lastSelection == nil)
        #expect(accounts.select(c))
        #expect(accounts.selectedID == c)
        #expect(store.lastSelection == c)
    }

    @Test(arguments: [-1, 3, 9, Int.min, Int.max])
    func selectOutsideIndexDoesNothing(index: Int) {
        let (accounts, _, _) = make()
        #expect(!accounts.select(index: index))
        #expect(accounts.selectedID == a)
    }

    @Test func selectIndex() {
        let (accounts, _, _) = make()
        #expect(accounts.select(index: 2))
        #expect(accounts.selectedID == c)
        #expect(!accounts.select(index: 2))
    }

    @Test(arguments: [(1, b), (-1, c), (3, nil), (4, b), (Int.max, b), (Int.min, b), (0, nil)] as [(Int, UUID?)])
    func selectAdjacentWraps(step: Int, expected: UUID?) {
        let (accounts, _, _) = make()
        // From a. Int.max % 3 is 1 and Int.min % 3 is -2: both land on b. 0 and 3 stay.
        let moved = accounts.selectAdjacent(step)
        #expect(moved == (expected != nil))
        #expect(accounts.selectedID == (expected ?? a))
    }

    @Test func addSignedInSelectsAndWaitsForTheAddress() async {
        let (accounts, store, clock) = make([a])
        #expect(accounts.addSignedIn(b))
        #expect(accounts.selectedID == b)
        #expect(store.saved.map(\.id) == [a, b])
        #expect(accounts.awaitingAddress == [b])
        #expect(await eventually { clock.sleeping == 1 })
        await clock.advance(by: AccountsInteractor.addressWait - 1)
        #expect(accounts.awaitingAddress == [b])
        await clock.advance(by: 1)
        #expect(await eventually { accounts.awaitingAddress.isEmpty })
        #expect(accounts.account(b)?.email == nil)
    }

    @Test func addingAnExistingAccountIsRefused() {
        let (accounts, store, _) = make([a, b])
        #expect(!accounts.addSignedIn(a))
        #expect(store.saves.isEmpty)
        #expect(accounts.awaitingAddress.isEmpty)
        #expect(accounts.selectedID == a)
    }

    @Test func addressEndsTheWaitAndIsKept() async {
        let (accounts, store, clock) = make([])
        accounts.addSignedIn(a)
        #expect(await eventually { clock.sleeping == 1 })
        accounts.recordAddress(" me@example.com ", for: a)
        #expect(accounts.awaitingAddress.isEmpty)
        #expect(accounts.account(a)?.email == "me@example.com")
        #expect(store.saved.first?.email == "me@example.com")
        // The wait was cancelled: nothing sleeps any more.
        #expect(await eventually { clock.sleeping == 0 })
        // The first address stays: a store holds one account.
        let saves = store.saves.count
        accounts.recordAddress("other@example.com", for: a)
        accounts.recordAddress("me@example.com", for: a)
        #expect(accounts.account(a)?.email == "me@example.com")
        #expect(store.saves.count == saves)
    }

    @Test(arguments: [nil, "", " ", "Gmail", "not an address", "a@b", "<me@example.com>"] as [String?])
    func nonAddressesAreIgnored(value: String?) async {
        let (accounts, store, _) = make([])
        accounts.addSignedIn(a)
        let saves = store.saves.count
        accounts.recordAddress(value, for: a)
        #expect(accounts.account(a)?.email == nil)
        #expect(accounts.awaitingAddress == [a])
        #expect(store.saves.count == saves)
    }

    @Test func repeatedTitlesDontPublish() {
        let (accounts, _, _) = make([a])
        accounts.recordAddress("me@example.com", for: a)
        var changes = 0
        let watch = accounts.objectWillChange.sink { changes += 1 }
        // Gmail sets its title on every count change: nothing about the account changes.
        for _ in 0..<5 { accounts.recordAddress("me@example.com", for: a) }
        withExtendedLifetime(watch) { #expect(changes == 0) }
    }

    @Test func addressForAnUnknownAccountIsIgnored() {
        let (accounts, store, _) = make([a])
        accounts.recordAddress("me@example.com", for: b)
        #expect(accounts.account(b) == nil)
        #expect(store.saves.isEmpty)
    }

    @Test func renameSavesOnlyChanges() {
        let (accounts, store, _) = make([a])
        accounts.rename(a, to: "  ")
        accounts.rename(UUID(), to: "Work")
        #expect(store.saves.isEmpty)
        accounts.rename(a, to: " Work\n")
        #expect(accounts.account(a)?.customName == "Work")
        accounts.rename(a, to: "Work")
        #expect(store.saves.count == 1)
        accounts.rename(a, to: nil)
        #expect(accounts.account(a)?.customName == nil)
        #expect(store.saves.count == 2)
    }

    @Test func movesSaveOnlyChanges() {
        let (accounts, store, _) = make()
        accounts.move(fromOffsets: IndexSet([7]), toOffset: 0)
        accounts.move(fromOffsets: IndexSet([0]), toOffset: 1)
        accounts.move(a, by: -1)
        accounts.move(UUID(), by: 1)
        accounts.move(a, by: Int.min)
        #expect(store.saves.isEmpty)
        accounts.move(fromOffsets: IndexSet([0]), toOffset: 3)
        #expect(accounts.list.ids == [b, c, a])
        accounts.move(a, by: Int.min)
        #expect(accounts.list.ids == [a, b, c])
        accounts.move(a, by: Int.max)
        #expect(accounts.list.ids == [b, c, a])
        #expect(store.saves.count == 3)
        #expect(store.saved.map(\.id) == [b, c, a])
    }

    @Test func clearAddressKeepsTheEntry() {
        let store = MemoryAccountStore([Account(id: a, customName: "Work", email: "me@example.com")])
        let accounts = AccountsInteractor(store: store, clock: FakeClock())
        accounts.clearAddress(a)
        accounts.clearAddress(a)
        accounts.clearAddress(UUID())
        #expect(accounts.account(a)?.email == nil)
        #expect(accounts.account(a)?.customName == "Work")
        #expect(store.saves.count == 1)
    }

    @Test func removeSelectsTheFirstWhenTheSelectedGoes() {
        let (accounts, store, _) = make(last: b)
        #expect(accounts.remove(b))
        #expect(accounts.selectedID == a)
        #expect(store.lastSelection == a)
        #expect(store.saved.map(\.id) == [a, c])
        #expect(!accounts.remove(b))
        #expect(!accounts.remove(UUID()))
        #expect(store.saves.count == 1)
    }

    @Test func removeKeepsAnotherSelection() {
        let (accounts, store, _) = make(last: b)
        #expect(accounts.remove(c))
        #expect(accounts.selectedID == b)
        #expect(store.lastSelection == b)
    }

    @Test func removingTheLastSelectsNothing() {
        let (accounts, store, _) = make([a])
        store.lastSelection = a
        accounts.remove(a)
        #expect(accounts.selectedID == nil)
        #expect(store.lastSelection == nil)
        #expect(accounts.accounts.isEmpty)
    }

    @Test func removeStopsTheWait() async {
        let (accounts, _, clock) = make([])
        accounts.addSignedIn(a)
        #expect(await eventually { clock.sleeping == 1 })
        accounts.remove(a)
        #expect(accounts.awaitingAddress.isEmpty)
        #expect(await eventually { clock.sleeping == 0 })
        // Calls after removal change nothing.
        accounts.recordAddress("me@example.com", for: a)
        accounts.rename(a, to: "x")
        accounts.clearAddress(a)
        #expect(accounts.accounts.isEmpty)
        #expect(!accounts.select(a))
    }
}

@MainActor
struct PagesInteractorTests {
    private func make(limit: Int = 2) -> (PagesInteractor, FakePageFactory, MemoryPreferences) {
        let factory = FakePageFactory()
        let preferences = MemoryPreferences()
        return (PagesInteractor(factory: factory, preferences: preferences, limit: limit), factory, preferences)
    }

    private func counting(_ pages: PagesInteractor) -> (() -> Int, AnyCancellable) {
        var count = 0
        let subscription = pages.pagesChanged.sink { count += 1 }
        return ({ count }, subscription)
    }

    @Test func openPageLoadsTheInboxOnce() {
        let (pages, factory, _) = make()
        let (changes, subscription) = counting(pages)
        let page = pages.openPage(for: a)
        #expect(pages.openPage(for: a) === page)
        #expect(factory.made.count == 1)
        #expect((page as? FakePage)?.calls == [.load(GmailLinks.inbox)])
        #expect(pages.hasPage(a))
        #expect(pages.page(for: a) === page)
        #expect(pages.page(for: b) == nil)
        #expect(pages.pageIDs == [a])
        #expect(changes() == 1)
        _ = subscription
    }

    @Test func showClosesPagesPastTheLimit() {
        let (pages, factory, _) = make(limit: 2)
        let (changes, subscription) = counting(pages)
        #expect(pages.show(a).isEmpty)
        #expect(pages.show(b).isEmpty)
        #expect(pages.show(a).isEmpty)
        #expect(changes() == 2)
        #expect(pages.show(c) == [b])
        #expect(changes() == 4)
        #expect(factory.pages(for: b).first?.isTornDown == true)
        #expect(pages.pageIDs == [a, c])
        // Coming back makes a new page.
        #expect(pages.show(b) == [a])
        #expect(factory.pages(for: b).count == 2)
        _ = subscription
    }

    @Test func showClosesPagesOpenedWithoutASelection() {
        let (pages, factory, _) = make(limit: 1)
        pages.openPage(for: b)
        pages.openPage(for: c)
        let closed = pages.show(a)
        #expect(Set(closed) == [b, c])
        #expect(closed == closed.sorted { $0.uuidString < $1.uuidString })
        #expect(factory.made.filter(\.isTornDown).count == 2)
        #expect(pages.pageIDs == [a])
    }

    @Test(arguments: [0, -1, Int.min])
    func limitBelowOneKeepsTheSelectedPage(limit: Int) {
        let (pages, _, _) = make(limit: limit)
        pages.show(a)
        #expect(pages.show(b) == [a])
        #expect(pages.pageIDs == [b])
    }

    @Test func forgetClosesOnceAndFreesItsPlace() {
        let (pages, factory, _) = make(limit: 2)
        let (changes, subscription) = counting(pages)
        pages.show(a)
        pages.show(b)
        pages.updateMenu(for: a) { $0.apply(status: .active) }
        pages.forget(a)
        pages.forget(a)
        pages.forget(UUID())
        #expect(changes() == 3)
        #expect(factory.pages(for: a).first?.calls.filter { $0 == .tearDown }.count == 1)
        #expect(pages.menus[a] == nil)
        // a's place in the pool is free: c doesn't push b out.
        #expect(pages.show(c).isEmpty)
        _ = subscription
    }

    @Test func menusNeedAPageAndPublishChangesOnly() {
        let (pages, _, _) = make()
        let (changes, subscription) = counting(pages)
        var published = 0
        let menus = pages.$menus.dropFirst().sink { _ in published += 1 }
        pages.updateMenu(for: a) { $0.apply(status: .active) }
        #expect(pages.menus.isEmpty)
        #expect(published == 0)
        pages.openPage(for: a)
        pages.updateMenu(for: a) { _ in }
        #expect(published == 1)
        #expect(pages.menus[a] == GmailMenuSnapshot())
        pages.updateMenu(for: a) { _ in }
        pages.updateMenu(for: a) { $0.apply(status: .pending) }
        #expect(published == 1)
        pages.updateMenu(for: a) { $0.apply(status: .unavailable("no menu")) }
        #expect(published == 2)
        #expect(pages.menus[a]?.status == .unavailable("no menu"))
        // Menu updates aren't page changes.
        #expect(changes() == 1)
        _ = (subscription, menus)
    }

    @Test func gmailMenuSettingReachesOpenPagesAndThePreference() {
        let (pages, factory, preferences) = make()
        pages.setGmailMenuInSidebar(false)
        #expect(!preferences.gmailMenuInSidebar)
        pages.show(a)
        pages.show(b)
        pages.setGmailMenuInSidebar(true)
        #expect(preferences.gmailMenuInSidebar)
        #expect(factory.made.allSatisfy { $0.calls.last == .setGmailMenuInSidebar(true) })
    }
}

@MainActor
struct ThemeInteractorTests {
    private func make(_ themes: [UUID: Appearance] = [a: .dark, b: .light], selected: UUID? = a)
        -> (ThemeInteractor, MemoryThemeStore, FakeWindows)
    {
        let store = MemoryThemeStore(themes)
        let windows = FakeWindows()
        return (ThemeInteractor(store: store, windows: windows, selectedID: selected), store, windows)
    }

    @Test func opensInTheSelectedAccountsTheme() {
        #expect(make().0.appearance == .dark)
        #expect(make(selected: nil).0.appearance == nil)
        #expect(make(selected: c).0.appearance == nil)
        #expect(make([:]).0.appearance == nil)
    }

    @Test func selectionFollowsKnownThemesWithAFade() {
        let (theme, _, windows) = make()
        theme.selectionChanged(to: b)
        #expect(theme.appearance == .light)
        #expect(windows.fades == 1)
        // Unknown theme or no selection keeps the current one.
        theme.selectionChanged(to: c)
        theme.selectionChanged(to: nil)
        #expect(theme.appearance == .light)
        // Same theme: no fade.
        theme.selectionChanged(to: b)
        #expect(windows.fades == 1)
    }

    @Test func pageAppearanceIsSavedAndAppliedToTheSelected() {
        let (theme, store, windows) = make()
        theme.pageAppearance(.dark, for: a)
        #expect(store.saves == 0)
        #expect(windows.fades == 0)
        theme.pageAppearance(.light, for: a)
        #expect(store.saves == 1)
        #expect(store.themes[a] == .light)
        #expect(theme.appearance == .light)
        #expect(windows.fades == 1)
        // Another account's page doesn't touch the window.
        theme.pageAppearance(.dark, for: c)
        #expect(store.themes[c] == .dark)
        #expect(theme.appearance == .light)
        #expect(windows.fades == 1)
    }

    @Test func forgetSavesOnlyWhenKnown() {
        let (theme, store, _) = make()
        theme.forget(c)
        #expect(store.saves == 0)
        theme.forget(a)
        theme.forget(a)
        #expect(store.saves == 1)
        #expect(store.themes[a] == nil)
        // The window keeps its theme; a forgotten account no longer changes it.
        theme.selectionChanged(to: a)
        #expect(theme.appearance == .dark)
    }
}

@MainActor
struct PageLoadingTests {
    @Test func coverStaysForTheMinimum() async {
        let clock = FakeClock()
        let loading = PageLoading(clock: clock)
        loading.start()
        #expect(loading.isLoading)
        loading.finish()
        #expect(loading.isLoading)
        await clock.advance(by: PageLoading.minimumShown - 0.1)
        #expect(loading.isLoading)
        await clock.advance(by: 0.1)
        #expect(await eventually { !loading.isLoading })
        #expect(await eventually { clock.sleeping == 0 })
    }

    @Test func finishAfterTheMinimumIsImmediate() async {
        let clock = FakeClock()
        let loading = PageLoading(clock: clock)
        loading.start()
        await clock.advance(by: 5)
        loading.finish()
        #expect(!loading.isLoading)
        #expect(await eventually { clock.sleeping == 0 })
    }

    @Test(arguments: [-1, -Double.infinity, .nan, 0])
    func badDelaysCountAsZero(delay: Double) async {
        let clock = FakeClock()
        let loading = PageLoading(clock: clock)
        loading.start()
        await clock.advance(by: 2)
        loading.finish(after: delay)
        #expect(!loading.isLoading)
    }

    @Test(arguments: [21, 1e9, .infinity] as [Double])
    func noDelayOutlastsTheTimeout(delay: Double) async {
        let clock = FakeClock()
        let loading = PageLoading(clock: clock)
        loading.start()
        loading.finish(after: delay)
        await clock.advance(by: PageLoading.timeout - 0.5)
        #expect(loading.isLoading)
        await clock.advance(by: 0.5)
        #expect(await eventually { !loading.isLoading })
    }

    @Test func timesOutByItself() async {
        let clock = FakeClock()
        let loading = PageLoading(clock: clock)
        loading.start()
        await clock.advance(by: PageLoading.timeout - 1)
        #expect(loading.isLoading)
        await clock.advance(by: 1)
        #expect(await eventually { !loading.isLoading })
    }

    @Test func laterCallsReplaceEarlierOnes() async {
        let clock = FakeClock()
        let loading = PageLoading(clock: clock)
        loading.start()
        loading.finish(after: PageLoading.afterTitle)
        loading.finish(after: PageLoading.afterDrawn)
        await clock.advance(by: PageLoading.afterDrawn)
        #expect(await eventually { !loading.isLoading })
        #expect(await eventually { clock.sleeping == 0 })
        // Uncovered stays uncovered.
        loading.finish(after: 5)
        #expect(clock.sleeping == 0)
        #expect(!loading.isLoading)
    }

    /// The signs come in any order: a later, slower one doesn't hold the cover longer.
    @Test func theEarliestDueWins() async {
        let clock = FakeClock()
        let loading = PageLoading(clock: clock)
        loading.start()
        await clock.advance(by: 2)
        loading.finish(after: PageLoading.afterListDrawn)
        loading.finish(after: PageLoading.afterDrawn)
        loading.finish(after: PageLoading.afterTitle)
        await clock.advance(by: PageLoading.afterListDrawn)
        #expect(await eventually { !loading.isLoading })
        #expect(await eventually { clock.sleeping == 0 })
    }

    @Test func startAgainForgetsTheEarlierDue() async {
        let clock = FakeClock()
        let loading = PageLoading(clock: clock)
        loading.start()
        await clock.advance(by: 2)
        loading.finish(after: 0.5)
        loading.start()
        await clock.advance(by: 0.5)
        #expect(loading.isLoading)
        loading.finish(after: 1)
        await clock.advance(by: 1)
        #expect(await eventually { !loading.isLoading })
    }

    @Test func startAgainKeepsTheFirstShownTime() async {
        let clock = FakeClock()
        let loading = PageLoading(clock: clock)
        loading.start()
        await clock.advance(by: 0.5)
        loading.start()
        await clock.advance(by: 0.35)
        // 0.85 s since the first start: the minimum is over (0.35 s since the second).
        loading.finish()
        #expect(!loading.isLoading)
    }

    @Test func clockGoingBackwardsDoesNotStretchTheMinimum() async {
        let clock = FakeClock()
        let loading = PageLoading(clock: clock)
        loading.start()
        clock.set(clock.now.addingTimeInterval(-3600))
        loading.finish()
        #expect(loading.isLoading)
        await clock.advance(by: PageLoading.minimumShown)
        #expect(await eventually { !loading.isLoading })
    }

    @Test func aReleasedCoverIgnoresItsTimer() async {
        let clock = FakeClock()
        weak var released: PageLoading?
        do {
            let loading = PageLoading(clock: clock)
            released = loading
            loading.start()
        }
        #expect(released == nil)
        await clock.advance(by: PageLoading.timeout)
        #expect(await eventually { clock.sleeping == 0 })
    }
}
