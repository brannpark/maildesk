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
@Suite(.serialized, .oneFocusedPageAtATime)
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

    /// As after a folder opened from the sidebar, the keyboard starts on the first conversation,
    /// unless the user is typing somewhere already. Gmail's own focus holder (focused after a
    /// reload) doesn't count.
    @Test(arguments: [nil, "holder", "field"])
    func theListDrawnFocusesItsFirstConversation(focusedBefore: String?) async throws {
        let page = try await TestPage(
            Header().html + layout() + #"<input id="field"><div id="holder" tabindex="0"></div>"#,
            userScript: Scripts.gmailNav(enabled: true))
        if let focusedBefore { try await page.run("document.getElementById('\(focusedBefore)').focus()") }
        try await page.run(
            """
            document.getElementById('main').innerHTML = '<div style="height:300px;overflow:auto">' +
              '<table role="grid"><tbody><tr role="row" id="r1"><td>…</td></tr>' +
              '<tr role="row" id="r2"><td>…</td></tr></tbody></table></div>';
            """)
        #expect(try await page.wait { page.messages.of(type: "drawn").count == 1 })
        let focused = try await page.run("return document.activeElement.id") as? String
        #expect(focused == (focusedBefore == "field" ? "field" : "r1"))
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
/// Gmail's menu with "More" folding some system folders away (out of the page) and a label
/// list's "+" without text. Clicks on links are noted in the body's `data-clicked`.
private let foldedMenu = #"""
    <div style="display:flex">
      <div id="col" style="width:256px;flex:none">
        <div><a href="#inbox">Inbox</a></div>
        <div><a href="#sent">Sent</a></div>
        <div><a href="#drafts">Drafts</a></div>
        <div id="folded"></div>
        <span role="button" id="more">More</span>
        <div><a href="#label/Work">Work</a></div>
        <span role="button" id="newLabel" aria-label="Create new label"></span>
      </div>
      <div role="main" id="main" style="flex:1">Mail list</div>
    </div>
    <script>
      const more = document.getElementById('more'), folded = document.getElementById('folded');
      more.addEventListener('click', () => {
        const open = folded.children.length > 0;
        folded.innerHTML = open ? '' : '<div><a href="#imp">Important</a></div><div><a href="#all">All Mail</a></div>';
        more.textContent = open ? 'More' : 'Less';
      });
      document.addEventListener('click', e => {
        const a = e.target.closest && e.target.closest('a');
        if (a) document.body.dataset.clicked = (document.body.dataset.clicked || '') + a.getAttribute('href') + ' ';
      }, true);
    </script>
    """#

@MainActor
@Suite(.serialized, .oneFocusedPageAtATime)
struct OpenFolderTests {
    private func open(_ page: TestPage, _ hash: String) async throws {
        _ = try await page.webView.callAsyncJavaScript(
            "return await window.__mailDeskNav.openFolder(hash, false)", arguments: ["hash": hash],
            in: nil, contentWorld: .gmailNav)
    }

    private func state(_ page: TestPage) async throws -> [String] {
        let value = try await page.run(
            """
            return [location.hash, (document.body.dataset.clicked || '').trim(),
                    document.getElementById('more').textContent];
            """)
        return value as? [String] ?? []
    }

    private func activePage() async throws -> TestPage {
        let page = try await TestPage(Header().html + foldedMenu, userScript: Scripts.gmailNav(enabled: true))
        #expect(try await page.wait { status(page) == "active" })
        return page
    }

    @Test func aFolderInGmailsMenuIsOpenedByItsLink() async throws {
        let page = try await activePage()
        try await open(page, "#sent")
        #expect(try await state(page) == ["#sent", "#sent", "More"])
    }

    /// Gmail ignores the address for Important on a page just loaded; its link works.
    @Test func aFolderFoldedUnderMoreIsUnfoldedForAMomentAndFoldedAgain() async throws {
        let page = try await activePage()
        try await open(page, "#imp")
        #expect(try await state(page) == ["#imp", "#imp", "More"])
        // The folded folders never reached the sidebar.
        try await Task.sleep(for: .milliseconds(500))
        let reported = page.messages.of(type: "tree").flatMap { ($0["items"] as? [[String: Any]]) ?? [] }
        #expect(!reported.contains { $0["key"] as? String == "#imp" })
    }

    @Test func aFolderNotInGmailsMenuIsOpenedByTheAddress() async throws {
        let page = try await activePage()
        try await open(page, "#label/Gone")
        #expect(try await state(page) == ["#label/Gone", "", "More"])
        // A conversation isn't looked for in the menu at all.
        try await open(page, "#inbox/1a2")
        #expect(try await state(page) == ["#inbox/1a2", "", "More"])
    }

    @Test func withGmailsMenuInThePageTheAddressIsUsed() async throws {
        let page = try await TestPage(Header().html + foldedMenu, userScript: Scripts.gmailNav(enabled: false))
        try await open(page, "#imp")
        #expect(try await state(page) == ["#imp", "", "More"])
    }
}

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
@Suite(.serialized, .oneFocusedPageAtATime)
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
        // The tutorial hears which way.
        let turned = page.messages.of(type: "actionDone").filter { $0["action"] as? String == "turnPage" }
        #expect(turned.count == 1 && turned.first?["backward"] == nil)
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
        // The list redrawn for page 3 and its buttons put back: on a slow machine (CI) the old
        // ones were still there, and a turn just made takes no other for a moment.
        #expect(
            try await page.wait(3) {
                try await page.run("return document.body.dataset.routed") as? String
                    == "#search/from%3Aann/p2 #search/from%3Aann/p3 "
            })
        #expect(try await page.wait(3) { try await moreButtons(page) == ["newer", "older"] })
        try await Task.sleep(for: .milliseconds(300))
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
                    const third = new Notification('Cy');
                    third.addEventListener('click', () => clicks.push('third listener'));
                    new Notification('Di');
                    const shim = window.__mailDeskNotifications;
                    return [shim.click('n1'), shim.click('n9'), shim.click('x'), clicks.join(', '),
                            Notification.permission, shim.click('n2'), shim.click('n3'), shim.click('n4')];
                    """) as? [Any]
        // What took the click goes to the log.
        #expect(result?[0] as? String == "both")
        #expect(result?[1] as? String == "missing")
        #expect(result?[2] as? String == "missing")
        #expect(result?[5] as? String == "onclick")
        #expect(result?[6] as? String == "listener")
        #expect(result?[7] as? String == "none")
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
                    """) as? [String]
        #expect(result == ["missing", "none", "none"])
    }
}
