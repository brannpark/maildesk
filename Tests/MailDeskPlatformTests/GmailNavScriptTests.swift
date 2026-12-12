import Foundation
import MailDeskData
import MailDeskDomain
import Testing
import WebKit

@testable import MailDeskPlatform

// The whole menu script, injected at document start as the app does, on made-up Gmail pages.

/// Gmail's menu column beside the mail list. `adapts`: hiding the column gives its space to the
/// list (a flex row), or leaves a hole (the list keeps its margin).
private func layout(adapts: Bool = true) -> String {
    let column = #"""
        <div id="col" style="\#(adapts ? "width:256px;flex:none" : "position:absolute;left:0;top:64px;width:256px")">
          <div><a href="#inbox">Inbox</a><span>12</span></div>
          <div><a href="#sent">Sent</a></div>
          <div><a href="#drafts">Drafts</a><span>3</span></div>
          <div><a href="#label/Work">Work</a></div>
        </div>
        """#
    let main = #"<div role="main" id="main" style="\#(adapts ? "flex:1" : "margin-left:256px")">Mail list</div>"#
    return adapts ? #"<div style="display:flex">\#(column)\#(main)</div>"# : column + main
}

/// Gmail's behaviour behind the header buttons: the gear toggles the quick settings panel,
/// Support its own menu.
private let panelBehaviour = #"""
    <div role="menu" id="supmenu" style="display:none;position:absolute;right:0;top:64px"><a href="#">Help</a></div>
    <script>
      const toggle = (button, menu) => document.getElementById(button).addEventListener('click', () => {
        const panel = document.getElementById(menu);
        const open = panel.style.display !== 'none';
        panel.style.display = open ? 'none' : 'block';
        document.getElementById(button).setAttribute('aria-expanded', String(!open));
      });
      toggle('gear', 'qs');
      toggle('support', 'supmenu');
    </script>
    """#

@MainActor
private func status(_ page: TestPage) -> String? {
    page.messages.of(type: "status").last?["status"] as? String
}

@MainActor
@Suite(.serialized)
struct GmailNavScriptTests {
    @Test func hidesGmailsMenuAndItsButtonAndReportsTheFolders() async throws {
        let page = try await TestPage(Header().html + layout(), userScript: Scripts.gmailNav(enabled: true))
        #expect(try await page.wait { status(page) == "active" })
        let hidden = try await page.run(
            "return [...document.querySelectorAll('[data-maildesk-hidden]')].map(e => e.id).sort().join()")
        #expect(hidden as? String == "col,menu")
        let tree = try #require(page.messages.of(type: "tree").last)
        let items = try #require(tree["items"] as? [[String: Any]])
        #expect(items.map { $0["key"] as? String } == ["#inbox", "#sent", "#drafts", "#label/Work"])
        #expect(items.map { $0["count"] as? Int } == [12, 0, 3, 0])
        // The menu button was found visible before it was hidden, so it is remembered.
        let learned = page.messages.of(type: "learned").first { $0["element"] as? String == "menuButton" }
        #expect(FingerprintCoding.fingerprint(learned?["fingerprint"])?.classes == ["gb_Ic"])
        #expect(
            page.messages.of(type: "locate").contains {
                $0["element"] as? String == "menuButton" && $0["outcome"] as? String == "found"
            })
    }

    @Test func aLayoutThatDoesntAdaptGetsItsMenuBackForGood() async throws {
        let page = try await TestPage(
            Header().html + layout(adapts: false), userScript: Scripts.gmailNav(enabled: true))
        #expect(try await page.wait { status(page) == "unavailable" })
        #expect(page.messages.of(type: "status").last?["reason"] as? String == "Gmail layout did not adapt")
        let hidden = try await page.run("return document.querySelectorAll('[data-maildesk-hidden]').length")
        #expect(hidden as? Int == 0)
        // The retry looks again later but doesn't hide the same column a second time.
        try await Task.sleep(for: .seconds(5.5))
        #expect(status(page) == "unavailable")
        #expect(try await page.run("return document.querySelectorAll('[data-maildesk-hidden]').length") as? Int == 0)
    }

    /// The cover lifts on the mail list's rows, also with the menu left in the page; a main
    /// area without rows says nothing.
    /// (The test page isn't in a window, so WebKit slows its timers: on a busy machine the
    /// script's 100 ms check can take a second or more, hence the default wait.)
    @Test(arguments: [true, false])
    func rowsOnScreenMeanTheListIsDrawn(menuInSidebar: Bool) async throws {
        let page = try await TestPage(Header().html + layout(), userScript: Scripts.gmailNav(enabled: menuInSidebar))
        try await Task.sleep(for: .milliseconds(400))
        #expect(page.messages.of(type: "drawn").isEmpty)
        // Rows not shown yet (Gmail builds them hidden) don't count either.
        try await page.run(
            """
            document.getElementById('main').innerHTML =
              '<table role="grid"><tbody><tr id="r1" style="display:none"><td>…</td></tr></tbody></table>';
            """)
        try await Task.sleep(for: .milliseconds(300))
        #expect(page.messages.of(type: "drawn").isEmpty)
        try await page.run("document.getElementById('r1').style.display = ''")
        #expect(try await page.wait { page.messages.of(type: "drawn").count == 1 })
        try await Task.sleep(for: .milliseconds(400))
        #expect(page.messages.of(type: "drawn").count == 1)
    }

    @Test func aConversationsMessagesAlsoCount() async throws {
        let page = try await TestPage(
            #"<div role="main"><div role="list"><div role="listitem">A message</div></div></div>"#,
            userScript: Scripts.gmailNav(enabled: true))
        #expect(try await page.wait { page.messages.of(type: "drawn").count == 1 })
    }

    @Test func turnedOffLeavesThePageAlone() async throws {
        let page = try await TestPage(Header().html + layout(), userScript: Scripts.gmailNav(enabled: false))
        #expect(try await page.wait { status(page) == "disabled" })
        try await Task.sleep(for: .seconds(1))
        #expect(try await page.run("return document.querySelectorAll('[data-maildesk-hidden]').length") as? Int == 0)
    }

    @Test func setsTheReadingPaneThroughTheGear() async throws {
        var panel = QuickSettings()
        panel.style = "display:none;position:absolute;right:0;top:64px;width:300px"
        let html =
            Header().html + layout()
            + panel.html.replacingOccurrences(of: #"<div role="menu""#, with: #"<div role="menu" id="qs""#)
            + panelBehaviour
        let page = try await TestPage(html, userScript: Scripts.gmailNav(enabled: true))
        #expect(try await page.wait { status(page) == "active" })
        let result = try await page.webView.callAsyncJavaScript(
            "return await window.__mailDeskNav.setReadingPane('vertical')", arguments: [:], in: nil,
            contentWorld: .gmailNav)
        #expect(result as? String == "ok")
        #expect(try await page.run("return document.getElementById('pane1').checked") as? Bool == true)
        #expect(page.messages.of(type: "pane").last?["mode"] as? String == "vertical")
        let learned = Set(page.messages.of(type: "learned").compactMap { $0["element"] as? String })
        #expect(learned.isSuperset(of: ["settingsButton", "readingPaneOptions"]))
    }

    @Test func ofTwoLikelyButtonsTheOneThatOpensThePanelIsLearned() async throws {
        // Support and the gear can't be told apart: Support is tried first, opens only its own
        // menu and is closed again; the gear shows the radios and is the one remembered.
        var header = Header()
        header.support =
            #"<a role="button" id="support" aria-label="สนับสนุน" aria-haspopup="true" class="zo" style="width:40px;height:40px"></a>"#
        header.settings =
            #"<a role="button" id="gear" aria-label="การตั้งค่า" aria-haspopup="true" class="FH" style="width:40px;height:40px"></a>"#
        var panel = QuickSettings()
        panel.style = "display:none;position:absolute;right:0;top:64px;width:300px"
        let html =
            header.html + layout()
            + panel.html.replacingOccurrences(of: #"<div role="menu""#, with: #"<div role="menu" id="qs""#)
            + panelBehaviour
        let page = try await TestPage(html, userScript: Scripts.gmailNav(enabled: true))
        #expect(try await page.wait { status(page) == "active" })
        let result = try await page.webView.callAsyncJavaScript(
            "return await window.__mailDeskNav.showQuickSettings()", arguments: [:], in: nil, contentWorld: .gmailNav)
        #expect(result as? String == "ok")
        #expect(try await page.run("return document.getElementById('supmenu').style.display") as? String == "none")
        let learned = page.messages.of(type: "learned").first { $0["element"] as? String == "settingsButton" }
        #expect(FingerprintCoding.fingerprint(learned?["fingerprint"])?.classes == ["FH"])
        #expect(
            page.messages.of(type: "locate").contains {
                $0["element"] as? String == "settingsButton" && $0["outcome"] as? String == "failed"
            })
    }

    @Test func rememberedGearIsUsedFromTheStart() async throws {
        var header = Header()
        header.support =
            #"<a role="button" id="support" aria-label="สนับสนุน" aria-haspopup="true" class="zo" style="width:40px;height:40px"></a>"#
        header.settings =
            #"<a role="button" id="gear" aria-label="การตั้งค่า" aria-haspopup="true" class="FH" style="width:40px;height:40px"></a>"#
        var panel = QuickSettings()
        panel.style = "display:none;position:absolute;right:0;top:64px;width:300px"
        let html =
            header.html + layout()
            + panel.html.replacingOccurrences(of: #"<div role="menu""#, with: #"<div role="menu" id="qs""#)
            + panelBehaviour
        // What the app would have kept from an earlier visit.
        let first = try await TestPage(html)
        let print = try #require(
            FingerprintCoding.fingerprint(
                try await first.run("return L.fingerprint(document.getElementById('gear'))")))
        let memory = FingerprintCoding.scriptLiteral([.settingsButton: print])
        let page = try await TestPage(html, userScript: Scripts.gmailNav(enabled: true, memory: memory))
        #expect(try await page.wait { status(page) == "active" })
        let result = try await page.webView.callAsyncJavaScript(
            "return await window.__mailDeskNav.showQuickSettings()", arguments: [:], in: nil, contentWorld: .gmailNav)
        #expect(result as? String == "ok")
        // Straight to the gear: Support was never pressed.
        #expect(!page.messages.of(type: "locate").contains { $0["outcome"] as? String == "failed" })
        let found = page.messages.of(type: "locate").first { $0["element"] as? String == "settingsButton" }
        #expect((found?["via"] as? [String])?.contains("remembered") == true)
    }

    @Test func revealsTheNotificationSettingWhenRenamed() async throws {
        var settings = NotificationSettings()
        settings.name = "zz_new"
        let page = try await TestPage(Header().html + settings.html, userScript: Scripts.gmailNav(enabled: false))
        let result = try await page.webView.callAsyncJavaScript(
            "return await window.__mailDeskNav.showNotificationSetting()", arguments: [:], in: nil,
            contentWorld: .gmailNav)
        #expect(result as? String == "ok")
        #expect(try await page.run("return document.activeElement.id") as? String == "n0")
    }
}

/// A mail list a page at a time, with Gmail's pager: pressing a button counts the press and
/// draws another page in a new list (as Gmail does), scrolled to the top.
private let pagedList = #"""
    <div role="main" id="main" style="position:absolute;left:250px;top:60px;width:1000px;height:500px">
      <div style="display:flex;align-items:center;height:40px">
        <div role="button" aria-label="Select" style="width:32px;height:32px"></div>
        <div style="flex:1"></div>
        <span>51–100 of 1,234</span>
        <div role="button" id="newer" aria-label="Newer" style="width:32px;height:32px"></div>
        <div role="button" id="older" aria-label="Older" style="width:32px;height:32px"></div>
      </div>
      <div id="area" style="height:400px;overflow-y:auto">
        <table role="grid" id="list" style="width:100%;height:2000px"><tr><td>row</td></tr></table>
      </div>
    </div>
    <script>
      for (const id of ['newer', 'older']) document.getElementById(id).addEventListener('click', () => {
        document.body.dataset.pressed = (document.body.dataset.pressed || '') + id + ' ';
        setTimeout(() => {
          document.getElementById('area').innerHTML =
            '<table role="grid" style="width:100%;height:2000px"><tr><td>row</td></tr></table>';
        }, 100);
      });
    </script>
    """#

@MainActor
private func pressed(_ page: TestPage) async throws -> [String] {
    let list = try await page.run("return document.body.dataset.pressed || ''") as? String ?? ""
    return list.split(separator: " ").map(String.init)
}

/// MailDesk's buttons in the list's scroll area, top to bottom.
@MainActor
private func moreButtons(_ page: TestPage) async throws -> [String] {
    try await page.run(
        """
        return [...document.getElementById('area').children].filter(b => b.hasAttribute('data-maildesk-pager'))
          .map(b => b.getAttribute('data-maildesk-pager'));
        """) as? [String] ?? []
}

@MainActor
private func pagerMessage(_ page: TestPage) -> [String: Any]? { page.messages.of(type: "pager").last }

@MainActor
@Suite(.serialized)
struct ListPagerTests {
    @Test func theListGetsButtonsAndTheAppItsPlace() async throws {
        let page = try await TestPage(pagedList, userScript: Scripts.gmailNav(enabled: false))
        #expect(try await page.wait(3) { try await moreButtons(page) == ["newer", "older"] })
        // Big enough to hit, also against the page's own rules for buttons.
        try await page.run(
            "const s = document.createElement('style'); s.textContent = 'button { height: 20px; }'; document.head.appendChild(s);"
        )
        #expect(try await page.run("return document.querySelector('[data-maildesk-pager]').offsetHeight") as? Int == 40)
        let message = try #require(pagerMessage(page))
        #expect(message["range"] as? String == "51–100 of 1,234")
        #expect(message["older"] as? Bool == true)
        #expect(message["newer"] as? Bool == true)
        // Sent again only when it changes.
        try await Task.sleep(for: .seconds(2.5))
        #expect(page.messages.of(type: "pager").count == 1)
    }

    @Test func olderMailIsShownFromTheTop() async throws {
        let page = try await TestPage(pagedList, userScript: Scripts.gmailNav(enabled: false))
        #expect(try await page.wait(3) { try await moreButtons(page).contains("older") })
        try await page.run(
            """
            const a = document.getElementById('area'); a.scrollTop = a.scrollHeight;
            a.querySelector('[data-maildesk-pager="older"]').click();
            """)
        #expect(try await page.wait(3) { try await pressed(page) == ["older"] })
        #expect(
            try await page.wait(3) {
                try await page.run("return document.getElementById('area').scrollTop") as? Int == 0
            })
        // The button that turned the page is remembered; the new list gets buttons again.
        #expect(page.messages.of(type: "learned").contains { $0["element"] as? String == "olderPageButton" })
        #expect(try await page.wait(3) { try await moreButtons(page) == ["newer", "older"] })
    }

    @Test func newerMailIsShownFromTheTopToo() async throws {
        // Gmail's list for a page shown before comes back where it was left.
        let left = pagedList.replacingOccurrences(
            of: "document.getElementById('area').innerHTML =",
            with: "document.getElementById('area').scrollTop = 500; document.getElementById('area').innerHTML =")
        let page = try await TestPage(left, userScript: Scripts.gmailNav(enabled: false))
        #expect(try await page.wait(3) { try await moreButtons(page).contains("newer") })
        try await page.run(#"document.querySelector('[data-maildesk-pager="newer"]').click()"#)
        #expect(try await page.wait(3) { try await pressed(page) == ["newer"] })
        try await Task.sleep(for: .milliseconds(400))
        #expect(try await page.run("return document.getElementById('area').scrollTop") as? Int == 0)
    }

    @Test func aDisabledButtonGetsNoListButton() async throws {
        // The first page: nothing newer.
        let first = pagedList.replacingOccurrences(
            of: #"aria-label="Newer""#, with: #"aria-label="Newer" aria-disabled="true""#)
        let page = try await TestPage(first, userScript: Scripts.gmailNav(enabled: false))
        #expect(try await page.wait(3) { try await moreButtons(page) == ["older"] })
        #expect(pagerMessage(page)?["newer"] as? Bool == false)
    }

    // MARK: By the address

    /// Gmail's own buttons change the address (`#inbox/p2`); so does MailDesk, without them.
    private static let routedList = pagedList.replacingOccurrences(
        of: "</script>",
        with: """
              addEventListener('hashchange', () => {
                document.body.dataset.routed = (document.body.dataset.routed || '') + location.hash + ' ';
                document.getElementById('area').innerHTML =
                  '<table role="grid" style="width:100%;height:2000px"><tr><td>row</td></tr></table>';
              });
            </script>
            """)

    @Test func pagesTurnByTheAddress() async throws {
        let page = try await TestPage(Self.routedList, userScript: Scripts.gmailNav(enabled: false))
        try await page.run("location.hash = '#search/from%3Aann/p2'")
        #expect(try await page.wait(3) { try await moreButtons(page) == ["newer", "older"] })
        try await page.run(#"document.querySelector('[data-maildesk-pager="older"]').click()"#)
        #expect(
            try await page.wait(3) { try await page.run("return location.hash") as? String == "#search/from%3Aann/p3" })
        #expect(try await page.wait(3) { try await moreButtons(page) == ["newer", "older"] })
        try await page.run(#"document.querySelector('[data-maildesk-pager="newer"]').click()"#)
        #expect(
            try await page.wait(3) { try await page.run("return location.hash") as? String == "#search/from%3Aann/p2" })
        try await Task.sleep(for: .milliseconds(300))
        try await page.run(#"document.querySelector('[data-maildesk-pager="newer"]').click()"#)
        // Page 1 has no number.
        #expect(
            try await page.wait(3) { try await page.run("return location.hash") as? String == "#search/from%3Aann" })
        #expect(try await pressed(page).isEmpty)
    }

    @Test func whereTheAddressDoesntTurnItGmailsButtonDoes() async throws {
        // A Gmail that ignores the address: after a while its button is pressed.
        let page = try await TestPage(pagedList, userScript: Scripts.gmailNav(enabled: false))
        try await page.run("location.hash = '#inbox'")
        #expect(try await page.wait(3) { try await moreButtons(page).contains("older") })
        try await page.run(#"document.querySelector('[data-maildesk-pager="older"]').click()"#)
        #expect(try await page.wait(6) { try await pressed(page) == ["older"] })
    }

    @Test func withoutGmailsButtonsTheRangeSaysWhichPagesThereAre() async throws {
        let bare = Self.routedList
            .replacingOccurrences(
                of: #"<div role="button" id="newer" aria-label="Newer" style="width:32px;height:32px"></div>"#, with: ""
            )
            .replacingOccurrences(
                of: #"<div role="button" id="older" aria-label="Older" style="width:32px;height:32px"></div>"#, with: ""
            )
            .replacingOccurrences(of: "for (const id of ['newer', 'older'])", with: "for (const id of [])")
        let page = try await TestPage(bare, userScript: Scripts.gmailNav(enabled: false))
        try await page.run("location.hash = '#inbox/p2'")
        #expect(try await page.wait(3) { try await moreButtons(page) == ["newer", "older"] })
        #expect(pagerMessage(page)?["range"] as? String == "51–100 of 1,234")
        try await page.run(#"document.querySelector('[data-maildesk-pager="newer"]').click()"#)
        #expect(try await page.wait(3) { try await page.run("return location.hash") as? String == "#inbox" })
    }

    @Test(arguments: [
        ("#inbox/FMfcgzQXJWDsKhbPrlSHMfFmzNvRXjTQ", "1–50 of 1,234"),  // a conversation
        ("#search/from%3Aann/FMfcgzQXJWDsKhbPrlSHMfFmzNvRXjTQ", "1–50 of 1,234"),
        ("#settings/general", "1–50 of 1,234"),
        ("#label/p2", "1–50 of 1,234"),  // the label "p2"
        ("#inbox", "1–50 of 50"),  // one page only
    ])
    func withoutGmailsButtonsSomeListsHaveNoPages(hash: String, range: String) async throws {
        let bare = Self.routedList
            .replacingOccurrences(
                of: #"<div role="button" id="newer" aria-label="Newer" style="width:32px;height:32px"></div>"#, with: ""
            )
            .replacingOccurrences(
                of: #"<div role="button" id="older" aria-label="Older" style="width:32px;height:32px"></div>"#, with: ""
            )
            .replacingOccurrences(of: "51–100 of 1,234", with: range)
        let page = try await TestPage(bare, userScript: Scripts.gmailNav(enabled: false))
        try await page.run("location.hash = '\(hash)'")
        try await Task.sleep(for: .seconds(2.5))
        #expect(try await moreButtons(page).isEmpty)
        #expect(pagerMessage(page).map { ($0["older"] as? Bool ?? false) || ($0["newer"] as? Bool ?? false) } != true)
    }

    @Test func withoutAPagerThereIsNothingToShow() async throws {
        let page = try await TestPage(
            #"<div role="main"><div id="area" style="overflow:auto;height:300px"><table role="grid"><tr><td>row</td></tr></table></div></div>"#,
            userScript: Scripts.gmailNav(enabled: false))
        #expect(try await page.wait(3) { pagerMessage(page) != nil })
        #expect(pagerMessage(page)?.keys.sorted() == ["type"])
        #expect(try await moreButtons(page).isEmpty)
    }
}

// MARK: Gmail's notifications

@MainActor
struct NotificationShimTests {
    /// A click on the macOS notification reaches the Gmail notification as its own click, by
    /// listener and by `onclick`, which is where Gmail opens the mail.
    @Test func aClickComesBackToItsNotification() async throws {
        let page = try await TestPage("<div></div>")
        let result =
            try await page.run(
                Scripts.notificationShim + """

                    const clicks = [];
                    const first = new Notification('Ann', { body: 'Lunch?' });
                    first.onclick = () => clicks.push('first onclick');
                    first.addEventListener('click', () => clicks.push('first listener'));
                    const second = new Notification('Bob');
                    second.onclick = () => clicks.push('second onclick');
                    const shim = window.__mailDeskNotifications;
                    return [shim.click('n1'), shim.click('n9'), shim.click('x'), clicks.join(', '),
                            Notification.permission];
                    """) as? [Any]
        #expect(result?[0] as? Bool == true)
        #expect(result?[1] as? Bool == false)
        #expect(result?[2] as? Bool == false)
        #expect(result?[3] as? String == "first listener, first onclick")
        #expect(result?[4] as? String == "granted")
    }

    @Test func onlyTheLastFiftyAreKept() async throws {
        let page = try await TestPage("<div></div>")
        let result =
            try await page.run(
                Scripts.notificationShim + """

                    for (let i = 0; i < 60; i++) new Notification('n');
                    const shim = window.__mailDeskNotifications;
                    return [shim.click('n10'), shim.click('n11'), shim.click('n60')];
                    """) as? [Bool]
        #expect(result == [false, true, true])
    }
}

// MARK: ⌘A in the mail list

/// A mail list with Gmail's toolbar checkbox (inside its Select popup button) and a reading pane
/// beside it. The checkbox behaves like Gmail's: with none ticked it ticks all, else it clears.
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
      const rows = () => [...document.querySelectorAll('#list [role=checkbox]')];
      // Gmail moves the keyboard to its Select button when its checkbox is pressed.
      document.getElementById('all').addEventListener('mousedown', () => document.getElementById('select').focus());
      document.getElementById('all').addEventListener('click', () => {
        const none = rows().every(b => b.getAttribute('aria-checked') === 'false');
        rows().forEach(b => b.setAttribute('aria-checked', String(none)));
        document.getElementById('all').setAttribute('aria-checked', String(none));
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
@Suite(.serialized)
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
@Suite(.serialized)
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
@Suite(.serialized)
struct ClearSelectionTests {
    @Test func escapeClearsTheTickedRows() async throws {
        let page = try await TestPage(selectableList, userScript: Scripts.gmailNav(enabled: false))
        let some = try await escape(page, before: tickTwo)
        #expect(some.taken && some.ticked == 0)
        _ = try await commandA(page)
        let all = try await escape(page)
        #expect(all.taken && all.ticked == 0)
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
@Suite(.serialized)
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

// MARK: Tab from the sidebar

@MainActor
@Suite(.serialized)
struct FocusMailListTests {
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
