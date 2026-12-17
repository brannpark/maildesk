import Foundation
import MailDeskData
import MailDeskDomain
import Testing
import WebKit

@testable import MailDeskPlatform

// MARK: ⌘A in the mail list

/// A mail list with Gmail's toolbar checkbox (inside its Select popup button) and a reading pane
/// beside it. The checkbox behaves like Gmail's: with none ticked it ticks all, else it clears;
/// it says whether all, some or none are ticked. A sponsored row (`.sponsored`) has a checkbox
/// Gmail's doesn't tick or count.
private let selectableList = #"""
    <input id="search" style="position:absolute;left:0;top:0;width:200px">
    <div role="main" id="main" style="position:absolute;left:250px;top:60px;width:1000px;height:500px">
      <div style="display:flex;align-items:center;height:40px">
        <div role="button" id="select" tabindex="0" aria-label="Select" aria-haspopup="true" style="display:flex">
          <span role="checkbox" id="all" aria-checked="false" style="display:block;width:20px;height:20px"></span>
        </div>
        <div role="button" aria-label="Refresh" style="width:32px;height:32px"></div>
      </div>
      <div style="display:flex">
        <div id="area" style="width:500px;height:400px;overflow-y:auto">
          <table role="grid" id="list" style="width:100%;border-collapse:collapse">
            <tr><td><span role="checkbox" aria-checked="false" style="display:block;width:20px;height:20px"></span></td><td>row</td></tr>
            <tr><td><span role="checkbox" aria-checked="false" style="display:block;width:20px;height:20px"></span></td><td>row</td></tr>
            <tr><td><span role="checkbox" aria-checked="false" style="display:block;width:20px;height:20px"></span></td><td>row</td></tr>
          </table>
        </div>
        <div id="pane" style="width:500px;height:400px">A message</div>
      </div>
    </div>
    <script>
      const rows = () => [...document.querySelectorAll('#list tr:not(.sponsored) [role=checkbox]')];
      // As Gmail's: "mixed" with some ticked, at once (tests that tick rows themselves wait a
      // moment for the observer).
      const sync = () => {
        const ticked = rows().filter(b => b.getAttribute('aria-checked') === 'true').length;
        document.getElementById('all').setAttribute('aria-checked', ticked === 0 ? 'false' : ticked === rows().length ? 'true' : 'mixed');
      };
      new MutationObserver(sync).observe(document.getElementById('list'), { subtree: true, attributeFilter: ['aria-checked'] });
      // Gmail moves the keyboard to its Select button when its checkbox is pressed.
      document.getElementById('all').addEventListener('mousedown', () => document.getElementById('select').focus());
      document.getElementById('all').addEventListener('click', () => {
        const none = rows().every(b => b.getAttribute('aria-checked') === 'false');
        rows().forEach(b => b.setAttribute('aria-checked', String(none)));
        sync();
      });
    </script>
    """#

/// Presses ⌘A in the page (after `before`); whether MailDesk took it, and how many rows are ticked.
@MainActor
private func commandA(_ page: TestPage, before: String = "") async throws -> (taken: Bool, ticked: Int) {
    let result =
        try await page.run(
            """
            \(before)
            await new Promise(r => setTimeout(r, 0));
            const event = new KeyboardEvent('keydown', { key: 'a', code: 'KeyA', metaKey: true, bubbles: true, cancelable: true });
            (document.activeElement || document.body).dispatchEvent(event);
            const ticked = [...document.querySelectorAll('#list [role=checkbox]')].filter(b => b.getAttribute('aria-checked') === 'true').length;
            return [event.defaultPrevented, ticked];
            """) as? [Any]
    return (result?[0] as? Bool ?? false, result?[1] as? Int ?? -1)
}

private let clickPane =
    "document.getElementById('pane').dispatchEvent(new PointerEvent('pointerdown', { bubbles: true }));"
private let clickRow =
    "document.querySelector('#list td:last-child').dispatchEvent(new PointerEvent('pointerdown', { bubbles: true }));"

@MainActor
@Suite(.serialized, .oneFocusedPageAtATime)
struct SelectAllMailTests {
    @Test func commandASelectsEveryConversation() async throws {
        let page = try await TestPage(selectableList, userScript: Scripts.gmailNav(enabled: false))
        let pressed = try await commandA(page)
        #expect(pressed.taken && pressed.ticked == 3)
        // Again: all stay ticked (Gmail's checkbox would clear them).
        let again = try await commandA(page)
        #expect(again.taken && again.ticked == 3)
    }

    @Test func someTickedBecomeAll() async throws {
        let page = try await TestPage(selectableList, userScript: Scripts.gmailNav(enabled: false))
        let pressed = try await commandA(
            page, before: "document.querySelector('#list [role=checkbox]').setAttribute('aria-checked', 'true');")
        #expect(pressed.taken && pressed.ticked == 3)
    }

    @Test func typingSelectsText() async throws {
        let page = try await TestPage(selectableList, userScript: Scripts.gmailNav(enabled: false))
        let pressed = try await commandA(page, before: "document.getElementById('search').focus();")
        #expect(!pressed.taken && pressed.ticked == 0)
    }

    @Test func afterAClickInTheReadingPaneItSelectsText() async throws {
        let page = try await TestPage(selectableList, userScript: Scripts.gmailNav(enabled: false))
        let inPane = try await commandA(page, before: clickPane)
        #expect(!inPane.taken && inPane.ticked == 0)
        // Back in the list.
        let inList = try await commandA(page, before: clickRow)
        #expect(inList.taken && inList.ticked == 3)
        // Another view (also chosen in the sidebar) starts in the list.
        _ = try await page.run(clickPane + "location.hash = '#sent'; await new Promise(r => setTimeout(r, 50));")
        #expect(
            try await commandA(
                page, before: "document.querySelector('#list [role=checkbox]').setAttribute('aria-checked', 'false');"
            ).taken)
        // The keyboard back on a row (J K beside the list, where the address stays): the list.
        let byKeyboard = try await commandA(
            page,
            before: clickPane + """
                document.querySelectorAll('#list [role=checkbox]').forEach(b => b.setAttribute('aria-checked', 'false'));
                const row = document.querySelector('#list tr'); row.tabIndex = -1; row.focus();
                """)
        #expect(byKeyboard.taken && byKeyboard.ticked == 3)
    }

    @Test func otherShortcutsAreLeftAlone() async throws {
        let page = try await TestPage(selectableList, userScript: Scripts.gmailNav(enabled: false))
        let taken =
            try await page.run(
                """
                const send = init => { const e = new KeyboardEvent('keydown', { bubbles: true, cancelable: true, ...init });
                  document.body.dispatchEvent(e); return e.defaultPrevented; };
                return [send({ key: 'a', code: 'KeyA' }), send({ key: 'a', code: 'KeyA', metaKey: true, shiftKey: true }),
                        send({ key: 'c', code: 'KeyC', metaKey: true }), send({ key: 'a', code: 'KeyA', ctrlKey: true })];
                """) as? [Bool]
        #expect(taken == [false, false, false, false])
    }

    @Test func withoutGmailsCheckboxItSelectsText() async throws {
        let html = selectableList.replacingOccurrences(of: #"role="checkbox" id="all""#, with: #"id="all""#)
        let page = try await TestPage(html, userScript: Scripts.gmailNav(enabled: false))
        let pressed = try await commandA(page)
        #expect(!pressed.taken && pressed.ticked == 0)
        #expect(
            page.messages.of(type: "locate").contains {
                $0["element"] as? String == "selectAllBox" && $0["outcome"] as? String == "none"
            })
    }
}

/// A conversation of two messages, each with a header (sender's address marked `email`, as
/// Gmail does) and a body.
private let conversation = #"""
    <div role="navigation" id="menu">Inbox Sent</div>
    <div role="main">
      <div role="list">
        <div role="listitem" id="m1">
          <div class="header"><span email="ann@example.com">Ann</span> <span>10:02</span></div>
          <div><div id="body1">First message body, long enough to be the body.</div></div>
        </div>
        <div role="listitem" id="m2">
          <div class="header"><span email="bob@example.com">Bob</span> <span>11:15</span></div>
          <div><div id="body2">Second message body, the newest one, also long.</div></div>
        </div>
      </div>
    </div>
    """#

@MainActor
private func selectText(_ page: TestPage, before: String = "") async throws -> (taken: Bool, selected: String) {
    let result =
        try await page.run(
            """
            \(before)
            window.getSelection().removeAllRanges();
            const event = new KeyboardEvent('keydown', { key: 'a', code: 'KeyA', metaKey: true, bubbles: true, cancelable: true });
            (document.activeElement || document.body).dispatchEvent(event);
            return [event.defaultPrevented, window.getSelection().toString().trim()];
            """) as? [Any]
    return (result?[0] as? Bool ?? false, result?[1] as? String ?? "")
}

@MainActor
@Suite(.serialized, .oneFocusedPageAtATime)
struct SelectMessageTextTests {
    @Test func selectsTheNewestMessagesBody() async throws {
        let page = try await TestPage(conversation, userScript: Scripts.gmailNav(enabled: false))
        let pressed = try await selectText(page)
        #expect(pressed.taken)
        #expect(pressed.selected == "Second message body, the newest one, also long.")
    }

    @Test func selectsTheBodyOfTheMessageClickedLast() async throws {
        let page = try await TestPage(conversation, userScript: Scripts.gmailNav(enabled: false))
        let pressed = try await selectText(
            page,
            before: """
                document.querySelector('#m1 .header span').dispatchEvent(new PointerEvent('pointerdown', { bubbles: true }));
                """)
        #expect(pressed.taken)
        #expect(pressed.selected == "First message body, long enough to be the body.")
    }

    @Test func typingIsLeftAlone() async throws {
        let page = try await TestPage(
            #"<input id="field" value="draft">"# + conversation,
            userScript: Scripts.gmailNav(enabled: false))
        #expect(try await selectText(page, before: "document.getElementById('field').focus();").taken == false)
    }

    @Test func withoutAConversationTheEditMenuDecides() async throws {
        let page = try await TestPage(
            #"<div role="main"><p>Settings</p></div>"#, userScript: Scripts.gmailNav(enabled: false))
        #expect(try await selectText(page).taken == false)
    }

    @Test func inTheReadingPaneAfterAClickThere() async throws {
        // The list and a conversation side by side: a click in the pane makes ⌘A select text.
        let html = selectableList.replacingOccurrences(
            of: #"<div id="pane" style="width:500px;height:400px">A message</div>"#,
            with:
                #"<div id="pane" style="width:500px;height:400px"><div role="list"><div role="listitem"><div><span email="a@b.c">A</span></div><div><div id="b">The pane's message body.</div></div></div></div></div>"#
        )
        let page = try await TestPage(html, userScript: Scripts.gmailNav(enabled: false))
        let pressed = try await selectText(
            page,
            before: "document.getElementById('b').dispatchEvent(new PointerEvent('pointerdown', { bubbles: true }));")
        #expect(pressed.taken)
        #expect(pressed.selected == "The pane's message body.")
    }
}

@MainActor
private func escape(_ page: TestPage, before: String = "") async throws -> (taken: Bool, ticked: Int) {
    let result =
        try await page.run(
            """
            \(before)
            await new Promise(r => setTimeout(r, 0));
            const event = new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', bubbles: true, cancelable: true });
            (document.activeElement || document.body).dispatchEvent(event);
            const ticked = [...document.querySelectorAll('#list [role=checkbox]')].filter(b => b.getAttribute('aria-checked') === 'true').length;
            return [event.defaultPrevented, ticked];
            """) as? [Any]
    return (result?[0] as? Bool ?? false, result?[1] as? Int ?? -1)
}

private let tickTwo =
    "[...document.querySelectorAll('#list [role=checkbox]')].slice(0, 2).forEach(b => b.setAttribute('aria-checked', 'true'));"

@MainActor
@Suite(.serialized, .oneFocusedPageAtATime)
struct ClearSelectionTests {
    @Test func escapeClearsTheTickedRows() async throws {
        let page = try await TestPage(selectableList, userScript: Scripts.gmailNav(enabled: false))
        let some = try await escape(page, before: tickTwo)
        #expect(some.taken && some.ticked == 0)
        _ = try await commandA(page)
        let all = try await escape(page)
        #expect(all.taken && all.ticked == 0)
    }

    @Test func aSponsoredRowsCheckboxIsntWaitedFor() async throws {
        for ticked in [false, true] {
            let sponsored =
                #"<tr class="sponsored"><td><span role="checkbox" aria-checked="\#(ticked)" style="display:block;width:20px;height:20px"></span></td><td>ad</td></tr>"#
            let html = selectableList.replacingOccurrences(
                of: #"<table role="grid" id="list" style="width:100%;border-collapse:collapse">"#,
                with: #"<table role="grid" id="list" style="width:100%;border-collapse:collapse">"# + sponsored)
            let page = try await TestPage(html, userScript: Scripts.gmailNav(enabled: false))
            let extra = ticked ? 1 : 0
            // Nothing ticked: Esc is Gmail's, whatever the sponsored row's box says (it ticked all).
            #expect(try await escape(page) == (false, extra))
            // ⌘A ticks the conversations, and again keeps them (a second press cleared them).
            #expect(try await commandA(page) == (true, 3 + extra))
            #expect(try await commandA(page) == (true, 3 + extra))
            #expect(try await escape(page) == (true, extra))
            try await Task.sleep(for: .milliseconds(100))
            #expect(page.messages.of(type: "actionFailed").isEmpty)
        }
    }

    @Test func withNothingTickedEscapeIsGmails() async throws {
        let page = try await TestPage(selectableList, userScript: Scripts.gmailNav(enabled: false))
        #expect(try await escape(page).taken == false)
    }

    @Test func anOpenMenuOrTypingKeepsTheSelection() async throws {
        let page = try await TestPage(
            selectableList + #"<div role="menu" id="menu" style="height:40px">Archive</div>"#,
            userScript: Scripts.gmailNav(enabled: false))
        let menu = try await escape(page, before: tickTwo)
        #expect(!menu.taken && menu.ticked == 2)
        let typing = try await escape(
            page, before: "document.getElementById('menu').remove(); document.getElementById('search').focus();")
        #expect(!typing.taken && typing.ticked == 2)
    }

    @Test func theKeyboardDoesntStayOnGmailsSelectButton() async throws {
        let page = try await TestPage(selectableList, userScript: Scripts.gmailNav(enabled: false))
        let focused = "return document.activeElement === document.getElementById('select')"
        #expect(try await commandA(page).ticked == 3)
        #expect(try await page.run(focused) as? Bool == false)
        #expect(try await escape(page).ticked == 0)
        #expect(try await page.run(focused) as? Bool == false)
        // Where the keyboard was before is kept.
        _ = try await commandA(page)
        let refocused =
            try await page.run(
                """
                const area = document.getElementById('area'); area.tabIndex = 0; area.focus();
                document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true }));
                return document.activeElement === area
                """) as? Bool
        #expect(refocused == true)
    }

    /// Gmail keeps closed menus and dialogs in the page, some off screen or invisible.
    @Test(arguments: [
        "visibility:hidden", "opacity:0", "position:absolute;top:-9999px", "display:none",
    ])
    func aMenuNoOneSeesDoesntStopIt(style: String) async throws {
        let page = try await TestPage(
            selectableList + #"<div role="dialog" style="height:40px;width:200px;\#(style)">Card</div>"#,
            userScript: Scripts.gmailNav(enabled: false))
        let pressed = try await escape(page, before: tickTwo)
        #expect(pressed.taken && pressed.ticked == 0)
    }

    @Test func modifiedEscapeIsLeftAlone() async throws {
        let page = try await TestPage(selectableList, userScript: Scripts.gmailNav(enabled: false))
        let taken =
            try await page.run(
                tickTwo + """
                    const e = new KeyboardEvent('keydown', { key: 'Escape', metaKey: true, bubbles: true, cancelable: true });
                    document.body.dispatchEvent(e); return e.defaultPrevented;
                    """) as? Bool
        #expect(taken == false)
    }
}

// MARK: Actions that didn't work

@MainActor
@Suite(.serialized, .oneFocusedPageAtATime)
struct ActionFailureTests {
    /// The list without Gmail's select-all checkbox (as if Gmail had changed it beyond recognition).
    private let withoutTheBox = selectableList.replacingOccurrences(
        of:
            #"<span role="checkbox" id="all" aria-checked="false" style="display:block;width:20px;height:20px"></span>"#,
        with: ""
    )
    .replacingOccurrences(
        of: "document.getElementById('all').addEventListener('mousedown'",
        with: "document.body.addEventListener('nothing'"
    )
    .replacingOccurrences(
        of: "document.getElementById('all').addEventListener('click'", with: "document.body.addEventListener('nothing'")

    private func failures(_ page: TestPage) -> [String] {
        page.messages.of(type: "actionFailed").map {
            "\($0["action"] as? String ?? "?"):\($0["reason"] as? String ?? "?")"
        }
    }

    private func nav(_ page: TestPage, _ call: String) async throws -> Any? {
        try await page.webView.callAsyncJavaScript(
            "return await window.__mailDeskNav.\(call)", arguments: [:], in: nil, contentWorld: .gmailNav)
    }

    @Test func selectAllAndEscapeSayWhenGmailsCheckboxIsGone() async throws {
        let page = try await TestPage(withoutTheBox, userScript: Scripts.gmailNav(enabled: false))
        #expect(try await commandA(page).taken == false)
        #expect(try await escape(page, before: tickTwo).taken == false)
        try await Task.sleep(for: .milliseconds(200))
        #expect(failures(page) == ["selectAll:notFound", "clearSelection:notFound"])
    }

    @Test func selectAllAndEscapeSayWhenTheyWorked() async throws {
        let page = try await TestPage(selectableList, userScript: Scripts.gmailNav(enabled: false))
        #expect(try await commandA(page).taken)
        #expect(try await escape(page).taken)
        try await Task.sleep(for: .milliseconds(200))
        #expect(
            page.messages.of(type: "actionDone").compactMap { $0["action"] as? String } == [
                "selectAll", "clearSelection",
            ])
        #expect(failures(page).isEmpty)
    }

    @Test func markingReadSaysSoOnlyWhenSomethingIsTicked() async throws {
        let page = try await TestPage(selectableList, userScript: Scripts.gmailNav(enabled: false))
        // Nothing ticked: Gmail offers neither button, and nothing went wrong.
        #expect(try await nav(page, "toggleRead()") as? String == "not found")
        try await page.run(tickTwo)
        #expect(try await nav(page, "toggleRead()") as? String == "not found")
        try await Task.sleep(for: .milliseconds(200))
        #expect(failures(page) == ["toggleRead:notFound"])
    }

    @Test func searchSaysWhenThereIsNoField() async throws {
        let page = try await TestPage(
            #"<div role="main"><input id="to" name="to" aria-label="To"></div>"#,
            userScript: Scripts.gmailNav(enabled: false))
        #expect(try await nav(page, "focusSearch()") as? String == "not found")
        try await Task.sleep(for: .milliseconds(200))
        #expect(failures(page) == ["focusSearch:notFound"])
    }

    @Test func turningAPageSaysWhenThereIsNoPager() async throws {
        let page = try await TestPage(
            #"<div role="main"><div style="overflow:auto;height:300px"><table role="grid"><tr><td>row</td></tr></table></div></div>"#,
            userScript: Scripts.gmailNav(enabled: false))
        #expect(try await nav(page, "turnPage(true)") as? String == "not found")
        try await Task.sleep(for: .milliseconds(200))
        #expect(failures(page) == ["turnPage:notFound"])
    }
}

// MARK: X on a conversation

/// A mail list whose rows take the keyboard and whose checkboxes tick on a click, as Gmail's do
/// (Gmail moves the keyboard to the checkbox it pressed). `box` puts other checkboxes in a row.
func tickableList(box: String = "", rows count: Int = 3) -> String {
    let rows = (1...count).map {
        #"<tr role="row" id="r\#($0)" tabindex="-1"><td><div role="checkbox" tabindex="-1" aria-checked="false" style="width:20px;height:20px"></div>\#(box)</td><td>row</td></tr>"#
    }
    return #"""
        <input id="search">
        <div role="main" style="position:absolute;left:250px;top:60px;width:800px;height:500px">
          <div style="height:40px">toolbar</div>
          <div style="height:300px;overflow-y:auto">
            <table role="grid" id="list" style="width:100%">\#(rows.joined())</table>
          </div>
        </div>
        <script>
          for (const b of document.querySelectorAll('#list [role=checkbox]')) {
            b.addEventListener('mousedown', () => b.focus());
            b.addEventListener('click', () => b.setAttribute('aria-checked', String(b.getAttribute('aria-checked') !== 'true')));
          }
        </script>
        """#
}

/// Presses X where the keyboard is (after `before`); whether MailDesk took it, the rows
/// ticked (by id) and where the keyboard is.
@MainActor
private func pressX(_ page: TestPage, before: String = "", repeated: Bool = false) async throws -> (
    taken: Bool, ticked: [String], focused: String
) {
    let result =
        try await page.run(
            """
            \(before)
            const event = new KeyboardEvent('keydown', { key: 'x', code: 'KeyX', repeat: \(repeated), bubbles: true, cancelable: true });
            (document.activeElement || document.body).dispatchEvent(event);
            const ticked = [...document.querySelectorAll('#list tr')]
              .filter(r => r.querySelector('[role=checkbox]')?.getAttribute('aria-checked') === 'true').map(r => r.id);
            return [event.defaultPrevented, ticked, document.activeElement.id || document.activeElement.tagName];
            """) as? [Any]
    return (result?[0] as? Bool ?? false, result?[1] as? [String] ?? [], result?[2] as? String ?? "")
}

@MainActor
@Suite(.serialized, .oneFocusedPageAtATime)
struct ToggleRowTests {
    /// The page once its list is drawn: drawn, the list's first row takes the keyboard, which
    /// on a slow machine (CI) came after the test had put it on another row.
    private func drawnPage(_ html: String) async throws -> TestPage {
        let page = try await TestPage(html, userScript: Scripts.gmailNav(enabled: false))
        #expect(try await page.wait { page.messages.of(type: "drawn").count == 1 })
        try await Task.sleep(for: .milliseconds(100))
        return page
    }

    private func failures(_ page: TestPage) -> [String] {
        page.messages.of(type: "actionFailed").map {
            "\($0["action"] as? String ?? "?"):\($0["reason"] as? String ?? "?")"
        }
    }

    @Test func xTicksAndUnticksTheFocusedConversation() async throws {
        let page = try await drawnPage(tickableList())
        let ticked = try await pressX(page, before: "document.getElementById('r2').focus();")
        #expect(ticked.taken && ticked.ticked == ["r2"])
        // The keyboard stays on the row, so the next X unticks it.
        #expect(ticked.focused == "r2")
        let unticked = try await pressX(page)
        #expect(unticked.taken && unticked.ticked.isEmpty && unticked.focused == "r2")
        try await Task.sleep(for: .milliseconds(200))
        #expect(failures(page).isEmpty)
        // The tutorial hears of it.
        #expect(
            page.messages.of(type: "actionDone").compactMap { $0["action"] as? String } == ["toggleRow", "toggleRow"])
    }

    @Test func heldDownItTogglesOnce() async throws {
        let page = try await drawnPage(tickableList())
        _ = try await pressX(page, before: "document.getElementById('r1').focus();")
        let held = try await pressX(page, repeated: true)
        #expect(held.taken && held.ticked == ["r1"])
    }

    @Test func elsewhereXIsGmails() async throws {
        let page = try await drawnPage(tickableList())
        // Nothing focused, typing, or on the checkbox itself.
        #expect(try await pressX(page, before: "document.activeElement.blur();").taken == false)
        #expect(try await pressX(page, before: "document.getElementById('search').focus();").taken == false)
        let onBox = try await pressX(page, before: "document.querySelector('#r1 [role=checkbox]').focus();")
        #expect(!onBox.taken && onBox.ticked.isEmpty)
        let modified =
            try await page.run(
                """
                document.getElementById('r1').focus();
                const event = new KeyboardEvent('keydown', { key: 'X', shiftKey: true, bubbles: true, cancelable: true });
                document.activeElement.dispatchEvent(event);
                return event.defaultPrevented;
                """) as? Bool
        #expect(modified == false)
        try await Task.sleep(for: .milliseconds(200))
        #expect(failures(page).isEmpty)
    }

    @Test func aRowWithoutOneCheckboxIsLeftAloneAndSaysWhy() async throws {
        let none = try await TestPage(
            tickableList().replacingOccurrences(of: #"role="checkbox""#, with: #"role="img""#),
            userScript: Scripts.gmailNav(enabled: false))
        #expect(try await pressX(none, before: "document.getElementById('r1').focus();").taken == false)
        let two = try await TestPage(
            tickableList(box: #"<div role="checkbox" aria-checked="false"></div>"#),
            userScript: Scripts.gmailNav(enabled: false))
        let pressed = try await pressX(two, before: "document.getElementById('r1').focus();")
        #expect(!pressed.taken && pressed.ticked.isEmpty)
        try await Task.sleep(for: .milliseconds(200))
        #expect(failures(none) == ["toggleRow:notFound"])
        #expect(failures(two) == ["toggleRow:ambiguous"])
    }

    @Test func aCheckboxThatDoesNothingSaysSo() async throws {
        let page = try await TestPage(
            tickableList().replacingOccurrences(of: "b.addEventListener('click'", with: "b.addEventListener('nothing'"),
            userScript: Scripts.gmailNav(enabled: false))
        #expect(try await pressX(page, before: "document.getElementById('r1').focus();").taken == false)
        try await Task.sleep(for: .milliseconds(200))
        #expect(failures(page) == ["toggleRow:noEffect"])
    }
}

/// Presses ⇧↓ (or ⇧↑) where the keyboard is (after `before`); whether MailDesk took it, the
/// rows ticked and where the keyboard is.
@MainActor
private func shiftArrow(_ page: TestPage, down: Bool, command: Bool = false, before: String = "") async throws -> (
    taken: Bool, ticked: [String], focused: String
) {
    let key = down ? "ArrowDown" : "ArrowUp"
    let result =
        try await page.run(
            """
            \(before)
            const event = new KeyboardEvent('keydown', { key: '\(key)', shiftKey: true, metaKey: \(command), bubbles: true, cancelable: true });
            (document.activeElement || document.body).dispatchEvent(event);
            const ticked = [...document.querySelectorAll('#list tr')]
              .filter(r => r.querySelector('[role=checkbox]')?.getAttribute('aria-checked') === 'true').map(r => r.id);
            return [event.defaultPrevented, ticked, document.activeElement.id || document.activeElement.tagName];
            """) as? [Any]
    return (result?[0] as? Bool ?? false, result?[1] as? [String] ?? [], result?[2] as? String ?? "")
}

@MainActor
@Suite(.serialized, .oneFocusedPageAtATime)
struct TickRangeTests {
    private func failures(_ page: TestPage) -> [String] {
        page.messages.of(type: "actionFailed").map {
            "\($0["action"] as? String ?? "?"):\($0["reason"] as? String ?? "?")"
        }
    }

    @Test func shiftDownTicksTheNextRowAndMovesThere() async throws {
        let page = try await TestPage(tickableList(), userScript: Scripts.gmailNav(enabled: false))
        _ = try await pressX(page, before: "document.getElementById('r1').focus();")
        let once = try await shiftArrow(page, down: true)
        #expect(once.taken && once.ticked == ["r1", "r2"] && once.focused == "r2")
        let twice = try await shiftArrow(page, down: true)
        #expect(twice.taken && twice.ticked == ["r1", "r2", "r3"] && twice.focused == "r3")
        // The last row: nothing below, the keyboard stays.
        let end = try await shiftArrow(page, down: true)
        #expect(end.taken && end.ticked == ["r1", "r2", "r3"] && end.focused == "r3")
        try await Task.sleep(for: .milliseconds(200))
        #expect(failures(page).isEmpty)
        #expect(page.messages.of(type: "actionDone").compactMap { $0["action"] as? String }.last == "tickRange")
    }

    @Test func shiftUpAfterShiftDownUnticksTheLastRow() async throws {
        let page = try await TestPage(tickableList(rows: 5), userScript: Scripts.gmailNav(enabled: false))
        _ = try await shiftArrow(page, down: true, before: "document.getElementById('r2').focus();")
        let extended = try await shiftArrow(page, down: true)
        #expect(extended.ticked == ["r2", "r3", "r4"] && extended.focused == "r4")
        let back = try await shiftArrow(page, down: false)
        #expect(back.taken && back.ticked == ["r2", "r3"] && back.focused == "r3")
        let anchor = try await shiftArrow(page, down: false)
        #expect(anchor.taken && anchor.ticked == ["r2"] && anchor.focused == "r2")
        // Past the anchor the run grows upward; the anchor stays ticked.
        let above = try await shiftArrow(page, down: false)
        #expect(above.taken && above.ticked == ["r1", "r2"] && above.focused == "r1")
        let down = try await shiftArrow(page, down: true)
        #expect(down.taken && down.ticked == ["r2"] && down.focused == "r2")
        // The tutorial ticks off each way.
        try await Task.sleep(for: .milliseconds(200))
        let ticks = page.messages.of(type: "actionDone").filter { $0["action"] as? String == "tickRange" }
        #expect(ticks.map { $0["backward"] as? Bool ?? false } == [false, false, true, true, true, false])
    }

    @Test func anotherRowFocusedStartsANewRunAndClearsTheOldOne() async throws {
        let page = try await TestPage(tickableList(rows: 5), userScript: Scripts.gmailNav(enabled: false))
        _ = try await shiftArrow(page, down: true, before: "document.getElementById('r1').focus();")
        // The plain arrows (here: focus) to another row; ⇧↑ there starts a run of its own.
        let fresh = try await shiftArrow(page, down: false, before: "document.getElementById('r5').focus();")
        #expect(fresh.taken && fresh.ticked == ["r4", "r5"] && fresh.focused == "r4")
    }

    @Test func withCommandTheRowsTickedBeforeStay() async throws {
        let page = try await TestPage(tickableList(rows: 5), userScript: Scripts.gmailNav(enabled: false))
        _ = try await shiftArrow(page, down: true, before: "document.getElementById('r1').focus();")
        let kept = try await shiftArrow(
            page, down: false, command: true, before: "document.getElementById('r5').focus();")
        #expect(kept.taken && kept.ticked == ["r1", "r2", "r4", "r5"] && kept.focused == "r4")
        // Shrinking with ⌘ unticks only the run's end.
        let back = try await shiftArrow(page, down: true, command: true)
        #expect(back.taken && back.ticked == ["r1", "r2", "r5"] && back.focused == "r5")
        // Without ⌘ again: only the run (r5) is left.
        let plain = try await shiftArrow(page, down: false)
        #expect(plain.taken && plain.ticked == ["r4", "r5"] && plain.focused == "r4")
    }

    @Test func xTickedRowsAreClearedByAPlainRun() async throws {
        let page = try await TestPage(tickableList(rows: 5), userScript: Scripts.gmailNav(enabled: false))
        _ = try await pressX(page, before: "document.getElementById('r1').focus();")
        let run = try await shiftArrow(page, down: true, before: "document.getElementById('r3').focus();")
        #expect(run.taken && run.ticked == ["r3", "r4"])
    }

    @Test func gmailsCursorFollowsTheKeyboard() async throws {
        // Gmail's cursor (its blue bar) goes to the row whose checkbox was pressed last.
        let html = tickableList(rows: 4).replacingOccurrences(
            of: "b.addEventListener('mousedown', () => b.focus());",
            with:
                "b.addEventListener('mousedown', () => { b.focus(); document.body.dataset.cursor = b.closest('tr').id; });"
        )
        let page = try await TestPage(html, userScript: Scripts.gmailNav(enabled: false))
        let cursor = "return document.body.dataset.cursor"
        _ = try await shiftArrow(page, down: true, before: "document.getElementById('r1').focus();")
        _ = try await shiftArrow(page, down: true)
        #expect(try await page.run(cursor) as? String == "r3")
        // Back toward the anchor: r3 is unticked, the cursor goes to r2 (still ticked).
        let back = try await shiftArrow(page, down: false)
        #expect(back.ticked == ["r1", "r2"] && back.focused == "r2")
        #expect(try await page.run(cursor) as? String == "r2")
        // On over a row ticked before (with ⌘ keeping it): the cursor comes along too.
        _ = try await page.run("document.querySelector('#r4 [role=checkbox]').setAttribute('aria-checked', 'true');")
        _ = try await shiftArrow(page, down: true, command: true)
        _ = try await shiftArrow(page, down: true, command: true)
        #expect(try await page.run(cursor) as? String == "r4")
    }

    @Test func elsewhereShiftArrowsAreGmails() async throws {
        let page = try await TestPage(tickableList(), userScript: Scripts.gmailNav(enabled: false))
        #expect(try await shiftArrow(page, down: true).taken == false)
        let typing = try await shiftArrow(page, down: true, before: "document.getElementById('search').focus();")
        #expect(!typing.taken && typing.ticked.isEmpty)
        let plain =
            try await page.run(
                """
                document.getElementById('r1').focus();
                const event = new KeyboardEvent('keydown', { key: 'ArrowDown', bubbles: true, cancelable: true });
                document.activeElement.dispatchEvent(event);
                return event.defaultPrevented;
                """) as? Bool
        #expect(plain == false)
    }

    @Test func aRowWithoutOneCheckboxStopsItAndSaysWhy() async throws {
        let html = tickableList().replacingOccurrences(
            of: #"<tr role="row" id="r2" tabindex="-1"><td><div role="checkbox""#,
            with: #"<tr role="row" id="r2" tabindex="-1"><td><div role="img""#)
        let page = try await TestPage(html, userScript: Scripts.gmailNav(enabled: false))
        let pressed = try await shiftArrow(page, down: true, before: "document.getElementById('r1').focus();")
        #expect(!pressed.taken && pressed.focused == "r1")
        try await Task.sleep(for: .milliseconds(200))
        #expect(failures(page) == ["tickRange:notFound"])
    }
}

// MARK: Sections of the list

/// Gmail's "Unread first" inbox: a grid per section (unread, everything else), each with its own
/// rows, under one toolbar checkbox that clears every section's ticks, or ticks them all.
private let sectionedList = #"""
    <div role="main" style="position:absolute;left:250px;top:60px;width:800px;height:600px">
      <div style="display:flex;align-items:center;height:40px">
        <div role="button" id="select" aria-label="Select" aria-haspopup="true" style="display:flex">
          <span role="checkbox" id="all" aria-checked="false" style="display:block;width:20px;height:20px"></span>
        </div>
      </div>
      <div style="height:500px;overflow-y:auto">
        <div>Unread</div>
        <table role="grid" style="width:100%">
          <tr role="row" id="u1" tabindex="-1"><td><div role="checkbox" aria-checked="false" style="width:20px;height:20px"></div></td><td>row</td></tr>
          <tr role="row" id="u2" tabindex="-1"><td><div role="checkbox" aria-checked="false" style="width:20px;height:20px"></div></td><td>row</td></tr>
        </table>
        <div>Everything else</div>
        <table role="grid" style="width:100%">
          <tr role="row" id="e1" tabindex="-1"><td><div role="checkbox" aria-checked="false" style="width:20px;height:20px"></div></td><td>row</td></tr>
          <tr role="row" id="e2" tabindex="-1"><td><div role="checkbox" aria-checked="false" style="width:20px;height:20px"></div></td><td>row</td></tr>
        </table>
      </div>
    </div>
    <script>
      const boxes = () => [...document.querySelectorAll('[role=grid] [role=checkbox]')];
      const sync = () => {
        const ticked = boxes().filter(b => b.getAttribute('aria-checked') === 'true').length;
        document.getElementById('all').setAttribute('aria-checked', ticked === 0 ? 'false' : ticked === boxes().length ? 'true' : 'mixed');
      };
      for (const grid of document.querySelectorAll('[role=grid]'))
        new MutationObserver(sync).observe(grid, { subtree: true, attributeFilter: ['aria-checked'] });
      for (const b of boxes()) {
        b.addEventListener('mousedown', () => b.focus());
        b.addEventListener('click', () => { b.setAttribute('aria-checked', String(b.getAttribute('aria-checked') !== 'true')); sync(); });
      }
      document.getElementById('all').addEventListener('click', () => {
        const none = boxes().every(b => b.getAttribute('aria-checked') === 'false');
        boxes().forEach(b => b.setAttribute('aria-checked', String(none)));
        sync();
      });
    </script>
    """#

@MainActor
@Suite(.serialized, .oneFocusedPageAtATime)
struct ListSectionTests {
    /// Presses `key` (with Shift if `shift`) where the keyboard is, after `before`; whether
    /// MailDesk took it, the rows ticked and where the keyboard is.
    private func press(_ page: TestPage, _ key: String, shift: Bool = false, before: String = "") async throws -> (
        taken: Bool, ticked: [String], focused: String
    ) {
        let result =
            try await page.run(
                """
                \(before)
                await new Promise(r => setTimeout(r, 0));
                const event = new KeyboardEvent('keydown', { key: '\(key)', shiftKey: \(shift), bubbles: true, cancelable: true });
                (document.activeElement || document.body).dispatchEvent(event);
                const ticked = [...document.querySelectorAll('[role=grid] tr')]
                  .filter(r => r.querySelector('[role=checkbox]').getAttribute('aria-checked') === 'true').map(r => r.id);
                return [event.defaultPrevented, ticked, document.activeElement.id || document.activeElement.tagName];
                """) as? [Any]
        return (result?[0] as? Bool ?? false, result?[1] as? [String] ?? [], result?[2] as? String ?? "")
    }

    @Test func xWorksInEverySection() async throws {
        let page = try await TestPage(sectionedList, userScript: Scripts.gmailNav(enabled: false))
        let pressed = try await press(page, "x", before: "document.getElementById('e2').focus();")
        #expect(pressed.taken && pressed.ticked == ["e2"] && pressed.focused == "e2")
    }

    @Test func shiftArrowsGoOnIntoTheNextSection() async throws {
        let page = try await TestPage(sectionedList, userScript: Scripts.gmailNav(enabled: false))
        let down = try await press(page, "ArrowDown", shift: true, before: "document.getElementById('u2').focus();")
        #expect(down.taken && down.ticked == ["u2", "e1"] && down.focused == "e1")
        let further = try await press(page, "ArrowDown", shift: true)
        #expect(further.taken && further.ticked == ["u2", "e1", "e2"] && further.focused == "e2")
    }

    @Test func escapeAndCommandASeeEverySection() async throws {
        let page = try await TestPage(sectionedList, userScript: Scripts.gmailNav(enabled: false))
        // Ticked only in the second section: Esc still clears.
        let cleared = try await press(
            page, "Escape",
            before: "document.getElementById('e1').focus();" + """
                document.querySelector('#e1 [role=checkbox]').setAttribute('aria-checked', 'true');
                """)
        #expect(cleared.taken && cleared.ticked.isEmpty)
        // The first section all ticked isn't all: ⌘A ticks the second too.
        let all =
            try await page.run(
                """
                document.querySelectorAll('#u1 [role=checkbox], #u2 [role=checkbox]').forEach(b => b.setAttribute('aria-checked', 'true'));
                await new Promise(r => setTimeout(r, 0));
                const event = new KeyboardEvent('keydown', { key: 'a', code: 'KeyA', metaKey: true, bubbles: true, cancelable: true });
                document.body.dispatchEvent(event);
                return [...document.querySelectorAll('[role=grid] [role=checkbox]')].filter(b => b.getAttribute('aria-checked') === 'true').length;
                """) as? Int
        #expect(all == 4)
    }
}

// MARK: ⌘L, and a folder opened from the sidebar

@MainActor
@Suite(.serialized, .oneFocusedPageAtATime)
struct FocusMailListTests {
    /// A key of the user's, as before moving the keyboard: ends the hold on the row ⌘L went to.
    private let userTurn = "document.body.dispatchEvent(new KeyboardEvent('keydown', { key: 'Shift', bubbles: true }));"

    private func focusList(_ page: TestPage) async throws -> String? {
        try await page.webView.callAsyncJavaScript(
            "return window.__mailDeskNav.focusMailList()", arguments: [:],
            in: nil, contentWorld: .gmailNav) as? String
    }

    private let list = #"""
        <div role="main" style="position:absolute;left:250px;top:60px;width:800px;height:500px">
          <div style="height:40px">toolbar</div>
          <div id="area" style="height:300px;overflow-y:auto">
            <table role="grid" id="list" style="width:100%;border-collapse:collapse">
              \#((1...30).map { #"<tr role="row" id="r\#($0)" tabindex="-1" style="height:40px"><td>row</td></tr>"# }.joined())
            </table>
          </div>
        </div>
        """#

    @Test func theFirstConversationGetsTheKeyboard() async throws {
        let page = try await TestPage(list, userScript: Scripts.gmailNav(enabled: false))
        #expect(try await focusList(page) == "ok")
        #expect(try await page.run("return document.activeElement.id") as? String == "r1")
    }

    /// The row with the keyboard is outlined, apart from Gmail's cursor, which stays when the
    /// keyboard leaves. (Windowless, the page never has the keyboard, so :focus-within itself
    /// can't match here: the rule's rows are checked without it.)
    @Test func theRowWithTheKeyboardIsOutlined() async throws {
        let page = try await TestPage(list, userScript: Scripts.gmailNav(enabled: false))
        let result =
            try await page.run(
                """
                const style = document.querySelector('style[data-maildesk="keyboardRow"]');
                const rule = style && style.sheet.cssRules[0];
                if (!rule) return 'no rule';
                const rows = rule.selectorText.replaceAll(':focus-within', '');
                return [
                  document.getElementById('r1').matches(rows),
                  document.getElementById('area').matches(rows),
                  rule.selectorText.split(',').every(s => s.trim().endsWith(':focus-within')),
                  rule.style.getPropertyValue('box-shadow').includes('rgb(77, 144, 240)'),
                  rule.style.getPropertyPriority('box-shadow'),
                ].join(' ');
                """) as? String
        #expect(result == "true false true true important")
    }

    /// Gmail moved the keyboard to the row above a moment after ⌘L: for a moment it is put
    /// back, until the user presses a key or clicks.
    /// The list drawn takes the keyboard to its first row, unless it is on a row already: on
    /// a slow page the user got there first.
    @Test func aRowReachedBeforeTheListIsDrawnKeepsTheKeyboard() async throws {
        let page = try await TestPage(list, userScript: Scripts.gmailNav(enabled: false))
        try await page.run("document.getElementById('r3').focus();")
        #expect(try await page.wait { page.messages.of(type: "drawn").count == 1 })
        try await Task.sleep(for: .milliseconds(100))
        #expect(try await page.run("return document.activeElement.id") as? String == "r3")
    }

    @Test func theRowItWentToIsKeptForAMoment() async throws {
        let page = try await TestPage(list, userScript: Scripts.gmailNav(enabled: false))
        let active = "return document.activeElement.id"
        try await page.run(userTurn + "document.getElementById('r3').focus(); document.activeElement.blur();")
        #expect(try await focusSelected(page) == "ok")
        try await page.run("document.getElementById('r5').focus();")
        #expect(try await page.run(active) as? String == "r3")
        // A key of the user's ends it.
        try await page.run(userTurn + "document.getElementById('r5').focus();")
        #expect(try await page.run(active) as? String == "r5")
        // As does time.
        try await page.run("document.activeElement.blur();")
        #expect(try await focusSelected(page) == "ok")
        try await Task.sleep(for: .milliseconds(1700))
        try await page.run("document.getElementById('r2').focus();")
        #expect(try await page.run(active) as? String == "r2")
        // Only after ⌘L: the list's first row, given the keyboard as the list is drawn, isn't held.
        #expect(try await focusList(page) == "ok")
        try await page.run("document.getElementById('r6').focus();")
        #expect(try await page.run(active) as? String == "r6")
    }

    @Test func scrolledItIsTheFirstOneOnScreen() async throws {
        let page = try await TestPage(list, userScript: Scripts.gmailNav(enabled: false))
        _ = try await page.webView.callAsyncJavaScript(
            """
            document.getElementById('area').scrollTop = 200;
            return window.__mailDeskNav.focusMailList()
            """, arguments: [:], in: nil, contentWorld: .gmailNav)
        #expect(try await page.run("return document.activeElement.id") as? String == "r6")
        // Where the list was is kept.
        #expect(try await page.run("return document.getElementById('area').scrollTop") as? Int == 200)
    }

    @Test func rowsWithoutTabindexGetOne() async throws {
        let page = try await TestPage(
            list.replacingOccurrences(of: #" tabindex="-1""#, with: ""),
            userScript: Scripts.gmailNav(enabled: false))
        #expect(try await focusList(page) == "ok")
        #expect(try await page.run("return document.activeElement.id") as? String == "r1")
    }

    /// Gmail's inbox tabs: the list of the tab clicked takes the keyboard once drawn.
    private let tabs = #"""
        <div role="main" style="position:absolute;left:250px;top:60px;width:800px;height:500px">
          <div role="tablist" style="height:40px">
            <div role="tab" id="primary" tabindex="0" aria-selected="true">Primary</div>
            <div role="tab" id="promotions" tabindex="-1" aria-selected="false">Promotions</div>
          </div>
          <div id="area" style="height:300px;overflow-y:auto">
            <table role="grid" id="list" style="width:100%;border-collapse:collapse">
              \#((1...3).map { #"<tr role="row" id="r\#($0)" tabindex="-1" style="height:40px"><td>row</td></tr>"# }.joined())
            </table>
          </div>
        </div>
        <input id="field">
        <script>
          // As Gmail: the tab takes the keyboard, and its list comes a moment later.
          for (const tab of document.querySelectorAll('[role=tab]')) tab.addEventListener('click', () => {
            tab.focus();
            if (tab.getAttribute('aria-selected') === 'true') return;
            document.querySelectorAll('[role=tab]').forEach(t => t.setAttribute('aria-selected', t === tab));
            setTimeout(() => {
              document.getElementById('list').innerHTML = [1, 2].map(n =>
                `<tr role="row" id="${tab.id}${n}" tabindex="-1" style="height:40px"><td>row</td></tr>`).join('');
            }, 200);
          });
        </script>
        """#

    @Test func aTabsListTakesTheKeyboardOnceDrawn() async throws {
        let page = try await TestPage(tabs, userScript: Scripts.gmailNav(enabled: false))
        #expect(try await page.wait { page.messages.of(type: "drawn").count == 1 })
        try await page.run("document.getElementById('promotions').click();")
        #expect(try await page.wait { try await focused(page) == "promotions1" })
        // The tab shown, clicked again: its list at once.
        try await page.run("document.getElementById('promotions').click();")
        #expect(try await focused(page) == "promotions1")
        // The user went elsewhere before the list came: left there.
        try await page.run(
            "document.getElementById('primary').click(); document.getElementById('field').focus();")
        try await Task.sleep(for: .milliseconds(600))
        #expect(try await focused(page) == "field")
    }

    private func focusSelected(_ page: TestPage) async throws -> String? {
        try await page.webView.callAsyncJavaScript(
            "return window.__mailDeskNav.focusMailList(true)", arguments: [:],
            in: nil, contentWorld: .gmailNav) as? String
    }

    private func focused(_ page: TestPage) async throws -> String? {
        try await page.run("return document.activeElement.id") as? String
    }

    @Test func commandLGoesBackToTheConversationTheKeyboardWasOn() async throws {
        let page = try await TestPage(list, userScript: Scripts.gmailNav(enabled: false))
        // The keyboard was on a row, then went elsewhere (the sidebar, a field).
        try await page.run("document.getElementById('r4').focus(); document.activeElement.blur();")
        #expect(try await focusSelected(page) == "ok")
        #expect(try await focused(page) == "r4")
        // Scrolled away, it is brought into view.
        // (The user moves it: a key or a click, which ends the hold on the row ⌘L went to.)
        try await page.run(
            userTurn + "document.getElementById('r30').focus(); document.getElementById('area').scrollTop = 0;")
        #expect(try await focusSelected(page) == "ok")
        #expect(try await focused(page) == "r30")
        #expect(try await page.run("return document.getElementById('area').scrollTop") as? Int ?? 0 > 0)
        // A row no longer listed (Gmail redrew the list) isn't gone back to.
        try await page.run("document.getElementById('r30').remove(); document.getElementById('area').scrollTop = 0;")
        #expect(try await focusSelected(page) == "ok")
        #expect(try await focused(page) == "r1")
    }

    @Test func otherwiseGmailsSelectedOrTheFirstTickedConversation() async throws {
        let ticked = list.replacingOccurrences(
            of: #"<tr role="row" id="r7" tabindex="-1" style="height:40px"><td>row</td></tr>"#,
            with:
                #"<tr role="row" id="r7" style="height:40px"><td><div role="checkbox" aria-checked="true"></div></td></tr>"#
        )
        let page = try await TestPage(ticked, userScript: Scripts.gmailNav(enabled: false))
        #expect(try await focusSelected(page) == "ok")
        #expect(try await focused(page) == "r7")
        let marked = try await TestPage(
            ticked.replacingOccurrences(of: #"id="r9""#, with: #"id="r9" aria-selected="true""#),
            userScript: Scripts.gmailNav(enabled: false))
        #expect(try await focusSelected(marked) == "ok")
        #expect(try await focused(marked) == "r9")
    }

    @Test func aFolderOpenedFromTheSidebarPutsTheKeyboardOnItsFirstConversation() async throws {
        // Gmail draws the folder's list a moment after the address changes.
        let page = try await TestPage(
            list + #"""
                <script>
                  window.addEventListener('hashchange', () => setTimeout(() => {
                    document.getElementById('list').innerHTML =
                      '<tr role="row" id="s1" style="height:40px"><td>row</td></tr><tr role="row" id="s2" style="height:40px"><td>row</td></tr>';
                  }, 300));
                </script>
                """#, userScript: Scripts.gmailNav(enabled: false))
        try await page.run("document.getElementById('r4').focus()")
        let result =
            try await page.webView.callAsyncJavaScript(
                "return await window.__mailDeskNav.openFolder('#sent', true)", arguments: [:],
                in: nil, contentWorld: .gmailNav) as? String
        #expect(result == "ok")
        #expect(try await focused(page) == "s1")
        #expect(try await page.run("return location.hash") as? String == "#sent")
    }

    /// Gmail's ↑ ↓ move its own cursor (from where it is, not from the focused row) and draw
    /// its focus there; the keyboard is brought to the row that way, so Gmail's style shows.
    @Test(arguments: [0, 5])
    func gmailsCursorIsBroughtToTheRow(cursorAt: Int) async throws {
        let gmailKeys = #"""
            <script>
              let cursor = \#(cursorAt);
              const rows = () => [...document.querySelectorAll('#list tr')];
              const show = () => rows().forEach((r, i) => r.classList.toggle('cursor', i === cursor));
              document.addEventListener('keydown', e => {
                if (e.key !== 'ArrowUp' && e.key !== 'ArrowDown') return;
                cursor = Math.max(0, Math.min(rows().length - 1, cursor + (e.key === 'ArrowUp' ? -1 : 1)));
                show();
                rows()[cursor].focus();
                e.preventDefault();
              });
            </script>
            """#
        let page = try await TestPage(list + gmailKeys, userScript: Scripts.gmailNav(enabled: false))
        #expect(try await focusList(page) == "ok")
        #expect(try await focused(page) == "r1")
        #expect(try await page.run("return document.querySelector('.cursor').id") as? String == "r1")
        // ⌘L back to a row further down: the cursor goes along.
        try await page.run(userTurn + "document.getElementById('r4').focus(); document.activeElement.blur();")
        #expect(try await focusSelected(page) == "ok")
        #expect(try await page.run("return document.querySelector('.cursor').id") as? String == "r4")
    }

    @Test func withoutAListNothingIsFocused() async throws {
        let page = try await TestPage(
            #"<div role="main"><div role="list"><div role="listitem">A message</div></div></div>"#,
            userScript: Scripts.gmailNav(enabled: false))
        #expect(try await focusList(page) == "no list")
        let empty = try await TestPage(
            #"<div role="main"><div style="overflow:auto;height:300px"><table role="grid"></table></div></div>"#,
            userScript: Scripts.gmailNav(enabled: false))
        #expect(try await focusList(empty) == "no list")
    }
}
