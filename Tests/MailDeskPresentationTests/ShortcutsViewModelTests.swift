import Testing

@testable import MailDeskDomain
@testable import MailDeskPresentation

@MainActor
struct ShortcutsViewModelTests {
    private func make() -> (ShortcutsViewModel, ShortcutsInteractor) {
        let shortcuts = ShortcutsInteractor(store: MemoryShortcutStore())
        return (ShortcutsViewModel(shortcuts: shortcuts), shortcuts)
    }

    private func combo(_ text: String) -> KeyCombo { KeyCombo(text: text)! }

    @Test func rowsFollowTheMenus() {
        let (model, _) = make()
        #expect(model.groups.map(\.id) == ["File", "View", "Message", "Account"])
        #expect(model.groups.flatMap(\.rows).map(\.id) == ShortcutAction.allCases)
        let addAccount = model.groups[0].rows[1]
        #expect(addAccount.title == "Add Account…" && addAccount.keys == "⇧⌘N" && addAccount.isDefault)
        #expect(model.groups[1].rows.map(\.keys) == ["⌘R", "⌘[", "⌘]", "⇧⌘I", "⌥⌘←", "⌥⌘→"])
        #expect(model.groups[3].rows.map(\.keys) == ["⌃⇥", "⌃⇧⇥"])
        #expect(model.fixedKeys.keys == "⌘1 – ⌘9" && !model.fixedKeys.title.isEmpty)
        #expect(!model.canResetAll)
        #expect(ShortcutAction.allCases.allSatisfy { !ShortcutsViewModel.title(of: $0).isEmpty })
    }

    @Test func aKeyTypedWhileRecordingIsTaken() {
        let (model, _) = make()
        var changes = 0
        let watch = model.objectWillChange.sink { changes += 1 }
        model.typed(combo("cmd+k"))  // not recording: ignored
        #expect(model.combo(for: .search) == combo("cmd+f"))
        model.startRecording(.search)
        #expect(model.recording == .search)
        model.typed(combo("cmd+k"))
        #expect(model.recording == nil && model.message == nil)
        #expect(model.combo(for: .search) == combo("cmd+k") && model.canResetAll)
        #expect(model.groups[2].rows[0].keys == "⌘K" && !model.groups[2].rows[0].isDefault)
        #expect(changes > 0)
        watch.cancel()
    }

    @Test func refusedKeysSayWhyAndRecordingGoesOn() {
        let (model, _) = make()
        model.startRecording(.search)
        model.typed(nil)
        #expect(model.message == "This key can't be part of a shortcut.")
        model.typed(combo("k"))
        #expect(model.message?.contains("⌘ or ⌃") == true)
        model.typed(combo("cmd+q"))
        #expect(model.message == "⌘Q is kept by macOS or MailDesk.")
        model.typed(combo("cmd+r"))
        #expect(model.message == "⌘R is already used by “Reload Page”.")
        #expect(model.recording == .search && model.combo(for: .search) == combo("cmd+f"))
        model.cancelRecording()
        #expect(model.recording == nil)
    }

    @Test func removedResetAndAllReset() {
        let (model, _) = make()
        model.removeRecorded()  // not recording: nothing
        #expect(model.combo(for: .back) != nil)
        model.startRecording(.back)
        model.removeRecorded()
        #expect(model.combo(for: .back) == nil && model.recording == nil)
        #expect(model.groups[1].rows[1].keys == "None")
        model.reset(.back)
        #expect(model.combo(for: .back) == combo("cmd+[") && model.message == nil)
        // Resetting takes the key back from whoever has it, and says so.
        model.startRecording(.reload)
        model.typed(combo("cmd+k"))
        model.startRecording(.search)
        model.typed(combo("cmd+r"))
        #expect(model.clashNote == nil && model.groups.flatMap(\.rows).allSatisfy { $0.clash == nil })
        model.reset(.reload)
        #expect(model.combo(for: .search) == nil && model.message == nil)
        // Search shows it lost its key, until it gets another.
        #expect(model.groups[2].rows[0].clash == "Its shortcut ⌘R is taken by “Reload Page”.")
        #expect(model.clashNote == "Shortcuts taken by another: 1. Each is marked below.")
        model.startRecording(.search)
        model.typed(combo("cmd+k"))
        #expect(model.groups[2].rows[0].clash == nil && model.clashNote == nil)
        model.startRecording(.inbox)
        model.resetAll()
        #expect(!model.canResetAll && model.recording == nil && model.message == nil)
    }

    @Test(arguments: [
        ("ctrl+opt+shift+cmd+upArrow", "⌃⌥⇧⌘↑"), ("cmd+downArrow", "⌘↓"), ("cmd+space", "⌘Space"),
        ("cmd+return", "⌘↩"), ("cmd+delete", "⌘⌫"), ("cmd+home", "⌘↖"), ("cmd+end", "⌘↘"),
        ("cmd+pageUp", "⌘⇞"), ("cmd+pageDown", "⌘⇟"), ("cmd+tab", "⌘⇥"), ("cmd+leftArrow", "⌘←"),
        ("cmd+rightArrow", "⌘→"), ("cmd+/", "⌘/"),
    ])
    func keysShowAsInMenus(text: String, shown: String) {
        #expect(ShortcutsViewModel.display(KeyCombo(text: text)) == shown)
    }
}
