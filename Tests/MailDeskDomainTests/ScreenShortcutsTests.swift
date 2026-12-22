import Foundation
import Testing

@testable import MailDeskDomain

@MainActor
final class MemoryScreenShortcutStore: ScreenShortcutStore {
    var saved: [String: [String]]
    var saves = 0

    init(_ saved: [String: [String]] = [:]) { self.saved = saved }

    func screenShortcutOverrides() -> [String: [String]] { saved }
    func saveScreenShortcutOverrides(_ overrides: [String: [String]]) {
        saved = overrides
        saves += 1
    }
}

private func combo(_ text: String) -> KeyCombo { KeyCombo(text: text)! }
private func combos(_ texts: String...) -> [KeyCombo] { texts.map(combo) }

private func shortcut(_ id: String, _ keys: [KeyCombo]) -> ScreenShortcut {
    ScreenShortcut(id: id, title: id.uppercased(), defaults: keys)!
}

/// A screen with Next (j, →), Previous (k, ←) and Delete (d, delete).
private func reader(_ id: String = "reader") -> ScreenShortcutGroup {
    ScreenShortcutGroup(
        id: id, title: "Reader",
        shortcuts: [
            shortcut("\(id).next", combos("j", "rightArrow")),
            shortcut("\(id).previous", combos("k", "leftArrow")),
            shortcut("\(id).trash", combos("d", "delete")),
        ])!
}

struct ScreenShortcutEntityTests {
    @Test func blankOrOverlongNamesAreRefused() {
        #expect(ScreenShortcut(id: " ", title: "Next", defaults: []) == nil)
        #expect(ScreenShortcut(id: "next", title: " ", defaults: []) == nil)
        #expect(ScreenShortcut(id: String(repeating: "x", count: 81), title: "Next", defaults: []) == nil)
        #expect(ScreenShortcutGroup(id: "", title: "Reader", shortcuts: [shortcut("a", [])]) == nil)
        #expect(ScreenShortcutGroup(id: "reader", title: "", shortcuts: [shortcut("a", [])]) == nil)
        #expect(ScreenShortcutGroup(id: "reader", title: "Reader", shortcuts: []) == nil)
    }

    @Test func defaultsAScreenCantHaveAreDropped() {
        let many = (0..<12).map { combo("\($0 % 10)") } + combos("a", "b")
        let next = ScreenShortcut(
            id: "next", title: "Next", defaults: combos("j", "cmd+j", "ctrl+j", "tab", "shift+tab", "j", "opt+j"))
        #expect(next?.defaults == combos("j", "opt+j"))
        #expect(ScreenShortcut(id: "x", title: "X", defaults: many)?.defaults.count == ScreenShortcutRules.maxKeys)
    }

    @Test func aGroupKeepsEachIDAndKeyOnce() {
        let group = ScreenShortcutGroup(
            id: "reader", title: "Reader",
            shortcuts: [
                shortcut("next", combos("j", "n")), shortcut("next", combos("x")),
                shortcut("previous", combos("k", "n")),
            ])
        #expect(group?.shortcuts.map(\.id) == ["next", "previous"])
        #expect(group?.shortcuts.map(\.defaults) == [combos("j", "n"), combos("k")])
        #expect(group?.shortcuts.map(\.title) == ["NEXT", "PREVIOUS"])
    }
}

struct ScreenShortcutRulesTests {
    @Test func whatAKeyMayBe() {
        let bindings = ["next": combos("j"), "previous": combos("k")]
        #expect(ScreenShortcutRules.refusal(combo("cmd+j"), for: "next", among: bindings) == .menusKey)
        #expect(ScreenShortcutRules.refusal(combo("ctrl+n"), for: "next", among: bindings) == .menusKey)
        #expect(ScreenShortcutRules.refusal(combo("tab"), for: "next", among: bindings) == .reserved)
        #expect(ScreenShortcutRules.refusal(combo("shift+tab"), for: "next", among: bindings) == .reserved)
        #expect(ScreenShortcutRules.refusal(combo("k"), for: "next", among: bindings) == .takenBy("previous"))
        #expect(ScreenShortcutRules.refusal(combo("j"), for: "next", among: bindings) == nil)
        #expect(ScreenShortcutRules.refusal(combo("shift+space"), for: "next", among: bindings) == nil)
        #expect(ScreenShortcutRules.refusal(combo("n"), for: "new", among: bindings) == nil)
        let full = ["next": (0..<8).map { combo("\($0)") }]
        #expect(ScreenShortcutRules.refusal(combo("j"), for: "next", among: full) == .full)
        #expect(ScreenShortcutRules.refusal(combo("0"), for: "next", among: full) == nil)
    }
}

