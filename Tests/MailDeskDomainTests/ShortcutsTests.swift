import Foundation
import Testing

@testable import MailDeskDomain

@MainActor
final class MemoryShortcutStore: ShortcutStore {
    var saved: [String: String]
    var saves = 0

    init(_ saved: [String: String] = [:]) { self.saved = saved }

    func shortcutOverrides() -> [String: String] { saved }
    func saveShortcutOverrides(_ overrides: [String: String]) {
        saved = overrides
        saves += 1
    }
}

private func combo(_ text: String) -> KeyCombo { KeyCombo(text: text)! }

struct KeyComboTests {
    @Test(arguments: [
        "cmd+n", "shift+cmd+n", "ctrl+tab", "ctrl+shift+tab", "opt+cmd+leftArrow", "ctrl+opt+shift+cmd+pageDown",
        "cmd+[", "cmd+=", "cmd+\\", "opt+space", "cmd+return", "cmd+0",
    ])
    func itsTextIsReadBack(text: String) {
        #expect(KeyCombo(text: text)?.description == text)
    }

    @Test func modifiersAreWrittenInOneOrder() {
        #expect(KeyCombo(text: "cmd+shift+n")?.description == "shift+cmd+n")
        #expect(
            KeyCombo(.special(.tab), [.command, .control, .option, .shift])?.description == "ctrl+opt+shift+cmd+tab")
        #expect(KeyCombo(text: "n")?.modifiers == [])
    }

    @Test(arguments: [
        "", "cmd+", "cmd++", "+", "cmd+cmd+n", "meta+n", "cmd+N", "cmd+ㅜ", "cmd+é", "cmd+ ", "cmd+nn", "cmd+F13",
        "cmd+shift", "Cmd+n", "cmd+n+", String(repeating: "cmd+", count: 50) + "n",
    ])
    func anythingElseIsNot(text: String) {
        #expect(KeyCombo(text: text) == nil)
    }

    @Test func onlyKeysAShortcutMayHave() {
        #expect(KeyCombo(.character("A"), .command) == nil)
        #expect(KeyCombo(.character(" "), .command) == nil)
        #expect(KeyCombo(.character("!"), .command) == nil)
        #expect(KeyCombo(.character("a"), .command) != nil)
    }
}

struct ShortcutRulesTests {
    @Test func everyDefaultIsAllowedAndUnique() {
        var taken: [ShortcutAction: KeyCombo] = [:]
        for action in ShortcutAction.allCases {
            #expect(ShortcutRules.refusal(action.defaultCombo, for: action, among: taken) == nil)
            taken[action] = action.defaultCombo
        }
        #expect(Set(taken.values).count == ShortcutAction.allCases.count)
        #expect(ShortcutAction.newerMail.defaultCombo.description == "opt+cmd+leftArrow")
        #expect(ShortcutAction.previousAccount.defaultCombo.description == "ctrl+shift+tab")
    }

    @Test func aShortcutNeedsCommandOrControl() {
        for text in ["n", "shift+n", "opt+n", "opt+shift+leftArrow", "space"] {
            #expect(ShortcutRules.refusal(combo(text), for: .search, among: [:]) == .needsCommandOrControl)
        }
        #expect(ShortcutRules.refusal(combo("ctrl+n"), for: .search, among: [:]) == nil)
    }

    @Test(arguments: [
        "cmd+q", "cmd+w", "cmd+c", "cmd+v", "cmd+a", "cmd+z", "shift+cmd+z", "cmd+,", "cmd+0", "cmd+1", "cmd+9",
        "cmd+-", "cmd+=",
    ])
    func macOSAndMailDesksOwnAreReserved(text: String) {
        #expect(ShortcutRules.refusal(combo(text), for: .search, among: [:]) == .reserved)
    }

    @Test func anotherActionsKeyIsTaken() {
        let taken = [ShortcutAction.reload: combo("cmd+r")]
        #expect(ShortcutRules.refusal(combo("cmd+r"), for: .search, among: taken) == .takenBy(.reload))
        // Its own isn't.
        #expect(ShortcutRules.refusal(combo("cmd+r"), for: .reload, among: taken) == nil)
        #expect(ShortcutRules.refusal(combo("ctrl+cmd+1"), for: .search, among: taken) == nil)
    }
}

@MainActor
struct ShortcutsInteractorTests {
    @Test func withNothingSavedEachHasItsDefault() {
        let shortcuts = ShortcutsInteractor(store: MemoryShortcutStore())
        for action in ShortcutAction.allCases {
            #expect(shortcuts.combo(for: action) == action.defaultCombo && shortcuts.isDefault(action))
        }
        #expect(shortcuts.allDefault)
    }

