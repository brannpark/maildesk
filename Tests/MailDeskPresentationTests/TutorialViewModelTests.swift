import Foundation
import MailDeskDomain
import Testing

@testable import MailDeskPresentation

private let a = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
private let b = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!

@MainActor
struct TutorialViewModelTests {
    @Test func everyStepHasItsWords() {
        for step in TutorialStep.allCases {
            let text = TutorialViewModel.text[step]
            #expect(text != nil && !(text?.title.isEmpty ?? true) && !(text?.message.isEmpty ?? true))
            // Keys for the steps that wait for them, one a thing waited for, so each chip ticks
            // off its own.
            #expect((text?.keys?.count ?? 0) == step.awaits.count)
        }
    }

    @Test func tipsBesideControlsAndCardsOverThePage() {
        let world = World()
        let model = TutorialViewModel(coordinator: world.coordinator)
        #expect(!model.returnPressed())
        #expect(
            !model.showsCard && model.title.isEmpty && model.message.isEmpty && model.keys == nil
                && model.keyChips.isEmpty && !model.waitsForKeys && model.progress.isEmpty)
        world.coordinator.tutorial.start()
        #expect(model.showsCard && model.title == "Welcome to MailDesk" && model.nextTitle == "Start")
        #expect(model.message.hasPrefix("A quick look") && !model.isLast && !model.offersShortcuts)
        #expect(model.progress == "1 of \(TutorialStep.steps(of: .tour).count)")
        // Return is the blue button on every step that doesn't wait for keys: the welcome too.
        #expect(model.returnGoesOn && model.returnPressed())
        #expect(model.step == .accounts && model.shows(.accounts) && !model.shows(.folders) && !model.showsCard)
        #expect(model.nextTitle == "Next")
        #expect(model.returnPressed())
        #expect(model.step == .folders)
        while model.step != .finish { model.next() }
        // The tour's end offers the shortcuts.
        #expect(model.nextTitle == "Done" && model.isLast && model.offersShortcuts && !model.waitsForKeys)
        model.tryShortcuts()
        #expect(model.step == .shortcuts && model.nextTitle == "Start" && model.showsCard)
        #expect(model.progress == "1 of \(TutorialStep.steps(of: .shortcuts).count)")
        #expect(model.returnPressed())
        #expect(model.showsCard && model.waitsForKeys && model.keys == "⌘1" && model.nextTitle == "Skip Step")
        #expect(model.keyChips == [.init(label: "⌘1", pressed: false)])
        // A step waiting for keys leaves Return to them.
        #expect(!model.returnGoesOn && !model.returnPressed() && model.step == .selectByNumber)
        while model.step != .shortcutsDone { model.next() }
        #expect(model.nextTitle == "Done" && model.isLast && !model.offersShortcuts)
        model.skipTutorial()
        #expect(model.step == nil && !model.showsCard)
    }
}

@MainActor
struct TutorialEventTests {
    private func practising(_ step: TutorialStep, _ world: World) {
        world.coordinator.tutorial.start(step.tutorial)
        while world.coordinator.tutorial.step != step { world.coordinator.tutorial.next() }
    }

    /// Laid out for a single account: its own number goes to the folders.
    @Test func shortcutsTakeTheTutorialOn() throws {
        let world = World(accounts: [Account(id: a), Account(id: b)], lastSelection: a)
        let window = MainWindowViewModel(coordinator: world.coordinator)
        let sidebar = SidebarViewModel(coordinator: world.coordinator)
        _ = try #require(world.showSelected())
        world.menuActive(a)
        practising(.selectByNumber, world)
        window.select(index: 9)
        #expect(world.coordinator.tutorial.step == .selectByNumber)
        // Switching accounts isn't it: the keyboard goes to the mail, not the folders.
        window.select(index: 1)
        #expect(world.coordinator.tutorial.step == .selectByNumber)
        window.select(index: 0)
        #expect(world.coordinator.tutorial.step == .selectByNumber)
        window.select(index: 0)
        #expect(world.coordinator.tutorial.step == .folderByKeyboard)
        // Only the Inbox: the next steps need mail, and another folder may have none.
        sidebar.openFromKeyboard(.mailbox(a, "#sent"))
        sidebar.openFromKeyboard(.account(a))
        #expect(world.coordinator.tutorial.step == .folderByKeyboard)
        let model = TutorialViewModel(coordinator: world.coordinator)
        let chips = { model.keyChips.map { "\($0.label)\($0.pressed ? "✓" : "")" } }
        #expect(chips() == ["J", "K", "(Inbox) Return"])
        sidebar.movedFromKeyboard(down: true)
        #expect(chips() == ["J✓", "K", "(Inbox) Return"])
        sidebar.openFromKeyboard(.mailbox(a, "#inbox"))
        #expect(chips() == ["J✓", "K", "(Inbox) Return✓"] && world.coordinator.tutorial.step == .folderByKeyboard)
        sidebar.movedFromKeyboard(down: false)
        // Return took the keyboard to the mail: ⌘1 again brings it back, for ⌘L to try.
        #expect(world.coordinator.tutorial.step == .backToFolders && model.keyChips.map(\.label) == ["⌘1"])
        window.select(index: 0)
        #expect(world.coordinator.tutorial.step == .toMailList)
        window.focusMailList()
        #expect(world.coordinator.tutorial.step == .moveRows)
        // Read and unread comes after the ticks it acts on, and waits for ⇧⌘U too.
        practising(.tickRun, world)
        world.coordinator.tutorial.handle(.tickedDown)
        world.coordinator.tutorial.handle(.tickedUp)
        #expect(world.coordinator.tutorial.step == .readUnread && model.waitsForKeys)
        practising(.search, world)
        window.focusSearch()
        // Pages wait for both ways (a list of one page skips the step).
        #expect(world.coordinator.tutorial.step == .turnPage && model.nextTitle == "Skip Step")
        #expect(model.keyChips.map(\.id) == ["⌥⌘→", "⌥⌘←"] && model.keyChips.allSatisfy { !$0.pressed })
    }

    @Test func searchWithoutAPageIsNoStep() {
        let world = World(accounts: [Account(id: a)], lastSelection: a)
        let window = MainWindowViewModel(coordinator: world.coordinator)
        practising(.search, world)
        window.focusSearch()
        #expect(world.coordinator.tutorial.step == .search)
    }

    @Test func theHelpMenuShowsEitherWithAnAccount() {
        let none = World()
        MainWindowViewModel(coordinator: none.coordinator).showTutorial(.tour)
        #expect(none.coordinator.tutorial.step == nil)
        let one = World(accounts: [Account(id: a)])
        let window = MainWindowViewModel(coordinator: one.coordinator)
        window.showTutorial(.tour)
        #expect(one.coordinator.tutorial.step == .welcome)
        window.showTutorial(.shortcuts)
        #expect(one.coordinator.tutorial.step == .shortcuts)
    }
}
