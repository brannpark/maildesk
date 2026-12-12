import Foundation
import Testing

@testable import MailDeskDomain

private let a = UUID()
private let b = UUID()
private let c = UUID()

@MainActor
struct UnreadInteractorTests {
    private func world(_ ids: [UUID] = [a, b]) -> World {
        World(accounts: ids.map { Account(id: $0) })
    }

    private func title(_ count: Int, email: String? = "me@example.com") -> PageTitle {
        PageTitle(unread: count, hasCount: true, email: email)
    }

    private func feed(_ unread: Int, _ entries: [FeedSummary.Entry] = []) -> FeedSummary {
        FeedSummary(unread: unread, entries: entries)
    }

    private func entry(_ id: String, _ arrived: Date, sender: String = "Ann", subject: String = "Hi")
        -> FeedSummary.Entry
    {
        .init(id: id, arrived: arrived, sender: sender, subject: subject)
    }

    // MARK: Titles

    @Test func inboxTitleSetsCountBadgeAndAddress() {
        let world = world()
        world.unread.titleChanged(title(12), view: "inbox", for: a)
        #expect(world.unread.tally.count(for: a) == 12)
        #expect(world.badge.current == "12")
        #expect(world.accounts.account(a)?.email == "me@example.com")
        world.unread.titleChanged(title(3), view: "", for: b)
        #expect(world.badge.current == "15")
        // The same count again doesn't touch the badge.
        world.unread.titleChanged(title(3), view: "inbox", for: b)
        #expect(world.badge.labels.count == 2)
    }

    @Test func otherViewsAndLoadingTitlesKeepTheCount() {
        let world = world()
        world.unread.titleChanged(title(5), view: "inbox", for: a)
        world.unread.titleChanged(
            PageTitle(unread: 0, hasCount: false, email: "me@example.com"), view: "starred", for: a)
        world.unread.titleChanged(PageTitle(unread: 0, hasCount: false, email: nil), view: "inbox", for: a)
        world.unread.titleChanged(nil, view: "inbox", for: a)
        #expect(world.unread.tally.count(for: a) == 5)
    }

    @Test func titlesOfUnknownAccountsAreIgnored() {
        let world = world()
        world.unread.titleChanged(title(9), view: "inbox", for: c)
        #expect(world.unread.tally.values.isEmpty)
        #expect(world.badge.labels.isEmpty)
    }

    @Test func zeroUnreadClearsTheBadge() {
        let world = world()
        world.unread.titleChanged(title(2), view: "inbox", for: a)
        world.unread.titleChanged(
            PageTitle(unread: -4, hasCount: false, email: "me@example.com"), view: "inbox", for: a)
        #expect(world.badge.current == nil)
        #expect(world.unread.tally.count(for: a) == 0)
    }

    // MARK: Gmail's notifications

    @Test(arguments: [(nil, "Gmail"), ("", "Gmail"), ("  \n", "Gmail"), (" Ann ", "Ann")] as [(String?, String)])
    func gmailNotificationsArePosted(title: String?, expected: String) {
        let world = world()
        world.accounts.rename(a, to: "Work")
        world.unread.gmailNotification(title: title, body: nil, for: a)
        #expect(world.notices.posted == [MailNotice(title: expected, subtitle: "Work", body: "", accountID: a)])
    }

    @Test func gmailNotificationsOfUnknownAccountsAreDropped() {
        let world = world()
        world.unread.gmailNotification(title: "x", body: "y", for: c)
        #expect(world.notices.posted.isEmpty)
    }

    // MARK: Feed

    @Test func onlyAccountsWithoutAPageAreChecked() async {
        let world = world([a, b, c])
        world.pages.openPage(for: b)
        await world.unread.checkAccountsWithoutPage()
        #expect(world.feed.reads.map(\.position) == [1, 3])
        #expect(world.feed.reads.first?.cookies == signedInCookies(a))
        #expect(world.stores.cookieReads == [a, c])
    }

    @Test func unreadableFeedChangesNothing() async {
        let world = world()
        world.feed.answers[a.uuidString] = [nil]
        await world.unread.checkAccountsWithoutPage()
        #expect(world.unread.tally.values.isEmpty)
        #expect(world.badge.labels.isEmpty)
    }

    @Test func feedCountsReachTheBadgeAndNewMailIsNotified() async {
        let world = world()
        let now = world.clock.now
        world.accounts.rename(a, to: "Work")
        world.feed.answers[a.uuidString] = [
            feed(1, [entry("1", now)]),
            feed(2, [entry("2", now.addingTimeInterval(30)), entry("1", now)]),
        ]
        await world.unread.checkAccountsWithoutPage()
        // The first check is a baseline.
        #expect(world.unread.tally.count(for: a) == 1)
        #expect(world.badge.current == "1")
        #expect(world.notices.posted.isEmpty)
        await world.clock.advance(by: 60)
        await world.unread.checkAccountsWithoutPage()
        #expect(world.badge.current == "2")
        #expect(world.notices.posted == [MailNotice(title: "Ann", subtitle: "Work", body: "Hi", accountID: a)])
        #expect(world.log.notes == ["Account 1: 1 new in the feed"])
    }

