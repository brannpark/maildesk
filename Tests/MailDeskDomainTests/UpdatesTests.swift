import Foundation
import Testing

@testable import MailDeskDomain

private let a = UUID()

struct AppVersionTests {
    @Test(arguments: [
        ("0.9.4", [0, 9, 4]), ("v1.0", [1, 0]), ("V2", [2]), (" 1.2.3.4 ", [1, 2, 3, 4]),
        ("010.2", [10, 2]),
    ])
    func versionsAreRead(text: String, parts: [Int]) {
        #expect(AppVersion(text)?.parts == parts)
    }

    @Test(arguments: [
        "", "v", "1.", ".1", "1..2", "1.2.3.4.5", "1.0-beta", "1.0 beta", "-1.0", "+1", "1.a",
        "1234567.0", "١.٢", "MailDesk 1.0", "v1.0\n<script>", "1.0.0.0.0",
    ])
    func whatIsntAVersionIsRejected(text: String) {
        #expect(AppVersion(text) == nil)
    }

    @Test func versionsCompareByTheirNumbers() throws {
        let v = { (text: String) throws -> AppVersion in try #require(AppVersion(text)) }
        #expect(try v("0.9.4") < v("0.9.10"))
        #expect(try v("0.9.10") < v("1.0"))
        #expect(try v("1.0") == v("1.0.0"))
        #expect(try !(v("1.0.0") < v("1")))
        #expect(try v("1.0.1") > v("1.0"))
        #expect(try v("v01.2").description == "1.2")
    }
}

@MainActor
final class FakeUpdateSource: UpdateSource {
    var latest: AppVersion?
    private(set) var asked = 0
    init(_ latest: String?) { self.latest = latest.flatMap(AppVersion.init) }
    func latestVersion() async -> AppVersion? {
        asked += 1
        return latest
    }
}

@MainActor
struct UpdatesInteractorTests {
    private struct Setup {
        let world: World
        let source: FakeUpdateSource
        let updates: UpdatesInteractor
    }

    private func make(accounts: [UUID] = [a], latest: String? = "1.0", current: String = "0.9.4") -> Setup {
        let world = World(accounts: accounts.map { Account(id: $0) }, confirmed: Set(accounts))
        let source = FakeUpdateSource(latest)
        let updates = UpdatesInteractor(
            source: source, preferences: world.preferences, dialogs: world.dialogs, links: world.links,
            accounts: world.accounts, tutorial: world.coordinator.tutorial, clock: world.clock, log: world.log,
            currentVersion: current)
        return Setup(world: world, source: source, updates: updates)
    }

    private func stop(_ setup: Setup) async {
        setup.updates.task?.cancel()
        await setup.updates.task?.value
    }

    @Test func itAsksOnceAMinuteAfterAnAccountThenChecksDaily() async {
        let setup = make()
        setup.updates.start()
        setup.updates.start()
        #expect(await eventually { setup.world.clock.requested == [UpdatesInteractor.firstDelay] })
        #expect(setup.world.dialogs.updateQuestions == 0)
        await setup.world.clock.advance(by: UpdatesInteractor.firstDelay)
        #expect(await eventually { setup.world.dialogs.announced.count == 1 })
        #expect(setup.world.dialogs.updateQuestions == 1)
        #expect(setup.world.preferences.askedAboutUpdates && setup.world.preferences.checkForUpdates)
        #expect(setup.world.dialogs.announced.first?.version == "1.0")
        #expect(setup.world.dialogs.announced.first?.current == "0.9.4")
        #expect(setup.world.links.browser.isEmpty)
        // A day later: told again ("Later" was the answer), not asked again.
        await setup.world.clock.advance(by: UpdatesInteractor.interval)
        #expect(await eventually { setup.world.dialogs.announced.count == 2 })
        #expect(setup.world.dialogs.updateQuestions == 1)
        await stop(setup)
    }

    @Test func declinedItNeverAsksGitHub() async {
        let setup = make()
        setup.world.dialogs.updateAnswer = false
        setup.updates.start()
        #expect(await eventually { setup.world.clock.sleeping == 1 })
        await setup.world.clock.advance(by: UpdatesInteractor.firstDelay)
        #expect(await eventually { setup.world.preferences.askedAboutUpdates })
        await setup.world.clock.advance(by: UpdatesInteractor.interval * 3)
        #expect(setup.source.asked == 0 && !setup.world.preferences.checkForUpdates)
        // Turned on in Settings later: the next round checks.
        setup.world.preferences.checkForUpdates = true
        await setup.world.clock.advance(by: UpdatesInteractor.interval)
        #expect(await eventually { setup.source.asked == 1 })
        await stop(setup)
    }

