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
            #expect((text?.keys != nil) == (step.awaits != nil || step == .readUnread))
        }
    }

    @Test func tipsBesideControlsAndCardsOverThePage() {
        let world = World()
        let model = TutorialViewModel(coordinator: world.coordinator)
        #expect(!model.returnPressed())
        #expect(
            !model.showsCard && model.title.isEmpty && model.message.isEmpty && model.keys == nil
                && model.progress.isEmpty)
        world.coordinator.tutorial.start()
        #expect(model.showsCard && model.title == "Welcome to MailDesk" && model.nextTitle == "Start")
        #expect(model.message.hasPrefix("A quick look"))
        #expect(model.progress == "1 of \(TutorialStep.allCases.count)")
        model.next()
        #expect(model.step == .accounts && model.shows(.accounts) && !model.shows(.folders) && !model.showsCard)
        #expect(model.nextTitle == "Next")
        // Return is Next during the tour only.
        #expect(model.returnPressed())
        #expect(model.step == .folders)
        while model.step != .selectByNumber { model.next() }
        #expect(model.showsCard && model.waitsForKeys && model.keys == "⌘1" && model.nextTitle == "Skip Step")
        #expect(!model.returnPressed() && model.step == .selectByNumber)
        while model.step != .finish { model.next() }
        #expect(model.nextTitle == "Done" && !model.waitsForKeys)
        model.skipTutorial()
        #expect(model.step == nil && !model.showsCard)
    }
}

@MainActor
struct TutorialEventTests {
    private func practising(_ step: TutorialStep, _ world: World) {
        world.coordinator.tutorial.start()
        while world.coordinator.tutorial.step != step { world.coordinator.tutorial.next() }
    }

    @Test func shortcutsTakeTheTutorialOn() throws {
        let world = World(accounts: [Account(id: a), Account(id: b)], lastSelection: a)
        let window = MainWindowViewModel(coordinator: world.coordinator)
        let sidebar = SidebarViewModel(coordinator: world.coordinator)
        _ = try #require(world.showSelected())
        practising(.selectByNumber, world)
        window.select(index: 9)
        #expect(world.coordinator.tutorial.step == .selectByNumber)
        window.select(index: 0)
        #expect(world.coordinator.tutorial.step == .folderByKeyboard)
        sidebar.openFromKeyboard(.account(a))
        #expect(world.coordinator.tutorial.step == .toMailList)
        sidebar.focusPage()
        #expect(world.coordinator.tutorial.step == .selectAll)
        practising(.search, world)
        window.focusSearch()
        #expect(world.coordinator.tutorial.step == .readUnread)
    }

    @Test func searchWithoutAPageIsNoStep() {
        let world = World(accounts: [Account(id: a)], lastSelection: a)
        let window = MainWindowViewModel(coordinator: world.coordinator)
        practising(.search, world)
        window.focusSearch()
        #expect(world.coordinator.tutorial.step == .search)
    }

    @Test func turningAPageTakesItOnOnlyWhenThereIsOne() throws {
        let world = World(accounts: [Account(id: a)], lastSelection: a)
        let pager = PagerViewModel(coordinator: world.coordinator)
        let page = try #require(world.showSelected())
        practising(.turnPage, world)
        pager.showOlder()
        #expect(world.coordinator.tutorial.step == .turnPage)
        world.coordinator.menuChanged(for: a) {
            $0.pager = GmailPager(range: "1–50 of 80", hasOlder: true, hasNewer: false)
        }
        pager.showNewer()
        #expect(world.coordinator.tutorial.step == .turnPage)
        pager.showOlder()
        #expect(world.coordinator.tutorial.step == .search)
        #expect(page.calls.last == .turnPage(older: true))
    }

    @Test func theHelpMenuShowsItWithAnAccount() {
        let none = World()
        MainWindowViewModel(coordinator: none.coordinator).showTutorial()
        #expect(none.coordinator.tutorial.step == nil)
        let one = World(accounts: [Account(id: a)])
        MainWindowViewModel(coordinator: one.coordinator).showTutorial()
        #expect(one.coordinator.tutorial.step == .welcome)
    }
}
