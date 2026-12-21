import Foundation
import MailDeskDomain
import Testing

@testable import MailDeskPlatform

/// A list whose second row is ticked, each row carrying its thread id as Gmail does, under an
/// action bar with Gmail's "Mark as read" (`act` 1) and, optionally, a conversation open beside.
private func listWithBar(ticked: Bool = true, open: String = "") -> String {
    let rows = [("r1", "18d2f0a1b2c3d4e5"), ("r2", "18d2f0a1b2c3d4e6")].enumerated().map { index, row in
        let checked = ticked && index == 1 ? "true" : "false"
        return
            #"<tr role="row" id="\#(row.0)"><td><div role="checkbox" aria-checked="\#(checked)" style="width:20px;height:20px"></div></td><td><span data-legacy-thread-id="\#(row.1)">row</span></td></tr>"#
    }
    return #"""
        <div role="main" style="position:absolute;left:250px;top:60px;width:800px;height:600px">
          <div id="bar" style="height:40px;display:flex">
            <div role="button" id="archive" aria-label="Archive" style="width:36px;height:36px"></div>
            <div role="button" id="read" act="1" aria-label="Mark as read" style="width:36px;height:36px"></div>
          </div>
          <div style="height:200px;overflow-y:auto">
            <table role="grid" id="list" style="width:100%">\#(rows.joined())</table>
          </div>
          \#(open)
        </div>
        """#
}

@MainActor
@Suite(.oneFocusedPageAtATime)
struct GmailActionBarTests {
    private let buttons = Scripts.actionBarLiteral([
        ActionBarButton(id: "keep", title: "Keep Offline", iconPath: "M5 3h14v18l-7-4-7 4z")!
    ])

    private func page(_ body: String) async throws -> TestPage {
        try await TestPage(body, userScript: Scripts.gmailNav(enabled: false, buttons: buttons))
    }

    /// Waits for the button to be placed (a click anywhere makes the script look soon).
    private func placed(_ page: TestPage) async throws -> Bool {
        try await page.run("document.body.click()")
        return try await page.wait {
            try await page.run(
                "const b = document.querySelector('[data-maildesk-bar=keep]'); return !!b && b.previousElementSibling.id === 'read' && b.getAttribute('aria-label') === 'Keep Offline'"
            ) as? Bool == true
        }
    }

    private func press(_ page: TestPage) async throws -> [String] {
        try await page.run("document.querySelector('[data-maildesk-bar=keep]').click()")
        _ = try await page.wait { !page.messages.of(type: "actionBar").isEmpty }
        let press = page.messages.of(type: "actionBar").last
        #expect(press?["id"] as? String == "keep")
        return press?["conversations"] as? [String] ?? []
    }

    @Test func theButtonGoesAfterGmailsReadButtonAndNamesTheTickedRows() async throws {
        let page = try await page(listWithBar())
        #expect(try await placed(page))
        #expect(try await press(page) == ["18d2f0a1b2c3d4e6"])
        // Placed again, it isn't added twice.
        try await page.run("document.body.click()")
        try await Task.sleep(for: .milliseconds(500))
        #expect(try await page.run("return document.querySelectorAll('[data-maildesk-bar]').length") as? Int == 1)
    }

    @Test func withNothingTickedItNamesTheConversationOpen() async throws {
        // Gmail's subject carries the id as `thread-f:` and a decimal, where it has no hex one.
        let open = #"<h2 data-thread-perm-id="thread-f:1789123456789012345" style="height:30px">subject</h2>"#
        let page = try await page(listWithBar(ticked: false, open: open))
        #expect(try await placed(page))
        #expect(try await press(page) == [String(UInt64(1_789_123_456_789_012_345), radix: 16)])
    }

    @Test func withNothingToNameItSaysSoAndPostsNoPress() async throws {
        let page = try await page(listWithBar(ticked: false))
        #expect(try await placed(page))
        try await page.run("document.querySelector('[data-maildesk-bar=keep]').click()")
        #expect(
            try await page.wait {
                page.messages.of(type: "actionFailed").contains { $0["action"] as? String == "actionBar" }
            })
        #expect(page.messages.of(type: "actionBar").isEmpty)
    }

    @Test func withoutGmailsReadButtonNothingIsAdded() async throws {
        let page = try await page(
            listWithBar().replacingOccurrences(of: #" act="1" aria-label="Mark as read""#, with: ""))
        try await page.run("document.body.click()")
        try await Task.sleep(for: .milliseconds(600))
        #expect(try await page.run("return document.querySelectorAll('[data-maildesk-bar]').length") as? Int == 0)
    }

    @Test func theLiteralIsJSON() {
        #expect(Scripts.actionBarLiteral([]) == "[]")
        let tricky = ActionBarButton(id: "a", title: "Say \"hi\"\u{2028}</script>", iconPath: "M0 0z")!
        let literal = Scripts.actionBarLiteral([tricky])
        #expect(!literal.contains("\u{2028}"))
        #expect(literal.contains(#"\"hi\""#))
    }
}
