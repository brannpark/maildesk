import Foundation
import MailDeskDomain
import Testing

@testable import MailDeskData

// MARK: Titles

struct TitleCase: Sendable, CustomTestStringConvertible {
    let title: String
    let unread: Int
    let hasCount: Bool
    let email: String?

    init(_ title: String, _ unread: Int, _ hasCount: Bool, _ email: String?) {
        self.title = title
        self.unread = unread
        self.hasCount = hasCount
        self.email = email
    }

    var testDescription: String { title.count > 80 ? String(title.prefix(80)) + "…" : title }
}

struct GmailTitleParserTests {
    @Test(arguments: [
        // Gmail's own titles.
        TitleCase("Inbox (12) - me@example.com - Gmail", 12, true, "me@example.com"),
        TitleCase("Inbox - me@example.com - Gmail", 0, false, "me@example.com"),
        TitleCase("Inbox (0) - me@example.com - Gmail", 0, true, "me@example.com"),
        TitleCase("받은편지함 (3) - me@example.com - Gmail", 3, true, "me@example.com"),
        TitleCase("Входящие (7) - me@example.com - Gmail", 7, true, "me@example.com"),
        TitleCase("Inbox (5) - me@company.example - Company Mail", 5, true, "me@company.example"),
        TitleCase("Gmail", 0, false, nil),
        TitleCase("GMAIL", 0, false, nil),
        TitleCase("me@example.com", 0, false, "me@example.com"),
        // Grouping separators by language.
        TitleCase("Inbox (1,234) - me@example.com - Gmail", 1234, true, "me@example.com"),
        TitleCase("Posteingang (1.234) - me@example.com - Gmail", 1234, true, "me@example.com"),
        TitleCase("Boîte de réception (1 234) - me@example.com - Gmail", 1234, true, "me@example.com"),
        TitleCase("Boîte de réception (1\u{00A0}234) - me@example.com - Gmail", 1234, true, "me@example.com"),
        // Counts that aren't readable are no count.
        TitleCase("Inbox (١٢) - me@example.com - Gmail", 0, false, "me@example.com"),
        TitleCase("Inbox (１２) - me@example.com - Gmail", 0, false, "me@example.com"),
        TitleCase("Inbox (99999999999999999999) - me@example.com - Gmail", 0, false, "me@example.com"),
        TitleCase("Inbox (9223372036854775808) - me@example.com - Gmail", 0, false, "me@example.com"),
        TitleCase("Inbox (9223372036854775807) - me@example.com - Gmail", Int.max, true, "me@example.com"),
        TitleCase("Inbox (-5) - me@example.com - Gmail", 0, false, "me@example.com"),
        TitleCase("Inbox () - me@example.com - Gmail", 0, false, "me@example.com"),
        TitleCase("Inbox ( ) - me@example.com - Gmail", 0, false, "me@example.com"),
        TitleCase("Inbox (,.) - me@example.com - Gmail", 0, false, "me@example.com"),
        TitleCase("Inbox (12 - me@example.com - Gmail", 0, false, "me@example.com"),
        TitleCase("Inbox (½) - me@example.com - Gmail", 0, false, "me@example.com"),
        // Only the view's count: a number after the address isn't the inbox's.
        TitleCase("Inbox - me@example.com (4) - Gmail", 0, false, "me@example.com"),
        TitleCase("Inbox - me@example.com - Gmail (4)", 0, false, "me@example.com"),
        TitleCase("📬 Inbox (2) - me@example.com - Gmail", 2, true, "me@example.com"),
        // An open message's subject may hold other addresses: the account's comes later.
        TitleCase("Hello from boss@other.example - me@example.com - Gmail", 0, false, "me@example.com"),
        TitleCase("Fwd - x@y.example - z@w.example - me@example.com - Gmail", 0, false, "me@example.com"),
        TitleCase("a@b.example wrote - Gmail", 0, false, "a@b.example"),
        // Addresses in odd shapes.
        TitleCase("Inbox - <me@example.com> - Gmail", 0, false, "me@example.com"),
        TitleCase("Inbox - мой@пример.рф - Gmail", 0, false, "мой@пример.рф"),
        TitleCase("Inbox - me@localhost - Gmail", 0, false, nil),
        TitleCase("Inbox - @@@ - Gmail", 0, false, nil),
        TitleCase("@", 0, false, nil),
        TitleCase("Inbox - me@.example - Gmail", 0, false, nil),
    ])
    func readsTitles(_ test: TitleCase) throws {
        let parsed = try #require(GmailTitleParser.parse(test.title))
        #expect(parsed == PageTitle(unread: test.unread, hasCount: test.hasCount, email: test.email))
    }