@MainActor
struct ScreenShortcutsInteractorTests {
    @Test func aScreensOwnKeysComeFirst() {
        let shortcuts = ScreenShortcutsInteractor(store: MemoryScreenShortcutStore())
        #expect(shortcuts.groups.isEmpty && shortcuts.allDefault)
        shortcuts.register(reader())
        #expect(shortcuts.groups.map(\.id) == ["reader"])
        #expect(shortcuts.combos(for: "reader.next") == combos("j", "rightArrow"))
        #expect(shortcuts.shortcut(for: combo("rightArrow"), in: "reader") == "reader.next")
        #expect(shortcuts.shortcut(for: combo("delete"), in: "reader") == "reader.trash")
        #expect(shortcuts.shortcut(for: combo("x"), in: "reader") == nil)
        #expect(shortcuts.shortcut(for: combo("j"), in: "other") == nil)
        #expect(shortcuts.combos(for: "unknown").isEmpty && shortcuts.isDefault("unknown"))
        #expect(shortcuts.allDefault)
    }

    @Test func aScreenOrShortcutRegisteredTwiceIsIgnored() {
        let shortcuts = ScreenShortcutsInteractor(store: MemoryScreenShortcutStore())
        shortcuts.register(reader())
        shortcuts.register(ScreenShortcutGroup(id: "reader", title: "Again", shortcuts: [shortcut("x", combos("x"))])!)
        let other = ScreenShortcutGroup(
            id: "other", title: "Other", shortcuts: [shortcut("reader.next", combos("n")), shortcut("o", combos("j"))])!
        shortcuts.register(other)
        shortcuts.register(
            ScreenShortcutGroup(id: "third", title: "Third", shortcuts: [shortcut("reader.trash", combos("d"))])!)
        #expect(shortcuts.groups.map(\.id) == ["reader", "other"])
        #expect(shortcuts.groups[1].shortcuts.map(\.id) == ["o"])
        #expect(shortcuts.combos(for: "reader.next") == combos("j", "rightArrow"))
        // Each screen's keys are its own: j on the other screen is o.
        #expect(shortcuts.shortcut(for: combo("j"), in: "other") == "o")
    }

    @Test func savedKeysAreReadAsFarAsTheyMakeSense() {
        let store = MemoryScreenShortcutStore([
            "reader.next": ["n", "nonsense", "cmd+n", "tab", "n", "j"],
            "reader.previous": ["j", "p"],  // j: Next's, which comes first
            "reader.trash": ["nonsense"],  // nothing readable: the screen's own
            "elsewhere.thing": ["x"],
        ])
        let shortcuts = ScreenShortcutsInteractor(store: store)
        shortcuts.register(reader())
        #expect(shortcuts.combos(for: "reader.next") == combos("n", "j"))
        #expect(shortcuts.combos(for: "reader.previous") == combos("p"))
        #expect(shortcuts.combos(for: "reader.trash") == combos("d", "delete"))
        #expect(shortcuts.clash(for: "reader.previous") == .init(combo: combo("j"), holder: "reader.next"))
        #expect(shortcuts.clash(for: "reader.next") == nil)
        #expect(!shortcuts.allDefault && store.saves == 0)
    }

    @Test func noKeysSavedMeansNone() {
        let shortcuts = ScreenShortcutsInteractor(store: MemoryScreenShortcutStore(["reader.trash": []]))
        shortcuts.register(reader())
        #expect(shortcuts.combos(for: "reader.trash").isEmpty && !shortcuts.isDefault("reader.trash"))
        #expect(shortcuts.shortcut(for: combo("d"), in: "reader") == nil)
    }

