import Foundation
import MailDeskData
import MailDeskDomain
import Testing
import WebKit

@testable import MailDeskPlatform

// Return and the letter keys in the mail list: reading mail by keyboard alone, also on
// keyboards without arrow keys. Apart from GmailNavKeyboardTests.swift for length only.

// MARK: Return on a conversation

/// Rows as Gmail's: a checkbox, a star button, the sender (narrow) and the subject (widest), each
/// cell recording the clicks it gets.
private let openableList = #"""
    <input id="search">
    <div role="main" style="position:absolute;left:250px;top:60px;width:800px;height:500px">
      <table role="grid" id="list" style="width:100%;table-layout:fixed">
        <tr role="row" id="r1" tabindex="-1">
          <td style="width:30px"><div role="checkbox" tabindex="-1" aria-checked="false"></div></td>
          <td style="width:30px"><span role="button" id="star" tabindex="0">☆</span></td>
          <td role="gridcell" class="cell" id="sender" style="width:150px">Sender</td>
          <td role="gridcell" class="cell" id="subject">Subject</td>
        </tr>
      </table>
    </div>
    <script>
      // In the DOM: the tests' scripts run in a world of their own.
      for (const td of document.querySelectorAll('#list td'))
        td.addEventListener('click', () => { document.body.dataset.clicked += ' ' + (td.id || 'other'); });
    </script>
    """#

/// Presses Return where the keyboard is (after `before`); whether MailDesk took it, and the
/// cells clicked.
@MainActor
private func enter(_ page: TestPage, before: String, repeated: Bool = false, shift: Bool = false) async throws -> (
    taken: Bool, clicked: [String]
) {
    let result =
        try await page.run(
            """
            \(before)
            document.body.dataset.clicked = '';
            const event = new KeyboardEvent('keydown', { key: 'Enter', code: 'Enter', repeat: \(repeated), shiftKey: \(shift), bubbles: true, cancelable: true });
            (document.activeElement || document.body).dispatchEvent(event);
            return [event.defaultPrevented, document.body.dataset.clicked.split(' ').filter(Boolean)];
            """) as? [Any]
    return (result?[0] as? Bool ?? false, result?[1] as? [String] ?? [])
}

@MainActor
@Suite(.serialized, .oneFocusedPageAtATime)
struct OpenRowTests {
    @Test func returnClicksTheConversationsSubject() async throws {
        let page = try await TestPage(openableList, userScript: Scripts.gmailNav(enabled: false))
        let opened = try await enter(page, before: "document.getElementById('r1').focus();")
        #expect(opened.taken && opened.clicked == ["subject"])
        // Held down: once.
        let held = try await enter(page, before: "", repeated: true)
        #expect(held.taken && held.clicked.isEmpty)
    }

    @Test func elsewhereReturnIsGmails() async throws {
        let page = try await TestPage(openableList, userScript: Scripts.gmailNav(enabled: false))
        // Nothing focused, typing, a button in the row, the checkbox, or with Shift.
        for before in [
            "", "document.getElementById('search').focus();", "document.getElementById('star').focus();",
            "document.querySelector('[role=checkbox]').focus();",
        ] {
            let result = try await enter(page, before: "document.activeElement.blur();" + before)
            #expect(!result.taken && result.clicked.isEmpty)
        }
        let shifted = try await enter(page, before: "document.getElementById('r1').focus();", shift: true)
        #expect(!shifted.taken && shifted.clicked.isEmpty)
    }

    @Test func aRowOfControlsOnlySaysWhy() async throws {
        let page = try await TestPage(
            openableList.replacingOccurrences(of: #"role="gridcell" class="cell""#, with: #"role="button""#),
            userScript: Scripts.gmailNav(enabled: false))
        let result = try await enter(page, before: "document.getElementById('r1').focus();")
        #expect(!result.taken && result.clicked.isEmpty)
        #expect(
            try await page.wait {
                page.messages.of(type: "actionFailed").contains { $0["action"] as? String == "openRow" }
            })
    }
}

// MARK: Letters, for keyboards without arrow keys

/// Gmail's ↑ ↓ as the fakes have them: its cursor moves from where it is (none at first: the
/// first key only shows it) and the row it lands on is focused.
private let gmailArrows = #"""
    <script>
      let cursor = -1;
      const rows = () => [...document.querySelectorAll('#list tr')];
      document.addEventListener('keydown', e => {
        if (e.key !== 'ArrowUp' && e.key !== 'ArrowDown') return;
        cursor = cursor < 0 ? 0 : Math.max(0, Math.min(rows().length - 1, cursor + (e.key === 'ArrowUp' ? -1 : 1)));
        rows().forEach((r, i) => r.classList.toggle('cursor', i === cursor));
        rows()[cursor].focus();
        e.preventDefault();
      });
    </script>
    """#

/// A conversation shown beside the list: its messages in a scroll area of their own.
private let readingPane = #"""
    <script>
      document.querySelector('[role=main]').insertAdjacentHTML('beforeend',
        '<div id="pane" style="position:absolute;left:420px;top:40px;width:300px;height:200px;overflow-y:auto">' +
        '<div role="list"><div role="listitem" style="height:1000px">message</div></div></div>');
    </script>
    """#

@MainActor
@Suite(.serialized, .oneFocusedPageAtATime)
struct LetterKeysTests {
    /// Presses a key where the keyboard is (after `before`): whether MailDesk took it and
    /// where the keyboard is.
    private func press(
        _ page: TestPage, _ key: String, code: String = "", shift: Bool = false, control: Bool = false,
        before: String = ""
    ) async throws -> (taken: Bool, focused: String) {
        let result =
            try await page.run(
                """
                \(before)
                const event = new KeyboardEvent('keydown', { key: '\(key)', code: '\(code)', shiftKey: \(shift), ctrlKey: \(control), bubbles: true, cancelable: true });
                (document.activeElement || document.body).dispatchEvent(event);
                return [event.defaultPrevented, document.activeElement.id || document.activeElement.tagName];
                """) as? [Any]
        return (result?[0] as? Bool ?? false, result?[1] as? String ?? "")
    }

    private func cursor(_ page: TestPage) async throws -> String? {
        try await page.run("return document.querySelector('.cursor')?.id ?? null") as? String
    }

    @Test func jAndKMoveAsGmailsArrowsDo() async throws {
        let page = try await TestPage(tickableList(rows: 4) + gmailArrows, userScript: Scripts.gmailNav(enabled: false))
        // Gmail has no cursor yet: its first ↓ only shows it, so one more.
        let down = try await press(page, "j", before: "document.getElementById('r1').focus();")
        #expect(down.taken && down.focused == "r2")
        #expect(try await cursor(page) == "r2")
        #expect(try await press(page, "k").focused == "r1")
        // ⌃N ⌃P, and J from a Korean input method (no Latin letter, the key's place).
        #expect(try await press(page, "n", control: true).focused == "r2")
        #expect(try await press(page, "p", control: true).focused == "r1")
        #expect(try await press(page, "ㅓ", code: "KeyJ").focused == "r2")
        #expect(try await cursor(page) == "r2")
        // ↓ ↑ stay Gmail's (its own move the cursor), only told, for the tutorial (which ticks
        // off each way); the ones the script sends Gmail for J K aren't.
        #expect(try await press(page, "ArrowDown").focused == "r3")
        #expect(try await press(page, "ArrowUp").focused == "r2")
        try await Task.sleep(for: .milliseconds(200))
        let moves = page.messages.of(type: "actionDone").filter { $0["action"] as? String == "moveRow" }
        #expect(moves.map { $0["backward"] as? Bool ?? false } == [false, true, false, true, false, false, true])
    }

    @Test func withoutGmailsArrowsTheKeyboardMovesByFocus() async throws {
        let page = try await TestPage(tickableList(rows: 2), userScript: Scripts.gmailNav(enabled: false))
        #expect(try await press(page, "j", before: "document.getElementById('r1').focus();").focused == "r2")
        // The last row: it stays.
        let end = try await press(page, "j")
        #expect(end.taken && end.focused == "r2")
    }

    @Test func elsewhereLettersAreGmails() async throws {
        let page = try await TestPage(tickableList() + readingPane, userScript: Scripts.gmailNav(enabled: false))
        for key in ["j", "k", "o", "x", " "] {
            #expect(try await press(page, key, before: "document.getElementById('search').focus();").taken == false)
            #expect(try await press(page, key, before: "document.activeElement.blur();").taken == false)
        }
        #expect(try await press(page, "n", control: true).taken == false)
        // ↓ off the list isn't a move for the tutorial.
        _ = try await press(page, "ArrowDown", before: "document.activeElement.blur();")
        try await Task.sleep(for: .milliseconds(100))
        #expect(page.messages.of(type: "actionDone").isEmpty)
        // With ⌘ or ⌥: menus' and Gmail's.
        let command =
            try await page.run(
                """
                document.getElementById('r1').focus();
                const event = new KeyboardEvent('keydown', { key: 'j', metaKey: true, bubbles: true, cancelable: true });
                document.activeElement.dispatchEvent(event);
                return event.defaultPrevented;
                """) as? Bool
        #expect(command == false)
    }

    @Test func shiftJAndKTickAsShiftArrowsDo() async throws {
        let page = try await TestPage(tickableList(), userScript: Scripts.gmailNav(enabled: false))
        let down = try await press(page, "J", shift: true, before: "document.getElementById('r1').focus();")
        #expect(down.taken && down.focused == "r2")
        let ticked =
            try await page.run(
                "return [...document.querySelectorAll('#list [aria-checked=true]')].map(b => b.closest('tr').id)")
            as? [String]
        #expect(ticked == ["r1", "r2"])
    }

    @Test func oOpensAsReturnDoes() async throws {
        let page = try await TestPage(openableList, userScript: Scripts.gmailNav(enabled: false))
        let result = try await press(
            page, "o", before: "document.body.dataset.clicked = ''; document.getElementById('r1').focus();")
        #expect(result.taken)
        #expect(try await page.run("return document.body.dataset.clicked") as? String == " subject")
    }

    /// Space and ⇧Space scroll the conversation beside the list a page, the keyboard staying.
    @Test func spaceScrollsTheConversationBesideTheList() async throws {
        let page = try await TestPage(tickableList() + readingPane, userScript: Scripts.gmailNav(enabled: false))
        let down = try await press(page, " ", code: "Space", before: "document.getElementById('r1').focus();")
        #expect(down.taken && down.focused == "r1")
        #expect(
            try await page.wait {
                try await page.run("return document.getElementById('pane').scrollTop") as? Int == 160
            })
        let upward = try await press(page, " ", code: "Space", shift: true)
        #expect(upward.taken && upward.focused == "r1")
        #expect(
            try await page.wait { try await page.run("return document.getElementById('pane').scrollTop") as? Int == 0 })
        let scrolls = page.messages.of(type: "actionDone").filter { $0["action"] as? String == "scrollPane" }
        #expect(scrolls.map { $0["backward"] as? Bool ?? false } == [false, true])
    }

    @Test func withoutAConversationBesideItSpaceIsGmails() async throws {
        let page = try await TestPage(tickableList(), userScript: Scripts.gmailNav(enabled: false))
        #expect(try await press(page, " ", before: "document.getElementById('r1').focus();").taken == false)
        // A conversation without a scroll area of its own: said so.
        let flat = try await TestPage(
            tickableList() + readingPane.replacingOccurrences(of: ";overflow-y:auto", with: ""),
            userScript: Scripts.gmailNav(enabled: false))
        #expect(try await press(flat, " ", before: "document.getElementById('r1').focus();").taken == false)
        #expect(
            try await flat.wait {
                flat.messages.of(type: "actionFailed").contains { $0["action"] as? String == "scrollPane" }
            })
    }
}
