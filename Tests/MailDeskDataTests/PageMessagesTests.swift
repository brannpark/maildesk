import Foundation
import MailDeskDomain
import Testing

@testable import MailDeskData

private func item(_ hash: String, _ key: String? = nil, _ name: String = "", _ count: Int = 0) -> GmailMenuSnapshot.Item
{
    GmailMenuSnapshot.Item(hash: hash, key: key ?? hash, name: name, count: count)!
}

/// A tree message's single item, parsed.
private func parsedItem(_ fields: [String: Any]) -> GmailMenuSnapshot.Item? {
    guard case .menu(let items, _, _) = GmailMenuMessage.parse(["type": "tree", "items": [fields]]) else { return nil }
    return items.first
}

struct GmailMenuMessageTests {
    // MARK: Not a message

    @Test(arguments: [
        Raw(nil, "nil"),
        Raw("status", "a string"),
        Raw(5, "a number"),
        Raw(NSNull(), "null"),
        Raw(["type", "status"], "an array"),
        Raw([String: Any](), "an empty dictionary"),
        Raw([1: "status"], "a dictionary with number keys"),
        Raw(["type": 5], "a number as type"),
        Raw(["type": ["status"]], "an array as type"),
        Raw(["type": "bogus"], "an unknown type"),
        Raw(["type": "STATUS", "status": "active"], "a type in capitals"),
        Raw(["type": " status", "status": "active"], "a type with a space"),
        Raw(["kind": "status", "status": "active"], "no type"),
    ])
    func nonMessagesAreNil(_ body: Raw) {
        #expect(GmailMenuMessage.parse(body.value) == nil)
    }

    // MARK: Status

    @Test(arguments: [
        ("active", GmailMenuSnapshot.Status.active),
        ("disabled", .disabled),
        ("pending", .pending),
    ])
    func statuses(_ name: String, _ status: GmailMenuSnapshot.Status) {
        #expect(GmailMenuMessage.parse(["type": "status", "status": name, "reason": ""]) == .status(status))
    }