    @Test func keysAreAddedOneByOne() {
        let store = MemoryScreenShortcutStore(["elsewhere.thing": ["x"]])
        let shortcuts = ScreenShortcutsInteractor(store: store)
        shortcuts.register(reader())
        #expect(shortcuts.add(combo("n"), to: "reader.next") == nil)
        #expect(shortcuts.combos(for: "reader.next") == combos("j", "rightArrow", "n"))
        #expect(store.saved == ["reader.next": ["j", "rightArrow", "n"], "elsewhere.thing": ["x"]])
        #expect(shortcuts.add(combo("k"), to: "reader.next") == .takenBy("reader.previous"))
        #expect(shortcuts.add(combo("cmd+k"), to: "reader.next") == .menusKey)
        #expect(shortcuts.add(combo("tab"), to: "reader.next") == .reserved)
        let saves = store.saves
        #expect(shortcuts.add(combo("j"), to: "reader.next") == nil)  // has it already
        #expect(shortcuts.add(combo("j"), to: "unknown") == nil)
        #expect(store.saves == saves && shortcuts.combos(for: "unknown").isEmpty)
        for digit in 0..<5 { shortcuts.add(combo("\(digit)"), to: "reader.next") }
        #expect(shortcuts.combos(for: "reader.next").count == ScreenShortcutRules.maxKeys)
        #expect(shortcuts.add(combo("9"), to: "reader.next") == .full)
    }

    @Test func keysAreRemovedOneByOne() {
        let store = MemoryScreenShortcutStore()
        let shortcuts = ScreenShortcutsInteractor(store: store)
        shortcuts.register(reader())
        shortcuts.remove(combo("j"), from: "reader.next")
        #expect(shortcuts.combos(for: "reader.next") == combos("rightArrow"))
        shortcuts.remove(combo("rightArrow"), from: "reader.next")
        #expect(store.saved == ["reader.next": []])
        let saves = store.saves
        shortcuts.remove(combo("x"), from: "reader.next")
        shortcuts.remove(combo("j"), from: "unknown")
        #expect(store.saves == saves)
        shortcuts.add(combo("j"), to: "reader.next")
        shortcuts.add(combo("rightArrow"), to: "reader.next")
        // Its own keys again, in their order: nothing to keep.
        #expect(shortcuts.isDefault("reader.next") && store.saved.isEmpty)
    }

    @Test func resettingAlwaysWorks() {
        let store = MemoryScreenShortcutStore()
        let shortcuts = ScreenShortcutsInteractor(store: store)
        shortcuts.register(reader())
        shortcuts.remove(combo("j"), from: "reader.next")
        shortcuts.add(combo("j"), to: "reader.previous")
        #expect(shortcuts.reset("reader.next") == ["reader.previous"])
        #expect(shortcuts.combos(for: "reader.next") == combos("j", "rightArrow"))
        #expect(shortcuts.combos(for: "reader.previous") == combos("k", "leftArrow"))
        #expect(shortcuts.clash(for: "reader.previous") == .init(combo: combo("j"), holder: "reader.next"))
        // Next lets go of j: Previous's clash is over.
        shortcuts.remove(combo("j"), from: "reader.next")
        #expect(shortcuts.clash(for: "reader.previous") == nil)
        #expect(shortcuts.reset("unknown").isEmpty)
        shortcuts.add(combo("x"), to: "reader.trash")
        shortcuts.resetAll()
        #expect(shortcuts.allDefault && store.saved.isEmpty)
    }

    @Test func resetAllKeepsWhatOtherBuildsSaved() {
        let store = MemoryScreenShortcutStore(["elsewhere.thing": ["x"], "reader.next": ["n"]])
        let shortcuts = ScreenShortcutsInteractor(store: store)
        shortcuts.register(reader())
        shortcuts.resetAll()
        #expect(store.saved == ["elsewhere.thing": ["x"]])
    }
}
