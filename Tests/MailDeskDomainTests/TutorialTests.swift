import Foundation
import Testing

@testable import MailDeskDomain

private let a = UUID()
private let b = UUID()

@MainActor
struct TutorialInteractorTests {
    @Test(arguments: [Tutorial.tour, .shortcuts])
    func eachGoesThroughItsStepsToTheEnd(_ kind: Tutorial) {
        let preferences = MemoryPreferences()
        let tutorial = TutorialInteractor(preferences: preferences)
        #expect(tutorial.startsByItself && tutorial.step == nil && tutorial.position == nil)
        tutorial.next()
        #expect(tutorial.step == nil)
        tutorial.start(kind)
        #expect(preferences.tutorialSeen && !tutorial.startsByItself)
        var seen: [TutorialStep] = []
        while let step = tutorial.step {
            seen.append(step)
            let count = TutorialStep.steps(of: kind).count
            #expect(tutorial.position?.index == seen.count && tutorial.position?.count == count)
            tutorial.next()
        }
        #expect(seen == TutorialStep.steps(of: kind))
        // Together they are every step, the tour first.
        #expect(TutorialStep.steps(of: .tour) + TutorialStep.steps(of: .shortcuts) == TutorialStep.allCases)
    }

    @Test func theTourStartsByDefault() {
        let tutorial = TutorialInteractor(preferences: MemoryPreferences())
        tutorial.start()
        #expect(tutorial.step == .welcome)
    }

    @Test func aStepWaitingForKeysGoesOnOnlyWithThem() {
        let tutorial = TutorialInteractor(preferences: MemoryPreferences())
        tutorial.start(.shortcuts)
        tutorial.next()
        #expect(tutorial.step == .selectByNumber)
        tutorial.handle(.searched)
        #expect(tutorial.step == .selectByNumber && tutorial.pressed.isEmpty)
        tutorial.handle(.selectedByNumber)
        #expect(tutorial.step == .folderByKeyboard && tutorial.pressed.isEmpty)
        // Nothing waits once it is over.
        tutorial.skip()
        tutorial.handle(.openedInboxByKeyboard)
        #expect(tutorial.step == nil && tutorial.pressed.isEmpty)
    }

    @Test func aStepOfSeveralKeysTicksEachOffInAnyOrder() {
        let tutorial = TutorialInteractor(preferences: MemoryPreferences())
        tutorial.start(.shortcuts)
        tutorial.next()
        tutorial.next()
        #expect(tutorial.step == .folderByKeyboard)
        tutorial.handle(.movedUpFolders)
        tutorial.handle(.movedUpFolders)
        tutorial.handle(.movedDownMail)
        #expect(tutorial.step == .folderByKeyboard && tutorial.pressed == [.movedUpFolders])
        tutorial.handle(.openedInboxByKeyboard)
        #expect(tutorial.pressed == [.movedUpFolders, .openedInboxByKeyboard])
        tutorial.handle(.movedDownFolders)
        // The next step starts with none pressed.
        #expect(tutorial.step == .backToFolders && tutorial.pressed.isEmpty)
        // The account's number again: back to the folders, then ⌘L.
        tutorial.handle(.selectedByNumber)
        #expect(tutorial.step == .toMailList)
        // Skipped part-way, the next starts afresh too.
        tutorial.next()
        tutorial.handle(.movedDownMail)
        #expect(tutorial.pressed == [.movedDownMail])
        tutorial.next()
        #expect(tutorial.step == .tickOne && tutorial.pressed.isEmpty)
    }

