import Foundation
import MailDeskData
import MailDeskDomain
import Testing
import WebKit
@testable import MailDeskPlatform

// The page locator against made-up Gmail pages, each changed the way a Gmail update might
// change the real one. Every case either finds the right element or clearly finds none: a
// wrong element is never taken.

/// A fingerprint as the locator's `remembered` argument, made in the page from an element.
@MainActor
private func remembered(_ page: TestPage, id: String) async throws -> [String: Any] {
    try #require(try await page.run("return L.fingerprint(document.getElementById(id))", ["id": id]) as? [String: Any])
}

@MainActor
@Suite(.serialized)
struct SettingsButtonTests {
    @Test func findsTheGear() async throws {
        let page = try await TestPage(Header().html)
        #expect(try await page.found("L.settingsButton(null)") == "gear")
    }

    @Test(arguments: ["설정", "Настройки", "設定", "Einstellungen", "Paramètres"])
    func findsItLabelledInOtherLanguages(label: String) async throws {
        var header = Header()
        header.settings = #"<a role="button" id="gear" aria-label="\#(label)" aria-haspopup="true" style="width:40px;height:40px"></a>"#
        let page = try await TestPage(header.html)
        #expect(try await page.found("L.settingsButton(null)") == "gear")
    }

    @Test func findsItByStructureInALanguageItDoesntKnow() async throws {
        var header = Header()
        header.settings = #"<a role="button" id="gear" aria-label="การตั้งค่า" aria-haspopup="true" style="width:40px;height:40px"></a>"#
        let page = try await TestPage(header.html)
        #expect(try await page.found("L.settingsButton(null)") == "gear")
    }

    @Test func findsItAsAButtonWithoutPopupAttributes() async throws {
        var header = Header()
        header.settings = #"<button id="gear" aria-label="Settings" class="new-gear" style="width:40px;height:40px"></button>"#
        let page = try await TestPage(header.html)
        #expect(try await page.found("L.settingsButton(null)") == "gear")
    }

    @Test func tooLikeAnotherButtonIsAmbiguousUntilRemembered() async throws {
        // Unknown language, and Support lost its aria-controls: nothing tells the two apart...
        var header = Header()
        header.support = #"<a role="button" id="support" aria-label="สนับสนุน" aria-haspopup="true" class="zo" style="width:40px;height:40px"></a>"#
        header.settings = #"<a role="button" id="gear" aria-label="การตั้งค่า" aria-haspopup="true" class="FH" style="width:40px;height:40px"></a>"#
        let page = try await TestPage(header.html)
        #expect(try await page.found("L.settingsButton(null)") == "ambiguous")
        // ...except what the gear looked like when it was last found.
        let print = try await remembered(page, id: "gear")
        #expect(try await page.found("L.settingsButton(m)", ["m": print]) == "gear")
    }

    @Test func rememberedFingerprintFollowsAChangedGear() async throws {
        // Found before in a language the locator doesn't know; since then Gmail renamed its class
        // and Support lost aria-controls. What still matches the fingerprint decides.
        var old = Header()
        old.settings = #"<a role="button" id="gear" aria-label="การตั้งค่า" aria-haspopup="true" class="FH" style="width:40px;height:40px"></a>"#
        let before = try await TestPage(old.html)
        let print = try await remembered(before, id: "gear")
        var header = Header()
        header.support = #"<a role="button" id="support" aria-label="สนับสนุน" aria-haspopup="true" class="zo" style="width:40px;height:40px"></a>"#
        header.settings = #"<a role="button" id="gear" aria-label="การตั้งค่า" aria-haspopup="true" class="Xy7" style="width:40px;height:40px"></a>"#
        let page = try await TestPage(header.html)
        #expect(try await page.found("L.settingsButton(null)") == "ambiguous")
        #expect(try await page.found("L.settingsButton(m)", ["m": print]) == "gear")
    }

    @Test func twoSettingsButtonsAreAmbiguous() async throws {
        var header = Header()
        header.extra = #"<a role="button" id="gear2" aria-label="Settings" aria-haspopup="true" style="width:40px;height:40px"></a>"#
        let page = try await TestPage(header.html)
        #expect(try await page.found("L.settingsButton(null)") == "ambiguous")
    }