    @Test func unavailableCarriesItsReason() {
        #expect(
            GmailMenuMessage.parse(["type": "status", "status": "unavailable", "reason": "no menu column"])
                == .status(.unavailable("no menu column")))
    }

    @Test(arguments: [
        Raw(nil, "missing"), Raw(42, "a number"), Raw(["x"], "an array"), Raw(NSNull(), "null"),
    ])
    func unreadableReasonIsEmpty(_ reason: Raw) {
        var message: [String: Any] = ["type": "status", "status": "unavailable"]
        message["reason"] = reason.value
        #expect(GmailMenuMessage.parse(message) == .status(.unavailable("")))
    }

    @Test func longReasonIsCut() {
        let message: [String: Any] = [
            "type": "status", "status": "unavailable",
            "reason": String(repeating: "é", count: 100_000),
        ]
        #expect(
            GmailMenuMessage.parse(message)
                == .status(.unavailable(String(repeating: "é", count: GmailMenuMessage.maxText))))
    }

    @Test(arguments: [
        Raw("bogus", "unknown"), Raw("Active", "capitalised"), Raw("", "empty"),
        Raw(1, "a number"), Raw(true, "a boolean"), Raw(nil, "missing"),
    ])
    func unknownStatusIsNil(_ status: Raw) {
        var message: [String: Any] = ["type": "status"]
        message["status"] = status.value
        #expect(GmailMenuMessage.parse(message) == nil)
    }

    // MARK: Tree

    @Test func readsTheScriptsTree() {
        let message: [String: Any] = [
            "type": "tree",
            "items": [
                ["hash": "#inbox", "key": "#inbox", "name": "Inbox", "count": 12],
                ["hash": "#label/My%20Work", "key": "#label/My Work", "name": "  My Work \n", "count": 0],
            ],
            "current": "#label/My Work",
            "lang": "ko",
        ]
        #expect(
            GmailMenuMessage.parse(message)
                == .menu(
                    items: [item("#inbox", nil, "Inbox", 12), item("#label/My%20Work", "#label/My Work", "My Work")],
                    current: "#label/My Work", language: "ko"))
    }

    @Test(arguments: [
        Raw(nil, "missing"), Raw("[]", "a string"), Raw(3, "a number"),
        Raw(["hash": "#inbox", "key": "#inbox"], "a dictionary"), Raw(NSNull(), "null"),
    ])
    func itemsThatArentAListAreNil(_ items: Raw) {
        var message: [String: Any] = ["type": "tree", "current": "#inbox"]
        message["items"] = items.value
        #expect(GmailMenuMessage.parse(message) == nil)
    }

    @Test func emptyTree() {
        #expect(
            GmailMenuMessage.parse(["type": "tree", "items": [Any]()]) == .menu(items: [], current: nil, language: nil))
    }

    @Test(arguments: [
        Raw("#inbox", "not a dictionary"),
        Raw(7, "a number"),
        Raw(NSNull(), "null"),
        Raw(["key": "#inbox"], "no hash"),
        Raw(["hash": "#inbox"], "no key"),
        Raw(["hash": "inbox", "key": "#inbox"], "hash without #"),
        Raw(["hash": "#inbox", "key": "inbox"], "key without #"),
        Raw(["hash": "#", "key": "#"], "key that is only #"),
        Raw(["hash": "javascript:alert(1)", "key": "#x"], "a script URL as hash"),
        Raw(["hash": " #inbox", "key": "#inbox"], "hash with a leading space"),
        Raw(["hash": 1, "key": "#inbox"], "a number as hash"),
        Raw(["hash": "#inbox", "key": ["#inbox"]], "an array as key"),
        Raw(["hash": "#label/a\nb", "key": "#label/a"], "a two-line hash"),
        Raw(["hash": "#label/a", "key": "#label/a\r\nb"], "a two-line key"),
        Raw(["hash": "#label/a\u{2028}b", "key": "#label/a"], "a hash with a line separator"),
        Raw(["hash": "#" + String(repeating: "x", count: 2000), "key": "#x"], "a huge hash"),
        Raw(["hash": "#x", "key": "#" + String(repeating: "x", count: 2000)], "a huge key"),
    ])
    func badItemsAreDropped(_ bad: Raw) {
        let message: [String: Any] = ["type": "tree", "items": [bad.value as Any, ["hash": "#sent", "key": "#sent"]]]
        #expect(GmailMenuMessage.parse(message) == .menu(items: [item("#sent")], current: nil, language: nil))
    }

    @Test func longestHashIsKept() {
        let long = "#" + String(repeating: "x", count: 1999)
        #expect(parsedItem(["hash": long, "key": long])?.hash == long)
    }

    @Test(arguments: [
        Raw(nil, "missing"), Raw(5, "a number"), Raw(["Inbox"], "an array"), Raw(NSNull(), "null"),
    ])
    func unreadableNameIsEmpty(_ name: Raw) {
        var fields: [String: Any] = ["hash": "#inbox", "key": "#inbox"]
        fields["name"] = name.value
        #expect(parsedItem(fields)?.name == "")
    }

    @Test func longNameIsCut() {
        let name = String(repeating: "가", count: 10_000)
        #expect(parsedItem(["hash": "#inbox", "key": "#inbox", "name": name])?.name.count == GmailMenuMessage.maxText)
    }

    /// Counts arrive as JavaScript numbers (NSNumber from WebKit); anything else is no count.
    @Test(arguments: [
        Raw(3, "3"),
        Raw(NSNumber(value: 3), "NSNumber 3"),
        Raw(7.0, "7.0"),
        Raw(0, "0"),
        Raw(-2, "negative"),
        Raw(-0.0, "negative zero"),
        Raw(1e14, "1e14"),
        Raw(999_999_999_999_999, "just under 1e15"),
        Raw(1e15, "1e15"),
        Raw(-1e15, "-1e15"),
        Raw(Int.max, "Int.max"),
        Raw(Double.greatestFiniteMagnitude, "the largest double"),
        Raw(Double.nan, "NaN"),
        Raw(Double.infinity, "Infinity"),
        Raw(-Double.infinity, "-Infinity"),
        Raw(2.5, "a fraction"),
        Raw(1e-300, "a tiny fraction"),
        Raw(true, "true"),
        Raw(false, "false"),
        Raw(NSNumber(value: true), "NSNumber true"),
        Raw(kCFBooleanTrue as Any, "kCFBooleanTrue"),
        Raw("5", "a numeric string"),
        Raw("", "an empty string"),
        Raw([5], "an array"),
        Raw(NSNull(), "null"),
        Raw(nil, "missing"),
        Raw(Date(), "a date"),
    ])
    func counts(_ count: Raw) {
        var fields: [String: Any] = ["hash": "#inbox", "key": "#inbox"]
        fields["count"] = count.value
        let expected: Int =
            switch count.label {
            case "3", "NSNumber 3": 3
            case "7.0": 7
            case "1e14": 100_000_000_000_000
            case "just under 1e15": 999_999_999_999_999
            default: 0
            }
        #expect(parsedItem(fields)?.count == expected)
    }

    @Test func atMostMaxItemsAreRead() {
        let many = (0..<(GmailMenuSnapshot.maxItems + 100)).map { ["hash": "#label/\($0)", "key": "#label/\($0)"] }
        guard case .menu(let items, _, _) = GmailMenuMessage.parse(["type": "tree", "items": many]) else {
            Issue.record("not a menu")
            return
        }
        #expect(items.count == GmailMenuSnapshot.maxItems)
        #expect(items.last?.hash == "#label/\(GmailMenuSnapshot.maxItems - 1)")
    }

    /// The limit applies before bad items are dropped: a page can't make the parser walk a
    /// million entries by padding the list with junk.
    @Test func junkCountsTowardsTheLimit() {
        let junk = [Any](repeating: 0, count: GmailMenuSnapshot.maxItems)
        let message: [String: Any] = ["type": "tree", "items": junk + [["hash": "#inbox", "key": "#inbox"]]]
        #expect(GmailMenuMessage.parse(message) == .menu(items: [], current: nil, language: nil))
    }

    @Test(arguments: [
        Raw("#inbox", "#inbox"),
        Raw("#label/Ünïcödé 📁", "unicode"),
        Raw("#", "only #"),
        Raw("#" + String(repeating: "a", count: 1999), "2000 characters"),
    ])
    func validCurrentIsKept(_ current: Raw) {
        let message: [String: Any] = ["type": "tree", "items": [Any](), "current": current.value as Any]
        #expect(GmailMenuMessage.parse(message) == .menu(items: [], current: current.value as? String, language: nil))
        #expect(
            GmailMenuMessage.parse(["type": "location", "current": current.value as Any])
                == .location(current.value as! String))
    }

    @Test(arguments: [
        Raw(nil, "missing"),
        Raw("inbox", "without #"),
        Raw("", "empty"),
        Raw(" #inbox", "leading space"),
        Raw("#inbox\n#sent", "two lines"),
        Raw("#inbox\r", "a carriage return"),
        Raw("#inbox\u{85}", "a next-line character"),
        Raw("#" + String(repeating: "a", count: 2000), "2001 characters"),
        Raw(5, "a number"),
        Raw(["#inbox"], "an array"),
        Raw(NSNull(), "null"),
    ])
    func invalidCurrentIsDropped(_ current: Raw) {
        var tree: [String: Any] = ["type": "tree", "items": [Any]()]
        tree["current"] = current.value
        #expect(GmailMenuMessage.parse(tree) == .menu(items: [], current: nil, language: nil))
        var location: [String: Any] = ["type": "location"]
        location["current"] = current.value
        #expect(GmailMenuMessage.parse(location) == nil)
    }

    @Test(arguments: [
        Raw("ko", "ko"), Raw("", ""), Raw("en-GB", "en-GB"),
        Raw(String(repeating: "x", count: 5000), "huge"),
        Raw(5, "a number"), Raw(nil, "missing"),
    ])
    func language(_ lang: Raw) {
        var message: [String: Any] = ["type": "tree", "items": [Any]()]
        message["lang"] = lang.value
        let expected = (lang.value as? String).map { String($0.prefix(16)) }
        #expect(GmailMenuMessage.parse(message) == .menu(items: [], current: nil, language: expected))
    }

    // MARK: Reading pane

    @Test(arguments: ReadingPane.allCases)
    func panes(_ pane: ReadingPane) {
        #expect(GmailMenuMessage.parse(["type": "pane", "mode": pane.rawValue]) == .pane(pane))
    }

    @Test(arguments: [
        Raw("VERTICAL", "capitals"), Raw("split", "unknown"), Raw("", "empty"), Raw(" vertical", "space"),
        Raw(1, "a number"), Raw(nil, "missing"), Raw(NSNull(), "null"),
    ])
    func unknownPaneIsNil(_ mode: Raw) {
        var message: [String: Any] = ["type": "pane"]
        message["mode"] = mode.value
        #expect(GmailMenuMessage.parse(message) == nil)
    }

    // MARK: The mail list drawn

    @Test func drawnNeedsNothingElse() {
        #expect(GmailMenuMessage.parse(["type": "drawn"]) == .drawn)
        #expect(GmailMenuMessage.parse(["type": "drawn", "rows": "lots", "ms": -1]) == .drawn)
        #expect(GmailMenuMessage.parse(["type": "Drawn"]) == nil)
    }

    // MARK: The pager

    @Test func pagerWithRangeAndButtons() {
        let message: [String: Any] = ["type": "pager", "range": " 51–100 of 1,234 ", "older": true, "newer": false]
        #expect(
            GmailMenuMessage.parse(message)
                == .pager(GmailPager(range: "51–100 of 1,234", hasOlder: true, hasNewer: false)))
    }

    @Test func pagerWithoutButtonsIsNoPager() {
        #expect(GmailMenuMessage.parse(["type": "pager"]) == .pager(nil))
        #expect(GmailMenuMessage.parse(["type": "pager", "range": "1–50 of 50"]) == .pager(nil))
    }

    @Test func pagerWithoutARangeKeepsItEmpty() {
        #expect(
            GmailMenuMessage.parse(["type": "pager", "older": false, "newer": true])
                == .pager(GmailPager(range: "", hasOlder: false, hasNewer: true)))
        #expect(
            GmailMenuMessage.parse(["type": "pager", "range": 42, "older": true, "newer": true])
                == .pager(GmailPager(range: "", hasOlder: true, hasNewer: true)))
    }

    /// Each button must say plainly whether it can be pressed.
    @Test(arguments: [
        Raw(["older": true], "older only"), Raw(["newer": false], "newer only"),
        Raw(["older": 1, "newer": 0], "numbers"), Raw(["older": "true", "newer": "false"], "strings"),
        Raw(["older": NSNull(), "newer": true], "null"),
    ])
    func pagerWithUnclearButtonsIsDropped(_ fields: Raw) {
        var message = fields.value as? [String: Any] ?? [:]
        message["type"] = "pager"
        #expect(GmailMenuMessage.parse(message) == nil)
    }

    @Test func hostileRangeIsOneShortLine() {
        let message: [String: Any] = [
            "type": "pager", "range": "1–50\n" + String(repeating: "x", count: 10_000),
            "older": true, "newer": true,
        ]
        guard case .pager(let pager)? = GmailMenuMessage.parse(message) else {
            Issue.record("not a pager")
            return
        }
        #expect(pager?.range.count == GmailPager.maxRange)
        #expect(pager?.range.hasPrefix("1–50 x") == true)
    }

    // MARK: Applying

    private let filled = GmailMenuSnapshot(
        status: .active, items: [item("#inbox"), item("#sent")],
        current: "#sent", language: "en", readingPane: .vertical)

    @Test func activeAndPendingKeepTheItems() {
        for status in [GmailMenuSnapshot.Status.active, .pending] {
            var snapshot = filled
            GmailMenuMessage.status(status).apply(to: &snapshot)
            #expect(snapshot.status == status)
            #expect(snapshot.items == filled.items)
        }
    }

    @Test func unavailableAndDisabledClearTheItems() {
        for status in [GmailMenuSnapshot.Status.unavailable("gone"), .disabled] {
            var snapshot = filled
            GmailMenuMessage.status(status).apply(to: &snapshot)
            #expect(snapshot.status == status)
            #expect(snapshot.items.isEmpty)
            #expect(snapshot.current == "#sent")
        }
    }

    @Test func menuReplacesItemsLocationAndLanguage() {
        var snapshot = filled
        GmailMenuMessage.menu(items: [item("#starred")], current: "#starred", language: "ko").apply(to: &snapshot)
        #expect(
            snapshot
                == GmailMenuSnapshot(
                    status: .active, items: [item("#starred")], current: "#starred",
                    language: "ko", readingPane: .vertical))
    }

    @Test func menuWithoutLocationOrLanguageKeepsThem() {
        var snapshot = filled
        GmailMenuMessage.menu(items: [], current: nil, language: nil).apply(to: &snapshot)
        #expect(snapshot.items.isEmpty)
        #expect(snapshot.current == "#sent")
        #expect(snapshot.language == "en")
    }

    @Test func locationChangesOnlyTheLocation() {
        var snapshot = filled
        GmailMenuMessage.location("#label/Work").apply(to: &snapshot)
        var expected = filled
        expected.current = "#label/Work"
        #expect(snapshot == expected)
    }

    @Test func paneChangesOnlyThePane() {
        var snapshot = filled
        GmailMenuMessage.pane(.horizontal).apply(to: &snapshot)
        var expected = filled
        expected.readingPane = .horizontal
        #expect(snapshot == expected)
    }

    @Test func pagerChangesOnlyThePager() {
        var snapshot = filled
        let pager = GmailPager(range: "1–50 of 60", hasOlder: true, hasNewer: false)
        GmailMenuMessage.pager(pager).apply(to: &snapshot)
        var expected = filled
        expected.pager = pager
        #expect(snapshot == expected)
        GmailMenuMessage.pager(nil).apply(to: &snapshot)
        #expect(snapshot == filled)
    }

    @Test func drawnChangesNothing() {
        var snapshot = filled
        GmailMenuMessage.drawn.apply(to: &snapshot)
        #expect(snapshot == filled)
    }

    /// A hostile tree ends up as a bounded, clean snapshot.
    @Test func hostileTreeEndToEnd() throws {
        let message: [String: Any] = [
            "type": "tree",
            "items": [
                [
                    "hash": "#inbox", "key": "#inbox", "name": String(repeating: "A", count: 1_000_000),
                    "count": Double.nan,
                ],
                ["hash": "#x\n<script>", "key": "#x", "name": "Evil", "count": 5],
                ["hash": "#sent", "key": "#sent", "name": "Sent", "count": -50],
            ],
            "current": "#inbox\nalert(1)",
            "lang": String(repeating: "z", count: 1000),
        ]
        var snapshot = filled
        try #require(GmailMenuMessage.parse(message)).apply(to: &snapshot)
        #expect(snapshot.items.map(\.hash) == ["#inbox", "#sent"])
        #expect(snapshot.items.map(\.count) == [0, 0])
        #expect(snapshot.items[0].name.count == GmailMenuMessage.maxText)
        #expect(snapshot.current == "#sent")
        #expect(snapshot.language == String(repeating: "z", count: 16))
    }
}

