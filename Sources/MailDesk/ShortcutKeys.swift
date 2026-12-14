import AppKit
import MailDeskDomain
import MailDeskPresentation
import SwiftUI

extension View {
    /// The menu item's key, as the user chose it; none for nil.
    @ViewBuilder
    func shortcut(_ combo: KeyCombo?) -> some View {
        if let combo {
            keyboardShortcut(combo.keyEquivalent, modifiers: combo.eventModifiers)
        } else {
            self
        }
    }
}

extension KeyCombo {
    var keyEquivalent: KeyEquivalent {
        switch key {
        case .character(let character): KeyEquivalent(character)
        case .special(let special):
            switch special {
            case .leftArrow: .leftArrow
            case .rightArrow: .rightArrow
            case .upArrow: .upArrow
            case .downArrow: .downArrow
            case .tab: .tab
            case .space: .space
            case .return: .return
            case .delete: .delete
            case .home: .home
            case .end: .end
            case .pageUp: .pageUp
            case .pageDown: .pageDown
            }
        }
    }

    var eventModifiers: EventModifiers {
        var result: EventModifiers = []
        if modifiers.contains(.command) { result.insert(.command) }
        if modifiers.contains(.shift) { result.insert(.shift) }
        if modifiers.contains(.option) { result.insert(.option) }
        if modifiers.contains(.control) { result.insert(.control) }
        return result
    }

    /// The key pressed, as a shortcut; nil for one that can't be part of one.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var modifiers: Modifiers = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if let special = Self.specials[event.keyCode] {
            self.init(.special(special), modifiers)
            return
        }
        // The key's own character, unshifted; with a layout that gives none in ASCII (Korean),
        // the one at its place on a US keyboard, as menus match it.
        let typed = event.characters(byApplyingModifiers: [])?.lowercased() ?? ""
        if typed.count == 1, let character = typed.first, let combo = KeyCombo(.character(character), modifiers) {
            self = combo
        } else if let character = Self.usKeys[event.keyCode] {
            self.init(.character(character), modifiers)
        } else {
            return nil
        }
    }

    private static let specials: [UInt16: Special] = [
        123: .leftArrow, 124: .rightArrow, 125: .downArrow, 126: .upArrow, 48: .tab, 49: .space, 36: .return,
        76: .return, 51: .delete, 115: .home, 119: .end, 116: .pageUp, 121: .pageDown,
    ]

    /// Key codes of a US (ANSI) keyboard.
    private static let usKeys: [UInt16: Character] = [
        0: "a", 11: "b", 8: "c", 2: "d", 14: "e", 3: "f", 5: "g", 4: "h", 34: "i", 38: "j", 40: "k", 37: "l",
        46: "m", 45: "n", 31: "o", 35: "p", 12: "q", 15: "r", 1: "s", 17: "t", 32: "u", 9: "v", 13: "w", 7: "x",
        16: "y", 6: "z", 29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9",
        33: "[", 30: "]", 41: ";", 39: "'", 43: ",", 47: ".", 44: "/", 27: "-", 24: "=", 50: "`", 42: "\\",
    ]
}

/// Settings › Shortcuts: each menu's shortcuts; click one and type the new key.
struct ShortcutsSettingsView: View {
    @ObservedObject var model: ShortcutsViewModel
    @State private var monitor: Any?

    var body: some View {
        Form {
            if let note = model.clashNote {
                Label(note, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            ForEach(model.groups) { group in
                Section(group.id) {
                    ForEach(group.rows) { row in
                        LabeledContent {
                            HStack(spacing: 6) {
                                Button {
                                    model.startRecording(row.id)
                                } label: {
                                    Text(model.recording == row.id ? String(localized: "Type a Shortcut") : row.keys)
                                        .monospacedDigit()
                                        .frame(minWidth: 110)
                                        .foregroundStyle(model.recording == row.id ? .secondary : .primary)
                                }
                                .accessibilityHint("Click, then type the new shortcut.")
                                Button {
                                    model.reset(row.id)
                                } label: {
                                    Image(systemName: "arrow.uturn.backward")
                                }
                                .buttonStyle(.borderless)
                                .help("Back to MailDesk's shortcut")
                                .accessibilityLabel("Back to MailDesk's shortcut")
                                .opacity(row.isDefault ? 0 : 1)
                                .disabled(row.isDefault)
                            }
                        } label: {
                            Text(row.title)
                            if let clash = row.clash {
                                Label(clash, systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                }
            }
            Section {
                LabeledContent(model.fixedKeys.title) { Text(model.fixedKeys.keys).foregroundStyle(.secondary) }
            } footer: {
                Text(
                    "Click a shortcut and type the new one: Esc cancels, Delete removes it. The keys inside the mail list (J, K, X, Return and others) aren't changed here."
                )
                .foregroundStyle(.secondary)
            }
            if let message = model.message {
                Text(message).foregroundStyle(.orange)
            }
            HStack {
                Spacer()
                Button("Restore Defaults") { model.resetAll() }
                    .disabled(!model.canResetAll)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 600)
        .onChange(of: model.recording) { _, action in record(action != nil) }
        .onDisappear {
            model.cancelRecording()
            record(false)
        }
    }

    /// While a shortcut is recorded, every key goes to it (not to the menus).
    private func record(_ on: Bool) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard on else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [model] event in
            let bare = event.modifierFlags.isDisjoint(with: [.command, .shift, .option, .control])
            MainActor.assumeIsolated {
                if bare && event.keyCode == 53 {
                    model.cancelRecording()
                } else if bare && (event.keyCode == 51 || event.keyCode == 117) {
                    model.removeRecorded()
                } else {
                    model.typed(KeyCombo(event: event))
                }
            }
            return nil
        }
    }
}