    @Test func neverTheAccountButtonEvenLabelledSettings() async throws {
        var header = Header()
        header.settings = ""
        header.extra = #"<a role="button" id="acct" aria-label="Account settings for me@example.com" aria-haspopup="true" style="width:40px;height:40px"></a>"#
        let page = try await TestPage(header.html)
        #expect(try await page.found("L.settingsButton(null)") == "none")
    }

    @Test func notAButtonInTheSearchFormOrBeforeTheLogo() async throws {
        var header = Header()
        header.settings = ""
        header.menuButton = #"<div role="button" id="menu" aria-label="Settings" aria-haspopup="true" style="width:48px;height:48px"></div>"#
        let page = try await TestPage(header.html.replacingOccurrences(
            of: #"aria-label="Advanced search options""#, with: #"aria-label="Search settings""#))
        #expect(try await page.found("L.settingsButton(null)") == "none")
    }

    @Test func noHeaderNoButton() async throws {
        let page = try await TestPage("<div role=main>Mail</div>")
        #expect(try await page.found("L.settingsButton(null)") == "none")
    }

    @Test func hiddenButtonsDontCount() async throws {
        var header = Header()
        header.settings = #"<a role="button" id="gear" aria-label="Settings" aria-haspopup="true" style="display:none"></a>"#
        let page = try await TestPage(header.html)
        #expect(try await page.found("L.settingsButton(null)") == "none")
    }

    @Test func aRememberedFingerprintOfSomethingElseDoesntPullTheChoice() async throws {
        let page = try await TestPage(Header().html)
        let account = try await remembered(page, id: "account")
        #expect(try await page.found("L.settingsButton(m)", ["m": account]) == "gear")
    }
}

@MainActor
@Suite(.serialized)
struct MenuButtonTests {
    @Test func findsTheMenuButton() async throws {
        let page = try await TestPage(Header().html)
        #expect(try await page.found("L.menuButton(null, false)") == "menu")
    }

    @Test func findsItHiddenByTheEarlyCSS() async throws {
        let page = try await TestPage(Header().html + "<style>[data-ogmb] { display: none }</style>")
        #expect(try await page.found("L.menuButton(null, false)") == "none")
        #expect(try await page.found("L.menuButton(null, true)") == "menu")
    }

    @Test func findsItWithoutGooglesAttribute() async throws {
        var header = Header()
        header.menuButton = #"<div role="button" id="menu" aria-expanded="false" aria-label="기본 메뉴" style="width:48px;height:48px"></div>"#
        let page = try await TestPage(header.html)
        #expect(try await page.found("L.menuButton(null, false)") == "menu")
    }

    @Test func findsItByPlaceWhenUnlabelled() async throws {
        var header = Header()
        header.menuButton = #"<button id="menu" aria-expanded="true" style="width:48px;height:48px"></button>"#
        let page = try await TestPage(header.html)
        #expect(try await page.found("L.menuButton(null, false)") == "menu")
    }

    @Test func aPlainButtonBeforeTheLogoIsntIt() async throws {
        var header = Header()
        header.menuButton = #"<button id="other" style="width:48px;height:48px"></button>"#
        let page = try await TestPage(header.html)
        #expect(try await page.found("L.menuButton(null, false)") == "none")
    }

    @Test func nothingWithoutTheLogo() async throws {
        let page = try await TestPage(Header().html.replacingOccurrences(of: ##"href="#inbox""##, with: ##"href="#x""##))
        #expect(try await page.found("L.menuButton(null, false)") == "none")
    }

    @Test func buttonsAfterTheLogoArentIt() async throws {
        var header = Header()
        header.menuButton = ""
        let page = try await TestPage(header.html)
        #expect(try await page.found("L.menuButton(null, false)") == "none")
    }
}

@MainActor
@Suite(.serialized)
struct ReadingPaneOptionsTests {
    /// The found radios' modes in page order, or the outcome.
    private func modes(_ page: TestPage) async throws -> String {
        let value = try await page.run("""
            const r = L.readingPaneOptions(null);
            return r.found ? r.found.radios.map(x => x.id + '=' + r.found.modeOf(x)).join(' ') : r.outcome;
            """)
        return value as? String ?? "(nothing)"
    }

    @Test func findsTheRadiosByGmailsAttribute() async throws {
        let page = try await TestPage(Header().html + QuickSettings().html)
        #expect(try await modes(page) == "pane0=nosplit pane1=vertical pane2=horizontal")
    }

    @Test func findsThemByTheirLabelsWithoutTheAttribute() async throws {
        var panel = QuickSettings()
        panel.modes = [nil, nil, nil]
        let page = try await TestPage(Header().html + panel.html)
        #expect(try await modes(page) == "pane0=nosplit pane1=vertical pane2=horizontal")
    }

    @Test func findsThemInKoreanInAnyOrder() async throws {
        var panel = QuickSettings()
        panel.heading = "읽기 창"
        panel.labels = ["받은편지함 아래", "분할 안함", "받은편지함 오른쪽"]
        panel.modes = [nil, nil, nil]
        let page = try await TestPage(Header().html + panel.html)
        #expect(try await modes(page) == "pane0=horizontal pane1=nosplit pane2=vertical")
    }

    @Test func layoutsItCantTellApartAreNotTaken() async throws {
        // Without the attribute and in an unknown language, pressing a radio could change the
        // user's Gmail to the wrong layout.
        var panel = QuickSettings()
        panel.heading = "?"
        panel.labels = ["ก", "ข", "ค"]
        panel.modes = [nil, nil, nil]
        let page = try await TestPage(Header().html + panel.html)
        #expect(try await modes(page) == "none")
    }

    @Test func rememberedButUnmappableIsStillNotTaken() async throws {
        var panel = QuickSettings()
        panel.labels = ["ก", "ข", "ค"]
        panel.modes = [nil, nil, nil]
        let page = try await TestPage(Header().html + panel.html)
        let print = try await remembered(page, id: "pane0")
        let value = try await page.run("return L.readingPaneOptions(m).outcome", ["m": print])
        #expect(value as? String == "none")
    }

    @Test func anotherRadioGroupInThePanelIsntIt() async throws {
        var panel = QuickSettings()
        panel.extra = #"""
            <div>Density</div>
            <label><input type="radio" id="d0" name="density" checked>Default</label>
            <label><input type="radio" id="d1" name="density">Comfortable</label>
            <label><input type="radio" id="d2" name="density">Compact</label>
            """#
        let page = try await TestPage(Header().html + panel.html)
        #expect(try await modes(page) == "pane0=nosplit pane1=vertical pane2=horizontal")
    }

    @Test func aHiddenEarlierCopyIsSkipped() async throws {
        var hidden = QuickSettings()
        hidden.style = "display:none"
        hidden.name = "old"
        let page = try await TestPage(Header().html + hidden.html.replacingOccurrences(of: "id=\"pane", with: "id=\"old") + QuickSettings().html)
        #expect(try await modes(page) == "pane0=nosplit pane1=vertical pane2=horizontal")
    }

    @Test func ofTwoVisibleCopiesTheLastCounts() async throws {
        var first = QuickSettings()
        first.style = "position:absolute;left:0;top:64px;width:300px"
        let page = try await TestPage(Header().html + first.html.replacingOccurrences(of: "id=\"pane", with: "id=\"first") + QuickSettings().html)
        #expect(try await modes(page) == "pane0=nosplit pane1=vertical pane2=horizontal")
    }

    @Test func aGroupOfFourIsntIt() async throws {
        var panel = QuickSettings()
        panel.labels.append("Below inbox")
        panel.modes.append("horizontal")
        let page = try await TestPage(Header().html + panel.html)
        #expect(try await modes(page) == "none")
    }

    @Test func aClosedPanelHasNone() async throws {
        var panel = QuickSettings()
        panel.style = "display:none"
        let page = try await TestPage(Header().html + panel.html)
        #expect(try await modes(page) == "none")
    }
}

@MainActor
@Suite(.serialized)
struct NotificationOptionsTests {
    /// The found group's state and the radios the reveal would use, or the outcome.
    private func read(_ page: TestPage, includeHidden: Bool = false) async throws -> String {
        let value = try await page.run("""
            const r = L.notificationOptions(document, null, hidden);
            if (!r.found) return r.outcome;
            const g = r.found;
            return [g.state, g.off && g.off.id, g.on && g.on.id].join(' ');
            """, ["hidden": includeHidden])
        return value as? String ?? "(nothing)"
    }

    @Test func readsOff() async throws {
        let page = try await TestPage(NotificationSettings().html)
        #expect(try await read(page) == "off n2 n0")
    }

    @Test(arguments: [0, 1])
    func readsOn(checked: Int) async throws {
        var settings = NotificationSettings()
        settings.checked = checked
        let page = try await TestPage(settings.html)
        #expect(try await read(page) == "on n2 n0")
    }

    @Test func findsThemByValuesAndRowWhenRenamed() async throws {
        var settings = NotificationSettings()
        settings.name = "zz_new"
        let page = try await TestPage(settings.html)
        #expect(try await read(page) == "off n2 n0")
    }

    @Test func findsThemByTheirRowAndLabelsWhenNameAndValuesChange() async throws {
        var settings = NotificationSettings()
        settings.name = "zz_new"
        settings.values = ["a", "b", "c"]
        settings.checked = 0
        let page = try await TestPage(settings.html)
        #expect(try await read(page) == "on n2 n0")
    }

    @Test func findsThemInKorean() async throws {
        var settings = NotificationSettings()
        settings.name = "zz_new"
        settings.values = ["a", "b", "c"]
        settings.rowLabel = "데스크톱 알림:"
        settings.labels = ["새 메일 알림 사용", "중요 메일 알림 사용", "메일 알림 사용 안함"]
        let page = try await TestPage(settings.html)
        #expect(try await read(page) == "off n2 n0")
    }

    @Test func nothingCheckedCantBeTold() async throws {
        var settings = NotificationSettings()
        settings.checked = nil
        let page = try await TestPage(settings.html)
        #expect(try await read(page) == " n2 n0")
    }

    @Test func theRowAloneIsntEnough() async throws {
        var settings = NotificationSettings()
        settings.name = "zz_new"
        settings.values = ["a", "b", "c"]
        settings.labels = ["One", "Two", "Three"]
        settings.checked = 1
        let page = try await TestPage(settings.html)
        // Only the row's label speaks for it, and which radio means off would be unknown.
        #expect(try await read(page) == "none")
    }

    @Test func unrelatedRowsArentIt() async throws {
        var settings = NotificationSettings()
        settings.rowLabel = "Something else:"
        settings.name = "zz_new"
        settings.values = ["a", "b", "c"]
        let page = try await TestPage(settings.html)
        #expect(try await read(page) == "none")
    }

    @Test func readsAPageNotOnScreenOnlyWhenAsked() async throws {
        var settings = NotificationSettings()
        settings.style = "display:none"
        let page = try await TestPage(settings.html)
        #expect(try await read(page) == "none")
        #expect(try await read(page, includeHidden: true) == "off n2 n0")
    }

    @Test func theSettingReaderAnswersFromThePage() async throws {
        var settings = NotificationSettings()
        settings.name = "zz_new"
        let page = try await TestPage(settings.html)
        let answer = try await page.webView.callAsyncJavaScript(
            GmailSettingPage.probe, arguments: ["remembered": NSNull()], in: nil, contentWorld: TestPage.world) as? [String: Any]
        #expect(answer?["state"] as? String == "off")
        let print = FingerprintCoding.fingerprint(answer?["fingerprint"])
        #expect(print?.tag == "input")
        #expect(print?.name == "zz_new")
    }

    @Test func theSettingReaderWaitsForAnUnreadableGroup() async throws {
        var settings = NotificationSettings()
        settings.checked = nil
        let page = try await TestPage(settings.html)
        let answer = try await page.webView.callAsyncJavaScript(
            GmailSettingPage.probe, arguments: ["remembered": NSNull()], in: nil, contentWorld: TestPage.world) as? [String: Any]
        #expect(answer?["state"] as? String == "waiting")
        #expect(answer?["outcome"] as? String == "unreadable")
    }
}

@MainActor
@Suite(.serialized)
struct LocatorScoringTests {
    @Test func similarityOfAnElementToItselfIsOne() async throws {
        let page = try await TestPage(Header().html)
        let value = try await page.run("const p = L.fingerprint(document.getElementById('gear')); return L.similarity(p, p)")
        #expect(value as? Double == 1)
    }

    @Test func similarityIsLowForAnotherElement() async throws {
        let page = try await TestPage(Header().html)
        let value = try await page.run("""
            const f = id => L.fingerprint(document.getElementById(id));
            return L.similarity(f('gear'), f('logo'));
            """)
        #expect((value as? Double ?? 1) < 0.6)
    }

    @Test func similarityOfNothingIsZero() async throws {
        let page = try await TestPage(Header().html)
        #expect(try await page.run("return L.similarity(null, L.fingerprint(document.body))") as? Double == 0)
    }

    @Test func fingerprintsLeaveOutAddressesAndMailDesksOwnMarks() async throws {
        let page = try await TestPage(Header().html)
        let print = try #require(try await page.run("""
            const e = document.getElementById('account');
            e.setAttribute('data-maildesk-hidden', '');
            return L.fingerprint(e);
            """) as? [String: Any])
        #expect(print["label"] as? String == "")
        #expect((print["attrs"] as? [String])?.contains("data-maildesk-hidden") == false)
        #expect((print["attrs"] as? [String])?.contains("id") == false)
    }

    @Test func aThrowingSignalCountsAsNotHolding() async throws {
        let page = try await TestPage("<p id=a></p><p id=b></p>")
        let value = try await page.run("""
            const r = L.pick([...document.querySelectorAll('p')], [
              { name: 'boom', weight: 9, test: () => { throw new Error('x'); } },
              { name: 'isA', weight: 3, test: e => e.id === 'a' },
              { name: 'odd', weight: 5, test: () => NaN },
            ], { threshold: 3 });
            return r.found.id + ' ' + r.via.join();
            """)
        #expect(value as? String == "a isA")
    }

    @Test func noCandidatesIsNone() async throws {
        let page = try await TestPage("")
        let value = try await page.run("const r = L.pick([], [], { threshold: 1 }); return r.outcome + r.via.length")
        #expect(value as? String == "none0")
    }

    @Test(arguments: [
        ("Mail notifications off", "off", true), ("Office", "off", false), ("Turn off.", "off", true),
        ("", "off", false), ("Уведомления отключены", "off", true), ("Notifications désactivées", "off", true),
        ("メール通知オフ", "off", true), ("Settings", "settings", true), ("Settingsxyz", "settings", false),
        ("Google Account settings", "settings", true), ("받은편지함 오른쪽", "vertical", true),
    ])
    func wordsMatchAsWords(text: String, key: String, expected: Bool) async throws {
        let page = try await TestPage("")
        #expect(try await page.run("return L.says(text, key)", ["text": text, "key": key]) as? Bool == expected)
    }
}

/// A mail list with Gmail's toolbar above it: select, refresh and more on the left; the range
/// and the pager (newer, older) on the right.
private struct MailList {
    var newer = #"<div role="button" id="newer" aria-label="Newer" style="width:32px;height:32px"></div>"#
    var older = #"<div role="button" id="older" aria-label="Older" style="width:32px;height:32px"></div>"#
    var range = #"<span>1–50 of 1,234</span>"#
    var extra = ""

    var html: String {
        """
        <div role="main" style="position:absolute;left:250px;top:60px;width:1000px;height:700px">
          <div style="display:flex;align-items:center;height:40px">
            <div role="button" id="select" aria-label="Select" style="width:32px;height:32px"></div>
            <div role="button" id="refresh" aria-label="Refresh" style="width:32px;height:32px"></div>
            <div role="button" id="more" aria-label="More" style="width:32px;height:32px"></div>
            <div style="flex:1"></div>
            \(extra)
            <div style="display:flex;align-items:center;gap:4px">\(range)\(newer)\(older)</div>
          </div>
          <div style="height:640px;overflow-y:auto">
            <table role="grid" style="width:100%">
              <tr><td><div role="button" id="star" aria-label="Older" style="width:20px;height:20px"></div></td><td>row</td></tr>
              <tr><td>row</td><td>row</td></tr>
            </table>
          </div>
        </div>
        """
    }
}

@MainActor
@Suite(.serialized)
struct PagerButtonsTests {
    @Test func findsBothButtons() async throws {
        let page = try await TestPage(MailList().html)
        #expect(try await page.found("L.pagerButtons(null)", element: "r.found.older") == "older")
        #expect(try await page.found("L.pagerButtons(null)", element: "r.found.newer") == "newer")
        #expect(try await page.run("return L.pagerButtons(null).found.range.textContent") as? String == "1–50 of 1,234")
    }

    @Test(arguments: [("다음", "이전"), ("Более новые", "Более старые"), ("Neuere", "Ältere")])
    func findsThemLabelledInOtherLanguages(newer: String, older: String) async throws {
        var list = MailList()
        list.newer = #"<div role="button" id="newer" aria-label="\#(newer)" style="width:32px;height:32px"></div>"#
        list.older = #"<div role="button" id="older" aria-label="\#(older)" style="width:32px;height:32px"></div>"#
        let page = try await TestPage(list.html)
        #expect(try await page.found("L.pagerButtons(null)", element: "r.found.older") == "older")
    }

    @Test func findsThemByStructureInALanguageItDoesntKnow() async throws {
        var list = MailList()
        list.newer = #"<div role="button" id="newer" aria-label="ใหม่กว่า" style="width:32px;height:32px"></div>"#
        list.older = #"<div role="button" id="older" aria-label="เก่ากว่า" style="width:32px;height:32px"></div>"#
        let page = try await TestPage(list.html)
        #expect(try await page.found("L.pagerButtons(null)", element: "r.found.older") == "older")
        #expect(try await page.found("L.pagerButtons(null)", element: "r.found.newer") == "newer")
    }

    @Test func aDisabledNewerButtonStillCounts() async throws {
        // The first page's newer button is disabled, not gone.
        var list = MailList()
        list.newer = #"<div role="button" id="newer" aria-label="Newer" aria-disabled="true" style="width:32px;height:32px"></div>"#
        let page = try await TestPage(list.html)
        #expect(try await page.found("L.pagerButtons(null)", element: "r.found.newer") == "newer")
        #expect(try await page.run("return L.isDisabled(L.pagerButtons(null).found.newer)") as? Bool == true)
        #expect(try await page.run("return L.isDisabled(L.pagerButtons(null).found.older)") as? Bool == false)
    }

    @Test func withoutAPagerNothingIsFound() async throws {
        // A short list: no range, no pager; the row's button labelled Older is not a candidate.
        var list = MailList()
        list.newer = ""
        list.older = ""
        list.range = ""
        let page = try await TestPage(list.html)
        #expect(try await page.found("L.pagerButtons(null)", element: "r.found.older") == "none")
    }

    @Test func aLoneOlderButtonWithoutItsNeighbourIsNotTaken() async throws {
        var list = MailList()
        list.newer = ""
        let page = try await TestPage(list.html)
        #expect(try await page.found("L.pagerButtons(null)", element: "r.found.older") == "none")
    }

    @Test func withoutAMailListNothingIsFound() async throws {
        let page = try await TestPage(#"<div role="main"><div role="button" aria-label="Older"></div></div>"#)
        #expect(try await page.found("L.pagerButtons(null)", element: "r.found.older") == "none")
    }

    @Test func twoPagersAreAmbiguous() async throws {
        var list = MailList()
        list.extra = #"<div style="display:flex;gap:4px"><span>1–20 of 40</span><div role="button" id="newer2" aria-label="Newer" style="width:32px;height:32px"></div><div role="button" id="older2" aria-label="Older" style="width:32px;height:32px"></div></div>"#
        let page = try await TestPage(list.html)
        #expect(try await page.found("L.pagerButtons(null)", element: "r.found.older") == "ambiguous")
    }
}