// MARK: Notifications

struct GmailNotificationMessageTests {
    @Test func readsTitleAndBody() {
        #expect(
            GmailNotificationMessage.parse(["title": "Ann", "body": "Lunch?", "icon": "x.png"])
                == GmailNotificationMessage(title: "Ann", body: "Lunch?"))
        #expect(GmailNotificationMessage.parse(["title": "Ann", "id": "n12"])?.note == "n12")
    }

    /// The name a click is handed back by: short, letters and digits only.
    @Test(arguments: [
        Raw("", "empty"), Raw("n 1", "a space"), Raw("n1');alert(1)//", "script"), Raw("é1", "not ASCII"),
        Raw(String(repeating: "a", count: 33), "too long"), Raw(12, "a number"), Raw(NSNull(), "null"),
    ])
    func unusableNoteNamesAreDropped(_ id: Raw) {
        var message: [String: Any] = ["title": "Ann"]
        message["id"] = id.value
        #expect(GmailNotificationMessage.parse(message) == GmailNotificationMessage(title: "Ann", body: nil))
    }

    @Test(arguments: [
        Raw(nil, "nil"), Raw("Ann", "a string"), Raw(5, "a number"), Raw(["Ann", "Lunch?"], "an array"),
        Raw(NSNull(), "null"), Raw([1: "Ann"], "a dictionary with number keys"),
    ])
    func nonDictionariesAreNil(_ body: Raw) {
        #expect(GmailNotificationMessage.parse(body.value) == nil)
    }

    @Test(arguments: [
        Raw(nil, "missing"), Raw(5, "a number"), Raw(true, "a boolean"), Raw(["x"], "an array"),
        Raw(NSNull(), "null"), Raw(["k": "v"], "a dictionary"),
    ])
    func unreadableFieldsAreNil(_ value: Raw) {
        var note: [String: Any] = [:]
        note["title"] = value.value
        note["body"] = value.value
        #expect(GmailNotificationMessage.parse(note) == GmailNotificationMessage(title: nil, body: nil))
    }

    @Test func emptyTextsStayEmpty() {
        #expect(
            GmailNotificationMessage.parse(["title": "", "body": ""]) == GmailNotificationMessage(title: "", body: ""))
    }

    @Test func longTextsAreCut() {
        let huge = String(repeating: "😀", count: 100_000)
        let note = GmailNotificationMessage.parse(["title": huge, "body": huge])
        #expect(note?.title?.count == GmailNotificationMessage.maxText)
        #expect(note?.body?.count == GmailNotificationMessage.maxText)
    }
}

struct ActionBarPressTests {
    @Test func aPressNamesItsButtonAndConversations() {
        let press = ActionBarPress.parse(["type": "actionBar", "id": "keep", "conversations": ["a1", 7, "b2"]])
        #expect(press == ActionBarPress(id: "keep", conversations: ["a1", "b2"]))
    }

    @Test func anythingElseIsDropped() {
        let bad: [Any?] = [
            nil, "actionBar", ["type": "pager"], ["type": "actionBar", "conversations": ["a1"]],
            ["type": "actionBar", "id": "", "conversations": ["a1"]],
            ["type": "actionBar", "id": String(repeating: "k", count: 41), "conversations": ["a1"]],
            ["type": "actionBar", "id": "keep", "conversations": "a1"],
        ]
        for body in bad { #expect(ActionBarPress.parse(body) == nil) }
        // A flood is cut before the ids are even looked at.
        let flood = ActionBarPress.parse([
            "type": "actionBar", "id": "k", "conversations": Array(repeating: "a", count: 999),
        ])
        #expect(flood?.conversations.count == ActionBarButton.maxConversations * 2)
    }
}