    @Test func changesAreKeptAndOnlyThey() {
        let store = MemoryShortcutStore()
        let shortcuts = ShortcutsInteractor(store: store)
        #expect(shortcuts.set(combo("cmd+k"), for: .search) == nil)
        #expect(
            shortcuts.combo(for: .search) == combo("cmd+k") && !shortcuts.isDefault(.search) && !shortcuts.allDefault)
        shortcuts.remove(.toggleRead)
        #expect(shortcuts.combo(for: .toggleRead) == nil)
        #expect(store.saved == ["search": "cmd+k", "toggleRead": ""])
        // Read back as saved.
        let again = ShortcutsInteractor(store: store)
        #expect(again.combo(for: .search) == combo("cmd+k") && again.combo(for: .toggleRead) == nil)
        #expect(again.combo(for: .reload) == combo("cmd+r"))
        // Its own default again: nothing kept for it.
        #expect(shortcuts.set(combo("cmd+f"), for: .search) == nil)
        #expect(store.saved == ["toggleRead": ""])
    }

    @Test func aRefusedKeyChangesNothing() {
        let store = MemoryShortcutStore()
        let shortcuts = ShortcutsInteractor(store: store)
        #expect(shortcuts.set(combo("cmd+r"), for: .search) == .takenBy(.reload))
        #expect(shortcuts.set(combo("cmd+q"), for: .search) == .reserved)
        #expect(shortcuts.set(combo("k"), for: .search) == .needsCommandOrControl)
        #expect(shortcuts.combo(for: .search) == combo("cmd+f") && store.saves == 0)
    }

    @Test func resettingAlwaysWorksAndTakesTheKeyFromWhoeverHasIt() {
        let store = MemoryShortcutStore()
        let shortcuts = ShortcutsInteractor(store: store)
        shortcuts.set(combo("cmd+k"), for: .reload)
        shortcuts.set(combo("cmd+r"), for: .search)
        #expect(shortcuts.reset(.reload) == .search)
        #expect(shortcuts.combo(for: .reload) == combo("cmd+r") && shortcuts.combo(for: .search) == nil)
        #expect(store.saved == ["search": ""])
        // Nobody holding it: nobody loses it.
        #expect(shortcuts.reset(.search) == nil)
        #expect(shortcuts.allDefault && store.saved.isEmpty)
    }

    @Test func allResetAtOnce() {
        let store = MemoryShortcutStore()
        let shortcuts = ShortcutsInteractor(store: store)
        shortcuts.set(combo("cmd+k"), for: .search)
        shortcuts.remove(.back)
        shortcuts.resetAll()
        #expect(shortcuts.allDefault && store.saved.isEmpty)
    }

    /// Damaged or hostile saved values: each is read as far as it makes sense.
    @Test func savedValuesAreCheckedOneByOne() {
        let store = MemoryShortcutStore([
            "search": "cmd+k",  // fine
            "reload": "cmd+k",  // taken by search, which comes later in the menus: reload keeps it
            "back": "cmd+q",  // reserved: its default
            "forward": "nonsense",  // unreadable: its default
            "inbox": "k",  // no ⌘ or ⌃: its default
            "deleteEverything": "cmd+d",  // no such action
            "newMessage": "cmd+r",  // reload's default; reload has cmd+k
            "toggleRead": "",  // removed
        ])
        let shortcuts = ShortcutsInteractor(store: store)
        #expect(shortcuts.combo(for: .newMessage) == combo("cmd+r"))
        #expect(shortcuts.combo(for: .reload) == combo("cmd+k"))
        #expect(shortcuts.combo(for: .back) == combo("cmd+["))
        #expect(shortcuts.combo(for: .forward) == combo("cmd+]"))
        #expect(shortcuts.combo(for: .inbox) == combo("shift+cmd+i"))
        #expect(shortcuts.combo(for: .toggleRead) == nil)
        // Search wanted cmd+k, which reload has; its default is free.
        #expect(shortcuts.combo(for: .search) == combo("cmd+f"))
        #expect(store.saves == 0)
    }

    @Test func aDefaultTakenByAnEarlierOneIsNone() {
        // New Message took Add Account's key: Add Account, its own taken, has none.
        let shortcuts = ShortcutsInteractor(store: MemoryShortcutStore(["newMessage": "shift+cmd+n"]))
        #expect(shortcuts.combo(for: .newMessage) == combo("shift+cmd+n"))
        #expect(shortcuts.combo(for: .addAccount) == nil)
    }

    @Test func aKeyLostToAnotherIsToldUntilEitherChanges() {
        let shortcuts = ShortcutsInteractor(store: MemoryShortcutStore())
        shortcuts.set(combo("cmd+k"), for: .reload)
        shortcuts.set(combo("cmd+r"), for: .search)
        #expect(shortcuts.clash(for: .search) == nil)
        shortcuts.reset(.reload)
        #expect(shortcuts.clash(for: .search) == .init(combo: combo("cmd+r"), holder: .reload))
        // The holder letting go of it ends it.
        shortcuts.remove(.reload)
        #expect(shortcuts.clash(for: .search) == nil)
        shortcuts.reset(.reload)
        #expect(shortcuts.clash(for: .search) != nil)
        shortcuts.remove(.search)
        #expect(shortcuts.clash(for: .search) == nil)
        shortcuts.reset(.reload)
        shortcuts.set(combo("cmd+r"), for: .reload)
        shortcuts.resetAll()
        #expect(ShortcutAction.allCases.allSatisfy { shortcuts.clash(for: $0) == nil })
    }

    @Test func aKeySavedTwiceIsToldForTheOneThatLostIt() {
        // Search wanted cmd+k, which Reload (earlier in the menus) has.
        let shortcuts = ShortcutsInteractor(store: MemoryShortcutStore(["reload": "cmd+k", "search": "cmd+k"]))
        #expect(shortcuts.combo(for: .search) == combo("cmd+f"))
        #expect(shortcuts.clash(for: .search) == .init(combo: combo("cmd+k"), holder: .reload))
        #expect(shortcuts.clash(for: .reload) == nil)
        #expect(shortcuts.set(combo("cmd+j"), for: .search) == nil)
        #expect(shortcuts.clash(for: .search) == nil)
    }
}
