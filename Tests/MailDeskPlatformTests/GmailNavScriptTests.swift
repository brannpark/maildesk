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
        let hidden = try await page.run("return [...document.querySelectorAll('[data-maildesk-hidden]')].map(e => e.id).sort().join()")
        #expect(hidden as? String == "col,menu")
        let tree = try #require(page.messages.of(type: "tree").last)
        let items = try #require(tree["items"] as? [[String: Any]])
        #expect(items.map { $0["key"] as? String } == ["#inbox", "#sent", "#drafts", "#label/Work"])
        #expect(items.map { $0["count"] as? Int } == [12, 0, 3, 0])
        // The menu button was found visible before it was hidden, so it is remembered.
        let learned = page.messages.of(type: "learned").first { $0["element"] as? String == "menuButton" }
        #expect(FingerprintCoding.fingerprint(learned?["fingerprint"])?.classes == ["gb_Ic"])
        #expect(page.messages.of(type: "locate").contains {
            $0["element"] as? String == "menuButton" && $0["outcome"] as? String == "found"
        })
    }

    @Test func aLayoutThatDoesntAdaptGetsItsMenuBackForGood() async throws {
        let page = try await TestPage(Header().html + layout(adapts: false), userScript: Scripts.gmailNav(enabled: true))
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
    @Test(arguments: [true, false])
    func rowsOnScreenMeanTheListIsDrawn(menuInSidebar: Bool) async throws {
        let page = try await TestPage(Header().html + layout(), userScript: Scripts.gmailNav(enabled: menuInSidebar))
        try await Task.sleep(for: .milliseconds(400))
        #expect(page.messages.of(type: "drawn").isEmpty)
        // Rows not shown yet (Gmail builds them hidden) don't count either.
        try await page.run("""
            document.getElementById('main').innerHTML =
              '<table role="grid"><tbody><tr id="r1" style="display:none"><td>…</td></tr></tbody></table>';
            """)
        try await Task.sleep(for: .milliseconds(300))
        #expect(page.messages.of(type: "drawn").isEmpty)
        try await page.run("document.getElementById('r1').style.display = ''")
        #expect(try await page.wait(2) { page.messages.of(type: "drawn").count == 1 })
        try await Task.sleep(for: .milliseconds(400))
        #expect(page.messages.of(type: "drawn").count == 1)
    }

    @Test func aConversationsMessagesAlsoCount() async throws {
        let page = try await TestPage(#"<div role="main"><div role="list"><div role="listitem">A message</div></div></div>"#,
                                      userScript: Scripts.gmailNav(enabled: true))
        #expect(try await page.wait(2) { page.messages.of(type: "drawn").count == 1 })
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
        let html = Header().html + layout() + panel.html.replacingOccurrences(of: #"<div role="menu""#, with: #"<div role="menu" id="qs""#) + panelBehaviour
        let page = try await TestPage(html, userScript: Scripts.gmailNav(enabled: true))
        #expect(try await page.wait { status(page) == "active" })
        let result = try await page.webView.callAsyncJavaScript(
            "return await window.__mailDeskNav.setReadingPane('vertical')", arguments: [:], in: nil, contentWorld: .gmailNav)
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
        header.support = #"<a role="button" id="support" aria-label="สนับสนุน" aria-haspopup="true" class="zo" style="width:40px;height:40px"></a>"#
        header.settings = #"<a role="button" id="gear" aria-label="การตั้งค่า" aria-haspopup="true" class="FH" style="width:40px;height:40px"></a>"#
        var panel = QuickSettings()
        panel.style = "display:none;position:absolute;right:0;top:64px;width:300px"
        let html = header.html + layout() + panel.html.replacingOccurrences(of: #"<div role="menu""#, with: #"<div role="menu" id="qs""#) + panelBehaviour
        let page = try await TestPage(html, userScript: Scripts.gmailNav(enabled: true))
        #expect(try await page.wait { status(page) == "active" })
        let result = try await page.webView.callAsyncJavaScript(
            "return await window.__mailDeskNav.showQuickSettings()", arguments: [:], in: nil, contentWorld: .gmailNav)
        #expect(result as? String == "ok")
        #expect(try await page.run("return document.getElementById('supmenu').style.display") as? String == "none")
        let learned = page.messages.of(type: "learned").first { $0["element"] as? String == "settingsButton" }
        #expect(FingerprintCoding.fingerprint(learned?["fingerprint"])?.classes == ["FH"])
        #expect(page.messages.of(type: "locate").contains {
            $0["element"] as? String == "settingsButton" && $0["outcome"] as? String == "failed"
        })
    }

    @Test func rememberedGearIsUsedFromTheStart() async throws {
        var header = Header()
        header.support = #"<a role="button" id="support" aria-label="สนับสนุน" aria-haspopup="true" class="zo" style="width:40px;height:40px"></a>"#
        header.settings = #"<a role="button" id="gear" aria-label="การตั้งค่า" aria-haspopup="true" class="FH" style="width:40px;height:40px"></a>"#
        var panel = QuickSettings()
        panel.style = "display:none;position:absolute;right:0;top:64px;width:300px"
        let html = header.html + layout() + panel.html.replacingOccurrences(of: #"<div role="menu""#, with: #"<div role="menu" id="qs""#) + panelBehaviour
        // What the app would have kept from an earlier visit.
        let first = try await TestPage(html)
        let print = try #require(FingerprintCoding.fingerprint(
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
            "return await window.__mailDeskNav.showNotificationSetting()", arguments: [:], in: nil, contentWorld: .gmailNav)
        #expect(result as? String == "ok")
        #expect(try await page.run("return document.activeElement.id") as? String == "n0")
    }
}