    @Test func feedFollowsGmailsNotificationsOff() async {
        let world = world()
        world.reader.answers[a] = .off
        await world.setup.checkGmail([a])
        #expect(world.setup.gmailOff == [a])
        let now = world.clock.now
        world.feed.answers[a.uuidString] = [feed(0), feed(1, [entry("1", now.addingTimeInterval(10))])]
        await world.unread.checkAccountsWithoutPage()
        await world.clock.advance(by: 60)
        await world.unread.checkAccountsWithoutPage()
        #expect(world.notices.posted.isEmpty)
        #expect(world.unread.tally.count(for: a) == 1)
        #expect(world.log.notes.last == "Account 1: 1 new in the feed, Gmail's notifications off")
    }

    @Test func accountGoneDuringTheReadIsSkipped() async {
        let world = world([a])
        world.feed.answers[a.uuidString] = [feed(4)]
        world.feed.during = { world.accounts.remove(a) }
        await world.unread.checkAccountsWithoutPage()
        #expect(world.unread.tally.values.isEmpty)
    }

    @Test func pageOpenedDuringTheReadWins() async {
        let world = world([a])
        world.feed.answers[a.uuidString] = [feed(4)]
        world.feed.during = { world.pages.openPage(for: a) }
        await world.unread.checkAccountsWithoutPage()
        #expect(world.unread.tally.values.isEmpty)
    }

    @Test func pageClosedHandsOverToTheFeed() async {
        let world = world([a])
        world.unread.pageClosed(a)
        let later = world.clock.now.addingTimeInterval(5)
        world.feed.answers[a.uuidString] = [
            feed(7, [entry("new", later), entry("old", later.addingTimeInterval(-600))])
        ]
        await world.clock.advance(by: 10)
        await world.unread.checkAccountsWithoutPage()
        // Mail after the page closed is new right away; no count was known before.
        #expect(world.notices.posted.count == 1)
        #expect(world.notices.posted.first?.title == "Ann")
    }

    @Test func pageOpenedForgetsWhatTheFeedSaw() async {
        let world = world([a])
        let now = world.clock.now
        world.feed.answers[a.uuidString] = [feed(0), feed(1, [entry("1", now.addingTimeInterval(1))])]
        await world.unread.checkAccountsWithoutPage()
        world.unread.pageOpened(a)
        await world.clock.advance(by: 60)
        await world.unread.checkAccountsWithoutPage()
        // A baseline again: no notice.
        #expect(world.notices.posted.isEmpty)
    }

    @Test func forgetDropsTheCount() async {
        let world = world()
        world.unread.titleChanged(title(4), view: "inbox", for: a)
        world.unread.titleChanged(title(1), view: "inbox", for: b)
        world.unread.forget(a)
        #expect(world.unread.tally.values[a] == nil)
        #expect(world.badge.current == "1")
        world.unread.forget(a)
        world.unread.forget(c)
        #expect(world.badge.labels.count == 3)
    }

    // MARK: Polling

    @Test func pollingChecksAfterTheDelayAndThenEveryInterval() async {
        let world = world([a])
        world.unread.startPolling()
        #expect(await eventually { world.clock.sleeping == 1 })
        await world.clock.advance(by: UnreadInteractor.firstCheckDelay - 0.5)
        #expect(world.feed.reads.isEmpty)
        await world.clock.advance(by: 0.5)
        #expect(await eventually { world.feed.reads.count == 1 })
        await world.clock.advance(by: UnreadInteractor.checkInterval * 3)
        #expect(await eventually { world.feed.reads.count == 4 })
        world.unread.stopPolling()
        #expect(await eventually { world.clock.sleeping == 0 })
        await world.clock.advance(by: UnreadInteractor.checkInterval * 3)
        #expect(world.feed.reads.count == 4)
        // Stopping twice is fine.
        world.unread.stopPolling()
    }

    @Test func startingAgainKeepsOneLoop() async {
        let world = world([a])
        world.unread.startPolling()
        world.unread.startPolling()
        world.unread.startPolling()
        #expect(await eventually { world.clock.sleeping == 1 })
        await world.clock.advance(by: UnreadInteractor.firstCheckDelay)
        #expect(await eventually { world.feed.reads.count == 1 })
        await settle()
        #expect(world.feed.reads.count == 1)
        world.unread.stopPolling()
    }

    @Test func stoppingAsASleepEndsSkipsTheCheck() async {
        let world = world([a])
        world.unread.startPolling()
        #expect(await eventually { world.clock.sleeping == 1 })
        await world.clock.advance(by: UnreadInteractor.firstCheckDelay)
        #expect(await eventually { world.feed.reads.count == 1 })
        // Cancelled after its sleep is over but before the loop goes round again.
        world.clock.onWake = { world.unread.stopPolling() }
        await world.clock.advance(by: UnreadInteractor.checkInterval)
        world.clock.onWake = nil
        await settle()
        #expect(world.feed.reads.count == 1)
        #expect(world.clock.sleeping == 0)
    }

    @Test func stoppingDuringACheckEndsTheLoop() async {
        let world = world([a])
        world.feed.during = { world.unread.stopPolling() }
        world.unread.startPolling()
        #expect(await eventually { world.clock.sleeping == 1 })
        await world.clock.advance(by: UnreadInteractor.firstCheckDelay)
        #expect(await eventually { world.feed.reads.count == 1 })
        #expect(await eventually { world.clock.sleeping == 0 })
        await world.clock.advance(by: UnreadInteractor.checkInterval * 2)
        #expect(world.feed.reads.count == 1)
    }
}