    @Test(arguments: [
        "", " ", "Sign in - Google Accounts", "Google", "Loading…", "Inbox (12)", "\n\t",
        "mail.google.com", "Error 404 (Not Found)!!1",
    ])
    func titlesThatArentGmailsAreNil(_ title: String) {
        #expect(GmailTitleParser.parse(title) == nil)
    }

    @Test func noTitleIsNil() {
        #expect(GmailTitleParser.parse(nil) == nil)
    }

    @Test func hugeTitlesAreNotRead() throws {
        let limit = GmailTitleParser.maxLength
        let fits = "Inbox (3) - me@example.com - Gmail" + String(repeating: "x", count: limit - 34)
        #expect(fits.count == limit)
        #expect(try #require(GmailTitleParser.parse(fits)).unread == 3)
        #expect(GmailTitleParser.parse(fits + "x") == nil)
        #expect(GmailTitleParser.parse(String(repeating: "Gmail (1) a@b.com ", count: 100_000)) == nil)
    }

    /// The limit counts characters, not bytes: a title of many-byte characters within it is read.
    @Test func limitCountsCharacters() throws {
        let title = "Inbox (1) - me@example.com - Gmail " + String(repeating: "👨‍👩‍👧", count: 900)
        #expect(title.utf8.count > GmailTitleParser.maxLength)
        #expect(try #require(GmailTitleParser.parse(title)).unread == 1)
    }

    @Test(arguments: [
        ("5", true), ("0", true), ("9", true), ("٣", false), ("５", false), ("½", false),
        ("a", false), (" ", false), ("Ⅻ", false),
    ])
    func asciiDigits(_ character: String, _ isDigit: Bool) {
        #expect(Character(character).isASCIIDigit == isDigit)
    }
}

// MARK: Atom feed

/// A feed in Gmail's shape; `fullcount` nil leaves it out.
private func feed(fullcount: String? = "2", head: String = "", entries: [String]) -> Data {
    Data(
        """
        <?xml version="1.0" encoding="UTF-8"?>
        \(head)<feed version="0.3" xmlns="http://purl.org/atom/ns#">
        <title>Gmail - Inbox for me@example.com</title>
        <tagline>New messages in your Gmail Inbox</tagline>
        \(fullcount.map { "<fullcount>\($0)</fullcount>" } ?? "")
        <link rel="alternate" href="https://mail.google.com/mail" type="text/html" />
        <modified>2026-12-11T09:00:00Z</modified>
        \(entries.joined(separator: "\n"))
        </feed>
        """.utf8)
}

private func entry(
    id: String? = "tag:gmail.google.com,2004:1", title: String? = "Lunch",
    issued: String? = "2026-12-11T08:59:00Z", sender: String? = "Ann",
    extra: String = ""
) -> String {
    """
    <entry>
    \(title.map { "<title>\($0)</title>" } ?? "")
    <summary>See you at noon</summary>
    <link rel="alternate" href="https://mail.google.com/mail?account_id=me@example.com&amp;message_id=1" type="text/html" />
    <modified>2026-12-11T08:59:00Z</modified>
    \(issued.map { "<issued>\($0)</issued>" } ?? "")
    \(id.map { "<id>\($0)</id>" } ?? "")
    \(sender.map { "<author><name>\($0)</name><email>ann@example.com</email></author>" } ?? "")
    \(extra)
    </entry>
    """
}

private let noon = ISO8601DateFormatter().date(from: "2026-12-11T08:59:00Z")!