    @Test func theTourExplainsAndTheShortcutsWait() {
        let tour: [TutorialStep] = [.accounts, .folders, .addAccount, .history, .readingPane, .gmailSettings, .compose]
        #expect(TutorialStep.allCases.filter(\.isTour) == tour)
        #expect(TutorialStep.steps(of: .tour) == [.welcome] + tour + [.finish])
        let waits: [TutorialStep: [TutorialEvent]] = [
            .selectByNumber: [.selectedByNumber], .backToFolders: [.selectedByNumber],
            .folderByKeyboard: [.movedDownFolders, .movedUpFolders, .openedInboxByKeyboard],
            .toMailList: [.movedToMailList], .moveRows: [.movedDownMail, .movedUpMail],
            .tickOne: [.tickedConversation], .tickRun: [.tickedDown, .tickedUp],
            .readUnread: [.markedReadOrUnread], .selectAll: [.selectedAllMail],
            .clearSelection: [.clearedSelection], .openConversation: [.openedConversation],
            .scrollConversation: [.scrolledDown, .scrolledUp], .search: [.searched],
            .turnPage: [.turnedOlder, .turnedNewer],
        ]
        for step in TutorialStep.allCases { #expect(step.awaits == waits[step] ?? []) }
    }

    @Test(arguments: PageAction.allCases, [false, true])
    func whatThePageDidIsAnEventForSomeActions(action: PageAction, backward: Bool) {
        let expected: TutorialEvent? =
            switch action {
            case .moveRow: backward ? .movedUpMail : .movedDownMail
            case .openRow: .openedConversation
            case .scrollPane: backward ? .scrolledUp : .scrolledDown
            case .toggleRow: .tickedConversation
            case .tickRange: backward ? .tickedUp : .tickedDown
            case .selectAll: .selectedAllMail
            case .clearSelection: .clearedSelection
            case .toggleRead: .markedReadOrUnread
            case .turnPage: backward ? .turnedNewer : .turnedOlder
            default: nil
            }
        #expect(TutorialEvent(done: action, backward: backward) == expected)
        if !backward { #expect(TutorialEvent(done: action) == expected) }
    }
}

@MainActor
struct TutorialStartTests {
    private func world(_ ids: [UUID] = []) -> World {
        World(accounts: ids.map { Account(id: $0) }, confirmed: Set(ids), tutorialSeen: false)
    }

    private func finish(_ world: World) async {
        for task in world.coordinator.tasks { await task.value }
    }

    @Test func aLaunchWithAccountsStartsItOnceAndAlertsWaitForIt() async {
        let world = world([a])
        world.notices.blocks = true
        world.coordinator.start()
        world.unread.stopPolling()
        #expect(world.coordinator.tutorial.isDue)
        #expect(await eventually { world.clock.requested.contains(TutorialInteractor.startDelay) })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(world.notices.authorizationRequests == 0 && world.dialogs.systemReminders == 0)
        await world.clock.advance(by: TutorialInteractor.startDelay)
        #expect(await eventually { world.coordinator.tutorial.step == .welcome })
        #expect(!world.coordinator.tutorial.isDue && world.dialogs.systemReminders == 0)
        world.coordinator.tutorial.skip()
        #expect(await eventually { world.dialogs.systemReminders == 1 })
        world.coordinator.tasks.last?.cancel()
        await finish(world)
    }

    @Test func gmailsReminderWaitsForATutorialShownMeanwhile() async {
        let world = World(accounts: [Account(id: a, customName: "Work")])
        world.reader.answers = [a: .off]
        world.coordinator.start()
        world.unread.stopPolling()
        #expect(await eventually { world.clock.requested.contains(AppCoordinator.setupCheckDelay) })
        world.coordinator.tutorial.start()
        await world.clock.advance(by: AppCoordinator.setupCheckDelay)
        #expect(await eventually { world.reader.reads == [a] })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(world.dialogs.gmailReminders.isEmpty)
        world.coordinator.tutorial.skip()
        await finish(world)
        #expect(world.dialogs.gmailReminders == [["Work"]])
    }

    @Test func cancelledWhileWaitingForTheTutorialNoAlert() async {
        let early = world([a])
        early.notices.blocks = true
        early.coordinator.start()
        early.unread.stopPolling()
        for task in early.coordinator.tasks { task.cancel() }
        await finish(early)
        #expect(early.notices.authorizationRequests == 0 && early.coordinator.tutorial.step == nil)
        #expect(!early.coordinator.tutorial.isDue)

        let late = World(accounts: [Account(id: a)])
        late.reader.answers = [a: .off]
        late.coordinator.start()
        late.unread.stopPolling()
        #expect(await eventually { late.clock.requested.contains(AppCoordinator.setupCheckDelay) })
        late.coordinator.tutorial.start()
        await late.clock.advance(by: AppCoordinator.setupCheckDelay)
        #expect(await eventually { late.reader.reads == [a] })
        late.coordinator.tasks.last?.cancel()
        await finish(late)
        #expect(late.dialogs.gmailReminders.isEmpty)
    }

    @Test func aLaunchWithoutAccountsWaitsForTheFirst() async {
        let world = world()
        world.coordinator.start()
        world.unread.stopPolling()
        #expect(!world.coordinator.tutorial.isDue)
        world.coordinator.tasks.last?.cancel()
        await finish(world)
    }

    @Test func theFirstAccountStartsItAMomentLater() async {
        let world = world()
        world.coordinator.signInCompleted(a)
        #expect(world.coordinator.tutorial.step == nil)
        await world.clock.advance(by: TutorialInteractor.startDelay)
        for task in world.coordinator.tasks { await task.value }
        #expect(world.coordinator.tutorial.step == .welcome)
        #expect(world.preferences.tutorialSeen)
    }

    @Test func anotherAccountDoesnt() async {
        let world = world([a])
        world.coordinator.signInCompleted(b)
        #expect(world.coordinator.tasks.isEmpty)
    }

    @Test func onceSeenItDoesntStartByItself() async {
        let world = world()
        world.preferences.tutorialSeen = true
        world.coordinator.signInCompleted(a)
        #expect(world.coordinator.tasks.isEmpty)
    }

    @Test func theAccountGoneMeanwhileOrTheTutorialSeenItDoesnt() async {
        let gone = world()
        gone.coordinator.signInCompleted(a)
        _ = gone.accounts.remove(a)
        await gone.clock.advance(by: TutorialInteractor.startDelay)
        for task in gone.coordinator.tasks { await task.value }
        #expect(gone.coordinator.tutorial.step == nil)

        let seen = world()
        seen.coordinator.signInCompleted(a)
        seen.coordinator.tutorial.start()
        seen.coordinator.tutorial.skip()
        await seen.clock.advance(by: TutorialInteractor.startDelay)
        for task in seen.coordinator.tasks { await task.value }
        #expect(seen.coordinator.tutorial.step == nil)
    }
}
