import Foundation
import Testing
@testable import MailDeskDomain

private let a = UUID()
private let b = UUID()
private let c = UUID()

@MainActor
struct IdlePagesTests {
    @Test(arguments: [
        ("#inbox", true), ("", true), ("#label/Settings", true), ("#search/compose", true),
        ("#settings/general", false), ("#settings", false), ("#SETTINGS/inbox", false),
        ("#inbox?compose=new", false), ("#sent?Compose=CllgC", false),
    ])
    func whatMayBeReleased(view: String, may: Bool) {
        #expect(IdlePages.mayRelease(view: view) == may)
    }

    // MARK: PagesInteractor

    @Test func releaseClosesButKeepsTheOrder() {
        let factory = FakePageFactory()
        let pages = PagesInteractor(factory: factory, preferences: MemoryPreferences(), limit: 2)
        #expect(!pages.release(a))
        pages.show(a)
        pages.show(b)
        pages.updateMenu(for: a) { $0.apply(items: [], current: "#sent", language: nil) }
        #expect(pages.release(a))
        #expect(pages.pageIDs == [b])
        #expect(pages.menus[a] == nil)
        #expect(factory.pages(for: a).first?.isTornDown == true)
        // Selected again, a gets a new page; b, still among the recent two, keeps its own.
        pages.show(a)
        #expect(factory.pages(for: a).count == 2)
        #expect(pages.pageIDs == [a, b])
    }

    @Test func busyPagesStay() {
        let factory = FakePageFactory()
        let pages = PagesInteractor(factory: factory, preferences: MemoryPreferences())
        pages.show(a)
        pages.updateMenu(for: a) { $0.apply(items: [], current: "#settings/general", language: nil) }
        #expect(!pages.release(a))
        #expect(pages.hasPage(a))
    }

    // MARK: AppCoordinator

    private func world(_ ids: [UUID] = [a, b, c], last: UUID? = a) -> World {
        World(accounts: ids.map { Account(id: $0, customName: "Name") }, lastSelection: last, confirmed: Set(ids))
    }

    private func stop(_ world: World) async {
        world.unread.stopPolling()
        world.coordinator.tasks.last?.cancel()
        for task in world.coordinator.tasks { await task.value }
    }

    @Test func pagesOutOfSightCloseAfterAWhile() async {
        let world = world()
        world.coordinator.start()
        world.accounts.select(b)
        await world.clock.advance(by: IdlePages.releaseAfter - 1)
        #expect(world.pages.pageIDs == [a, b])
        await world.clock.advance(by: 1)
        #expect(await eventually { world.pages.pageIDs == [b] })
        #expect(world.factory.pages(for: a).first?.isTornDown == true)
        #expect(world.pageLog.notes == ["Account 1: page closed, out of sight for 10 min; 1 open"])
        // The page on screen never closes by itself.
        await world.clock.advance(by: IdlePages.releaseAfter * 3)
        #expect(world.pages.pageIDs == [b])
        await stop(world)
    }

    @Test func comingBackInTimeKeepsThePage() async {
        let world = world()
        world.coordinator.start()
        world.accounts.select(b)
        await world.clock.advance(by: IdlePages.releaseAfter - 1)
        world.accounts.select(a)
        await world.clock.advance(by: 1)
        #expect(world.pages.pageIDs == [a, b])
        #expect(world.factory.pages(for: a).count == 1)
        // b is out of sight now, counted from when it left.
        await world.clock.advance(by: IdlePages.releaseAfter - 1)
        #expect(await eventually { world.pages.pageIDs == [a] })
        await stop(world)
    }

    @Test func aBusyPageWaitsAnotherRound() async {
        let world = world()
        world.coordinator.start()
        world.coordinator.menuChanged(for: a) { $0.apply(items: [], current: "#inbox?compose=new", language: nil) }
        world.accounts.select(b)
        await world.clock.advance(by: IdlePages.releaseAfter)
        #expect(world.pages.hasPage(a))
        world.coordinator.menuChanged(for: a) { $0.apply(items: [], current: "#inbox", language: nil) }
        await world.clock.advance(by: IdlePages.releaseAfter)
        #expect(await eventually { !world.pages.hasPage(a) })
        await stop(world)
    }

    @Test func aReleasedAccountComesBackLoaded() async {
        let world = world()
        world.coordinator.start()
        world.accounts.select(b)
        await world.clock.advance(by: IdlePages.releaseAfter)
        #expect(await eventually { !world.pages.hasPage(a) })
        world.accounts.select(a)
        #expect(world.factory.pages(for: a).count == 2)
        #expect(world.fakePage(a)?.calls == [.load(GmailLinks.inbox)])
        await stop(world)
    }

    @Test func lowMemoryClosesAllButTheShownPage() async {
        let world = world()
        world.coordinator.start()
        world.accounts.select(b)
        world.accounts.select(c)
        world.coordinator.menuChanged(for: b) { $0.apply(items: [], current: "#settings/inbox", language: nil) }
        world.coordinator.memoryIsLow()
        #expect(world.pages.pageIDs == [b, c])
        #expect(world.pageLog.notes == ["Account 1: page closed, memory is low; 2 open"])
        // Its countdown ended with it; b's goes on.
        await world.clock.advance(by: IdlePages.releaseAfter)
        #expect(world.pages.pageIDs == [b, c])
        await stop(world)
    }

    @Test func removingAnAccountStopsItsCountdown() async {
        let world = world()
        world.coordinator.start()
        world.accounts.select(b)
        world.coordinator.remove(a)
        await world.clock.advance(by: IdlePages.releaseAfter)
        #expect(world.pageLog.notes.isEmpty)
        #expect(world.pages.pageIDs == [b])
        await stop(world)
    }

    @Test func aCountdownOutlivingTheCoordinatorEndsQuietly() async {
        let world = world()
        weak var released: AppCoordinator?
        do {
            let coordinator = AppCoordinator(accounts: world.accounts, pages: world.pages, unread: world.unread,
                                             theme: world.theme, setup: world.setup, stores: world.stores,
                                             windows: world.windows, dialogs: world.dialogs, links: world.links,
                                             preferences: world.preferences, clock: world.clock, log: world.pageLog)
            released = coordinator
            coordinator.start()
            world.unread.stopPolling()
            world.accounts.select(b)
            coordinator.tasks.last?.cancel()
            for task in coordinator.tasks { await task.value }
        }
        #expect(released == nil)
        await world.clock.advance(by: IdlePages.releaseAfter)
        #expect(world.pageLog.notes.isEmpty)
        #expect(world.pages.pageIDs == [a, b])
    }
}