struct AtomFeedParserTests {
    @Test func readsGmailsFeed() throws {
        let summary = try #require(
            AtomFeedParser.parse(
                feed(entries: [
                    entry(id: "tag:gmail.google.com,2004:2", title: "Tom &amp; Jerry &#x263A;", sender: "Bob"),
                    entry(id: "tag:gmail.google.com,2004:1"),
                ])))
        #expect(
            summary
                == FeedSummary(
                    unread: 2,
                    entries: [
                        .init(
                            id: "tag:gmail.google.com,2004:2", arrived: noon, sender: "Bob", subject: "Tom & Jerry ☺"),
                        .init(id: "tag:gmail.google.com,2004:1", arrived: noon, sender: "Ann", subject: "Lunch"),
                    ]))
    }

    @Test func emptyInbox() {
        #expect(AtomFeedParser.parse(feed(fullcount: "0", entries: [])) == FeedSummary(unread: 0, entries: []))
    }

    // MARK: Not a feed

    @Test(arguments: [
        "", "hello", "{\"fullcount\": 3}", "<html><body>Sign in</body></html>",
        "<!DOCTYPE html><html><head><title>Gmail</title></head></html>",
        "<fullcount>3", "<<<>>>", "\u{0}\u{1}\u{2}",
    ])
    func dataThatIsntAFeedIsNil(_ text: String) {
        #expect(AtomFeedParser.parse(Data(text.utf8)) == nil)
    }

    @Test func binaryDataIsNil() {
        #expect(AtomFeedParser.parse(Data((0..<4096).map { UInt8($0 % 256) })) == nil)
    }

    @Test func feedWithoutACountIsNil() {
        #expect(AtomFeedParser.parse(feed(fullcount: nil, entries: [entry()])) == nil)
    }

    // MARK: The count

    @Test(arguments: ["abc", "", " ", "1.5", "1,234", "0x10", "99999999999999999999", "٣", "+", "3 4"])
    func unreadableCountIsNil(_ fullcount: String) {
        #expect(AtomFeedParser.parse(feed(fullcount: fullcount, entries: [entry()])) == nil)
    }

    @Test(arguments: [
        ("7", 7), (" 7\n", 7), ("+7", 7), ("007", 7), ("-3", 0),
        ("9223372036854775807", Int.max), ("-9223372036854775808", 0),
    ])
    func countIsReadAndNeverNegative(_ fullcount: String, _ unread: Int) {
        #expect(AtomFeedParser.parse(feed(fullcount: fullcount, entries: []))?.unread == unread)
    }

    @Test func countInsideAnEntryIsNotTheFeeds() {
        let inside = entry(extra: "<fullcount>99</fullcount>")
        #expect(AtomFeedParser.parse(feed(fullcount: nil, entries: [inside])) == nil)
        #expect(AtomFeedParser.parse(feed(fullcount: "4", entries: [inside]))?.unread == 4)
    }

    @Test func firstReadableCountWins() {
        let data = Data(
            """
            <feed><fullcount>x</fullcount><fullcount>5</fullcount><fullcount>9</fullcount></feed>
            """.utf8)
        #expect(AtomFeedParser.parse(data)?.unread == 5)
    }

    @Test func namespacedCountIsNotGmails() {
        let data = Data("<feed xmlns:x=\"urn:x\"><x:fullcount>5</x:fullcount></feed>".utf8)
        #expect(AtomFeedParser.parse(data) == nil)
    }

    // MARK: Entries

    @Test func entriesWithoutAnIdAreDropped() {
        let summary = AtomFeedParser.parse(
            feed(entries: [
                entry(id: nil, title: "No id"),
                entry(id: "", title: "Empty id"),
                entry(id: "   ", title: "Blank id"),
                entry(id: "kept", title: "Kept"),
            ]))
        #expect(summary?.entries.map(\.id) == ["kept"])
    }

    @Test func repeatedIdsKeepTheFirst() {
        let summary = AtomFeedParser.parse(
            feed(entries: [
                entry(id: "a", title: "First"), entry(id: "b"), entry(id: "a", title: "Again"),
            ]))
        #expect(summary?.entries.map(\.id) == ["a", "b"])
        #expect(summary?.entries.first?.subject == "First")
    }

    @Test(arguments: [
        "yesterday", "", "2026-13-45T00:00:00Z", "2026-12-11", "2026-12-11 08:59:00",
        "2026-12-11T08:59:00.123Z", "1765443540",
    ])
    func unreadableDatesAreNil(_ issued: String) throws {
        let summary = try #require(AtomFeedParser.parse(feed(entries: [entry(issued: issued)])))
        #expect(summary.entries.count == 1)
        #expect(summary.entries[0].arrived == nil)
    }

    @Test func missingFieldsAreNil() throws {
        let summary = try #require(AtomFeedParser.parse(feed(entries: [entry(title: nil, issued: nil, sender: nil)])))
        #expect(summary.entries == [.init(id: "tag:gmail.google.com,2004:1", arrived: nil, sender: nil, subject: nil)])
    }

    @Test func blankTextsAreNil() throws {
        let summary = try #require(AtomFeedParser.parse(feed(entries: [entry(title: " \n\t ", sender: "  ")])))
        #expect(summary.entries[0].subject == nil)
        #expect(summary.entries[0].sender == nil)
    }

    @Test func timeZonesAreRead() throws {
        let summary = try #require(AtomFeedParser.parse(feed(entries: [entry(issued: "2026-12-11T17:59:00+09:00")])))
        #expect(summary.entries[0].arrived == noon)
    }

    @Test func hugeTextsAreCut() throws {
        let huge = String(repeating: "x", count: 1_000_000)
        let summary = try #require(AtomFeedParser.parse(feed(entries: [entry(id: huge, title: huge, sender: huge)])))
        let only = try #require(summary.entries.first)
        #expect(only.id.count == AtomFeedParser.maxText)
        #expect(only.subject?.count == AtomFeedParser.maxText)
        #expect(only.sender?.count == AtomFeedParser.maxText)
    }

    /// Entities split a text into many pieces; past the limit the rest is skipped, not kept.
    @Test func textsInManyPiecesAreCut() throws {
        let pieces = String(repeating: "a&amp;", count: 50_000)
        let summary = try #require(AtomFeedParser.parse(feed(entries: [entry(title: pieces)])))
        let subject = try #require(summary.entries.first?.subject)
        #expect(subject.count == AtomFeedParser.maxText)
        #expect(subject.hasPrefix("a&a&"))
    }

    @Test func entriesPastTheCapAreNotRead() throws {
        let many = (0..<(AtomFeedParser.maxEntries + 30)).map { entry(id: "id\($0)") }
        let summary = try #require(AtomFeedParser.parse(feed(fullcount: "80", entries: many)))
        #expect(summary.unread == 80)
        #expect(summary.entries.map(\.id) == (0..<AtomFeedParser.maxEntries).map { "id\($0)" })
    }

    @Test func entriesWithoutIdsDontCountTowardsTheCap() throws {
        let many = (0..<100).map { entry(id: $0.isMultiple(of: 2) ? nil : "id\($0)") }
        let summary = try #require(AtomFeedParser.parse(feed(entries: many)))
        #expect(summary.entries.count == AtomFeedParser.maxEntries)
        #expect(summary.entries.last?.id == "id99")
    }

    // MARK: Odd structure

    @Test func authorOutsideAnEntryIsIgnored() throws {
        let data = feed(
            head: "",
            entries: [
                "<author><name>Feed owner</name></author>",
                entry(sender: nil),
            ])
        let summary = try #require(AtomFeedParser.parse(data))
        #expect(summary.entries.map(\.sender) == [nil])
    }

    @Test func onlyTheAuthorsNameIsTheSender() throws {
        let summary = try #require(
            AtomFeedParser.parse(
                feed(entries: [
                    entry(
                        id: "real", title: "Subject", sender: nil,
                        extra:
                            "<name>Not in author</name><author><id>fake</id><title>Fake</title><name>Ann</name></author>"
                    )
                ])))
        #expect(summary.entries == [.init(id: "real", arrived: noon, sender: "Ann", subject: "Subject")])
    }

    @Test func nestedEntriesKeepOnlyCompleteOnes() throws {
        let data = feed(entries: ["<entry><id>outer</id><entry><id>inner</id></entry><id>late</id></entry>"])
        let summary = try #require(AtomFeedParser.parse(data))
        #expect(summary.entries.map(\.id) == ["inner"])
    }

    @Test func markupInsideATextKeepsOnlyItsEnd() throws {
        let summary = try #require(AtomFeedParser.parse(feed(entries: [entry(title: "Hello <b>bold</b> world")])))
        #expect(summary.entries[0].subject == "world")
    }

    /// XMLParser hands CDATA over as text when the delegate has no CDATA method; it is read
    /// like any other text, markup characters and all, and still cut at the limit.
    @Test func cdataIsReadAsText() throws {
        let long = String(repeating: "c", count: 1000)
        let summary = try #require(
            AtomFeedParser.parse(
                feed(entries: [
                    entry(id: "a", title: "<![CDATA[Hi <there>]]>"), entry(id: "b", title: "<![CDATA[\(long)]]>"),
                ])))
        #expect(summary.entries.map(\.subject) == ["Hi <there>", String(long.prefix(AtomFeedParser.maxText))])
    }

    /// A body cut off mid-way keeps the count and the entries that were complete.
    @Test func truncatedFeedKeepsCompleteEntries() throws {
        var text = String(decoding: feed(fullcount: "3", entries: [entry(id: "a"), entry(id: "b")]), as: UTF8.self)
        text = String(text.prefix(upTo: text.range(of: "<id>b")!.lowerBound))
        let summary = try #require(AtomFeedParser.parse(Data(text.utf8)))
        #expect(summary.unread == 3)
        #expect(summary.entries.map(\.id) == ["a"])
    }

    @Test func otherEncodingsAreRead() throws {
        let text = String(decoding: feed(entries: [entry(title: "Grüße")]), as: UTF8.self)
            .replacingOccurrences(of: "UTF-8", with: "UTF-16")
        let data = try #require(text.data(using: .utf16))
        #expect(AtomFeedParser.parse(data)?.entries.first?.subject == "Grüße")
    }

    // MARK: Entities

    /// External entities are never fetched: a file's contents must not reach the summary.
    @Test func externalEntitiesAreNotResolved() throws {
        let secret = "SECRET-\(UUID().uuidString)"
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("xxe-\(UUID().uuidString).txt")
        try Data(secret.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let head = "<!DOCTYPE feed [<!ENTITY xxe SYSTEM \"\(file.absoluteString)\">]>\n"
        let data = feed(
            fullcount: "1", head: head,
            entries: [
                entry(id: "a&xxe;", title: "Hi &xxe;", sender: "&xxe;")
            ])
        let summary = AtomFeedParser.parse(data)
        let texts = (summary?.entries ?? []).flatMap { [$0.id, $0.subject ?? "", $0.sender ?? ""] }
        #expect(!texts.contains { $0.contains(secret) })
    }

    @Test func externalEntityInTheCountIsNotResolved() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("xxe-\(UUID().uuidString).txt")
        try Data("42".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let data = Data(
            """
            <?xml version="1.0"?>
            <!DOCTYPE feed [<!ENTITY n SYSTEM "\(file.absoluteString)">]>
            <feed><fullcount>&n;</fullcount></feed>
            """.utf8)
        #expect(AtomFeedParser.parse(data)?.unread != 42)
    }

    /// Nested entity expansion ("billion laughs") ends quickly and keeps texts short.
    @Test(.timeLimit(.minutes(1)))
    func entityExpansionIsBounded() {
        var head = "<!DOCTYPE feed [<!ENTITY l0 \"lollollollollollollollollollol\">"
        for level in 1...9 {
            let previous = "&l\(level - 1);"
            head += "<!ENTITY l\(level) \"\(String(repeating: previous, count: 10))\">"
        }
        head += "]>\n"
        let summary = AtomFeedParser.parse(feed(fullcount: "1", head: head, entries: [entry(title: "&l9;")]))
        for item in summary?.entries ?? [] {
            #expect((item.subject?.count ?? 0) <= AtomFeedParser.maxText)
        }
    }

    /// Entities the document declares itself are not expanded into texts (Gmail's feed uses only
    /// the predefined ones, like &amp;), so their contents never reach the summary.
    @Test func declaredEntitiesAreNotExpanded() throws {
        let head = "<!DOCTYPE feed [<!ENTITY who \"Ann\">]>\n"
        let summary = try #require(AtomFeedParser.parse(feed(head: head, entries: [entry(sender: "&who; Lee")])))
        #expect(summary.entries.first?.sender == "Lee")
    }
}