    @Test func itWaitsForTheFirstAccountAndTheTutorial() async {
        let setup = make(accounts: [])
        setup.updates.start()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(setup.world.clock.requested.isEmpty)
        setup.world.coordinator.signInCompleted(a)
        #expect(await eventually { setup.world.clock.requested.contains(UpdatesInteractor.firstDelay) })
        setup.world.coordinator.tutorial.start()
        await setup.world.clock.advance(by: UpdatesInteractor.firstDelay)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(setup.world.dialogs.updateQuestions == 0)
        setup.world.coordinator.tutorial.skip()
        #expect(await eventually { setup.world.dialogs.updateQuestions == 1 })
        await stop(setup)
        for task in setup.world.coordinator.tasks { task.cancel() }
    }

    @Test func cancelledBeforeOrDuringTheWaitItDoesNothing() async {
        let early = make(accounts: [])
        early.updates.start()
        await stop(early)
        let later = make()
        later.updates.start()
        #expect(await eventually { later.world.clock.sleeping == 1 })
        await stop(later)
        let tutorial = make()
        tutorial.world.coordinator.tutorial.start()
        tutorial.updates.start()
        #expect(await eventually { tutorial.world.clock.sleeping == 1 })
        await tutorial.world.clock.advance(by: UpdatesInteractor.firstDelay)
        try? await Task.sleep(for: .milliseconds(20))
        await stop(tutorial)
        for setup in [early, later, tutorial] { #expect(setup.world.dialogs.updateQuestions == 0) }
    }

    @Test func downloadOpensTheReleasePageAndSkipIsRemembered() async {
        let setup = make()
        setup.world.preferences.askedAboutUpdates = true
        setup.world.preferences.checkForUpdates = true
        setup.world.dialogs.announceAnswer = (download: true, skip: true)
        setup.updates.start()
        #expect(await eventually { setup.world.clock.sleeping == 1 })
        await setup.world.clock.advance(by: UpdatesInteractor.firstDelay)
        #expect(await eventually { setup.world.dialogs.announced.count == 1 })
        #expect(setup.world.dialogs.updateQuestions == 0)
        #expect(setup.world.links.browser.map(\.url) == [UpdatesInteractor.downloadPage])
        #expect(setup.world.preferences.skippedUpdate == "1.0")
        // The skipped version isn't told again by itself; a newer one is.
        await setup.world.clock.advance(by: UpdatesInteractor.interval)
        #expect(await eventually { setup.source.asked == 2 })
        #expect(setup.world.dialogs.announced.count == 1)
        setup.source.latest = AppVersion("1.1")
        await setup.world.clock.advance(by: UpdatesInteractor.interval)
        #expect(await eventually { setup.world.dialogs.announced.count == 2 })
        await stop(setup)
    }

    @Test func checkingByHandSaysWhatItFound() async {
        let newer = make()
        newer.world.preferences.skippedUpdate = "1.0"
        await newer.updates.checkNow()
        #expect(newer.world.dialogs.announced.map(\.version) == ["1.0"])

        let same = make(latest: "0.9.4")
        await same.updates.checkNow()
        #expect(same.world.dialogs.upToDate == ["0.9.4"] && same.world.dialogs.announced.isEmpty)

        let older = make(latest: "0.9")
        await older.updates.checkNow()
        #expect(older.world.dialogs.upToDate == ["0.9.4"])

        let offline = make(latest: nil)
        await offline.updates.checkNow()
        #expect(offline.world.dialogs.checkFailures == 1)
        #expect(offline.world.log.notes.contains("Update check: no answer"))
    }

    @Test func quietChecksSayNothingWhenThereIsNothingNew() async {
        for latest in [nil, "0.9.4"] as [String?] {
            let setup = make(latest: latest)
            setup.world.preferences.askedAboutUpdates = true
            setup.world.preferences.checkForUpdates = true
            setup.updates.start()
            #expect(await eventually { setup.world.clock.sleeping == 1 })
            await setup.world.clock.advance(by: UpdatesInteractor.firstDelay)
            #expect(await eventually { setup.source.asked == 1 })
            #expect(setup.world.dialogs.upToDate.isEmpty && setup.world.dialogs.checkFailures == 0)
            await stop(setup)
        }
    }

    @Test func aBuildWithoutAVersionNeverChecks() async {
        let setup = make(current: "unknown")
        await setup.updates.checkNow()
        #expect(setup.source.asked == 0 && setup.world.dialogs.checkFailures == 0)
    }
}
