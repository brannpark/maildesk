import Foundation
import Testing

@testable import MailDeskDomain

private func item(_ key: String, _ name: String = "", count: Int = 0, hash: String? = nil) -> GmailMenuSnapshot.Item {
    GmailMenuSnapshot.Item(hash: hash ?? key, key: key, name: name, count: count)!
}

struct MailboxCatalogTests {
    @Test func allSystemFoldersAlwaysCome() {
        let entries = MailboxCatalog.entries(from: [], language: "")
        #expect(entries.map(\.key) == SystemFolder.allCases.map(\.rawValue))
        #expect(entries.map(\.name).first == "Inbox")
        #expect(entries.allSatisfy { $0.count == 0 && $0.depth == 0 })
        #expect(entries.first?.kind == .system(.inbox))
        #expect(entries.first?.id == "#inbox")
    }

    @Test(arguments: [
        ("ko", "받은편지함"), ("KO-kr", "받은편지함"), (" ru ", "Входящие"), ("en-GB", "Inbox"),
        ("de", "Inbox"), ("", "Inbox"), ("k", "Inbox"), ("\n", "Inbox"), ("zz-ko", "Inbox"),
    ])
    func foldedFoldersUseThePageLanguage(language: String, inbox: String) {
        #expect(MailboxCatalog.entries(from: [], language: language).first?.name == inbox)
    }

    @Test func everyLanguageNamesEveryFolder() {
        for (_, names) in MailboxCatalog.names {
            #expect(Set(names.keys) == Set(SystemFolder.allCases))
        }
    }

    @Test func reportedFoldersKeepGmailsNamesCountsAndHashes() {
        let entries = MailboxCatalog.entries(
            from: [
                item("#inbox", "Boîte", count: 4, hash: "#inbox?x"),
                item("#sent", "  "),
            ], language: "en")
        #expect(entries[0].name == "Boîte")
        #expect(entries[0].count == 4)
        #expect(entries[0].hash == "#inbox?x")
        // A blank name falls back to the language's.
        #expect(entries[4].name == "Sent")
    }

    @Test func categoriesAndLabelsFollowInPageOrder() {
        let entries = MailboxCatalog.entries(
            from: [
                item("#label/Work/Team", "Team", count: 2), item("#category/social", "Social"),
                item("#label/Work"), item("#category/"), item("#label/"), item("#label//"), item("#category/promos"),
                item("#unknown", "Other"), item("#label/A//B"),
            ], language: "en")
        let extra = entries.dropFirst(SystemFolder.allCases.count)
        #expect(
            extra.map(\.key) == [
                "#category/social", "#category/promos", "#label/Work/Team", "#label/Work",
                "#label/A//B",
            ])
        #expect(extra.map(\.name) == ["Social", "promos", "Team", "Work", "B"])
        #expect(extra.map(\.depth) == [0, 0, 1, 0, 1])
        #expect(extra.map(\.kind) == [.category, .category, .label, .label, .label])
        #expect(extra.first(where: { $0.key == "#label/Work/Team" })?.count == 2)
    }

    @Test func duplicateKeysCountOnce() {
        let entries = MailboxCatalog.entries(
            from: [
                item("#label/X", "First"), item("#label/X", "Second"),
                item("#inbox", "In", count: 1), item("#inbox", "Again", count: 9),
            ],
            language: "en")
        #expect(entries.filter { $0.key == "#label/X" }.map(\.name) == ["First"])
        #expect(entries[0].name == "In")
        #expect(entries[0].count == 1)
    }

    @Test func match() {
        let entries = MailboxCatalog.entries(
            from: [item("#label/A"), item("#label/A/B"), item("#label/AB")],
            language: "en")
        #expect(MailboxCatalog.match("#inbox", in: entries)?.key == "#inbox")
        #expect(MailboxCatalog.match("#inbox/FMfcgz", in: entries)?.key == "#inbox")
        #expect(MailboxCatalog.match("#label/A/B/msg", in: entries)?.key == "#label/A/B")
        #expect(MailboxCatalog.match("#label/AB", in: entries)?.key == "#label/AB")
        #expect(MailboxCatalog.match("#label/A", in: entries)?.key == "#label/A")
        #expect(MailboxCatalog.match("#inboxes", in: entries) == nil)
        #expect(MailboxCatalog.match("", in: entries) == nil)
        #expect(MailboxCatalog.match("#settings/general", in: entries) == nil)
        #expect(MailboxCatalog.match("#inbox", in: []) == nil)
    }
}

struct PagePoolTests {
    private let ids = (0..<5).map { _ in UUID() }

    @Test(arguments: [(0, 1), (-5, 1), (Int.min, 1), (1, 1), (3, 3), (Int.max, Int.max)])
    func limitIsAtLeastOne(limit: Int, expected: Int) {
        #expect(PagePool(limit: limit).limit == expected)
    }

    @Test func defaultLimit() {
        #expect(PagePool().limit == PagePool.defaultLimit)
    }

    @Test func keepsTheMostRecent() {
        var pool = PagePool(limit: 2)
        #expect(run { pool.select(ids[0]) }.isEmpty)
        #expect(run { pool.select(ids[1]) }.isEmpty)
        #expect(run { pool.select(ids[2]) } == [ids[0]])
        #expect(pool.recent == [ids[2], ids[1]])
        #expect(run { pool.select(ids[1]) }.isEmpty)
        #expect(pool.recent == [ids[1], ids[2]])
        #expect(run { pool.select(ids[1]) }.isEmpty)
        #expect(pool.keeps(ids[2]))
        #expect(!pool.keeps(ids[0]))
    }

    @Test func removeForgets() {
        var pool = PagePool(limit: 2)
        pool.select(ids[0])
        pool.select(ids[1])
        pool.remove(ids[0])
        pool.remove(ids[4])
        #expect(pool.recent == [ids[1]])
        #expect(run { pool.select(ids[2]) }.isEmpty)
    }

    @Test func zeroLimitStillKeepsTheSelected() {
        var pool = PagePool(limit: 0)
        pool.select(ids[0])
        #expect(run { pool.select(ids[1]) } == [ids[0]])
        #expect(pool.keeps(ids[1]))
    }
}

struct AppearanceTests {
    @Test(
        arguments: [
            (1.0, 1.0, 1.0, 1.0, Appearance.light), (0, 0, 0, 1, .dark), (0.2, 0.2, 0.2, 1, .dark),
            (0.5, 0.5, 0.5, 1, .light), (0.1, 0.9, 0.1, 1, .light), (0.9, 0.1, 0.9, 1, .dark),
            (2, 2, 2, 5, .light), (-1, -1, -1, 1, .dark), (.infinity, .infinity, .infinity, 1, .light),
            (-.infinity, 0, 0, .infinity, .dark), (.nan, .nan, .nan, 1, .dark), (.nan, 1, .nan, 1, .light),
        ] as [(Double, Double, Double, Double, Appearance)])
    func luminanceDecides(red: Double, green: Double, blue: Double, alpha: Double, expected: Appearance) {
        #expect(Appearance.of(red: red, green: green, blue: blue, alpha: alpha) == expected)
    }

    @Test(arguments: [0.5, 0.0, -1, .nan, -.infinity, 0.49])
    func transparentSaysNothing(alpha: Double) {
        #expect(Appearance.of(red: 0, green: 0, blue: 0, alpha: alpha) == nil)
    }
}

struct DownloadNameTests {
    @Test(arguments: [
        ("report.pdf", "report.pdf"), ("../../x", "x"), ("../../etc/passwd", "passwd"), ("..", "Attachment"),
        (".", "Attachment"), ("", "Attachment"), ("   ", "Attachment"), ("/", "Attachment"), ("\\", "Attachment"),
        ("//", "Attachment"), ("...", "Attachment"), ("a\\b\\c.txt", "c.txt"), ("..\\..\\win.ini", "win.ini"),
        (".bashrc", "bashrc"), ("...hidden", "hidden"), (". .profile", "profile"), (" . x", "x"),
        ("na\u{0}me\n.pdf", "name.pdf"), ("\u{7}bell\r\t.txt", "bell.txt"), ("evil\u{202E}fdp.exe", "evilfdp.exe"),
        ("  spaced name.txt  ", "spaced name.txt"), ("dir/", "dir"), ("/abs/path/file.zip", "file.zip"),
        ("\n\n", "Attachment"), ("\u{0}", "Attachment"), ("名前.pdf", "名前.pdf"), ("file.", "file."),
        ("~", "~"), ("a/..", "Attachment"), ("a/.", "Attachment"),
    ])
    func sanitized(suggested: String, expected: String) {
        #expect(DownloadName.sanitized(suggested) == expected)
    }

    @Test func freeNameIsKeptWhenFree() {
        #expect(DownloadName.free("a.pdf", exists: { _ in false }, unique: { "never" }) == "a.pdf")
    }

    @Test(arguments: [
        ("report.pdf", "report (1).pdf"), ("archive.tar.gz", "archive.tar (1).gz"),
        ("noext", "noext (1)"), ("bashrc.", "bashrc (1)."), (".gz", ".gz (1)"),
    ])
    func numbersAreAdded(name: String, expected: String) {
        #expect(DownloadName.free(name, exists: { $0 == name }, unique: { "never" }) == expected)
    }

    @Test func smallestFreeNumberWins() {
        let taken: Set = ["a.txt", "a (1).txt", "a (2).txt", "a (4).txt"]
        #expect(DownloadName.free("a.txt", exists: taken.contains, unique: { "never" }) == "a (3).txt")
    }

    @Test func everyNumberTakenAddsTheUniquePart() {
        var asked = 0
        let name = DownloadName.free(
            "a.txt",
            exists: { _ in
                asked += 1
                return true
            }, unique: { "2026-12-11" })
        #expect(name == "a (2026-12-11).txt")
        #expect(asked == DownloadName.maxNumber + 1)
    }

    @Test func splitting() {
        #expect(DownloadName.split("a.b.c") == ("a.b", ".c"))
        #expect(DownloadName.split(".hidden") == (".hidden", ""))
        #expect(DownloadName.split("") == ("", ""))
    }
}

struct OrphanStoresTests {
    private let account = UUID()
    private let open = UUID()
    private let orphan = UUID()
    private let other = UUID()

    @Test func findsStoresOfNobody() {
        let names = [
            account.uuidString, open.uuidString, orphan.uuidString, ".DS_Store", "", "not-a-uuid",
            orphan.uuidString.lowercased(), other.uuidString.lowercased(), "../" + other.uuidString,
            other.uuidString + " ",
        ]
        let found = OrphanStores.find(folderNames: names, accounts: [account], open: [open])
        #expect(found == [orphan, other])
    }

    @Test func nothingToFind() {
        #expect(OrphanStores.find(folderNames: [], accounts: [], open: []).isEmpty)
        #expect(OrphanStores.find(folderNames: [account.uuidString], accounts: [account], open: []).isEmpty)
    }

    @Test func removalDelaysArePositive() {
        #expect(!OrphanStores.removalDelays.isEmpty)
        #expect(OrphanStores.removalDelays.allSatisfy { $0 > 0 })
    }
}

struct SignInCookiesTests {
    private func cookie(_ name: String, _ domain: String, _ value: String = "v") -> SignInCookies.Cookie {
        SignInCookies.Cookie(name: name, domain: domain, value: value)
    }

    @Test(arguments: [
        (".google.com", "mail.google.com", true), ("google.com", "mail.google.com", true),
        ("google.com", "google.com", true), (".GOOGLE.com", "Mail.Google.COM", true),
        ("mail.google.com", "mail.google.com", true), ("mail.google.com", "google.com", false),
        ("google.com", "notgoogle.com", false), ("google.com", "google.com.evil.com", false),
        ("", "google.com", false), (".", "google.com", false), ("google.com", "", false),
        ("oogle.com", "google.com", false),
    ])
    func applies(domain: String, host: String, expected: Bool) {
        #expect(cookie("SID", domain).applies(to: host) == expected)
    }

    @Test(arguments: [".google.com", "google.com", "accounts.google.com", ".MAIL.GOOGLE.COM"])
    func sessionCookieSignsIn(domain: String) {
        #expect(SignInCookies.isSignedIn([cookie("NID", domain), cookie("SID", domain)]))
    }

    @Test(arguments: [
        [], [SignInCookies.Cookie(name: "SID", domain: ".google.com", value: "")],
        [SignInCookies.Cookie(name: "sid", domain: ".google.com", value: "x")],
        [SignInCookies.Cookie(name: "HSID", domain: ".google.com", value: "x")],
        [SignInCookies.Cookie(name: "SID", domain: "notgoogle.com", value: "x")],
        [SignInCookies.Cookie(name: "SID", domain: ".google.com.evil.com", value: "x")],
        [SignInCookies.Cookie(name: "SID", domain: "evil.com", value: "x")],
        [SignInCookies.Cookie(name: "SID", domain: "", value: "x")],
        [SignInCookies.Cookie(name: " SID", domain: ".google.com", value: "x")],
    ])
    func otherCookiesDont(cookies: [SignInCookies.Cookie]) {
        #expect(!SignInCookies.isSignedIn(cookies))
    }
}

struct PageTitleTests {
    @Test func normalizes() {
        let title = PageTitle(unread: -3, hasCount: true, email: "not an address")
        #expect(title.unread == 0)
        #expect(title.email == nil)
        #expect(PageTitle(unread: 3, hasCount: true, email: " me@x.com ").email == "me@x.com")
    }

    @Test(arguments: [("", 5), ("inbox", 5), ("INBOX", 5), ("Inbox?compose=new", 5)])
    func inboxViewsCount(view: String, expected: Int) {
        #expect(PageTitle(unread: 5, hasCount: true, email: "me@x.com").inboxCount(view: view) == expected)
        // Without a shown count the inbox has none unread.
        #expect(PageTitle(unread: 0, hasCount: false, email: "me@x.com").inboxCount(view: view) == 0)
    }

    @Test func openMessageCountsOnlyAShownCount() {
        #expect(PageTitle(unread: 2, hasCount: true, email: "me@x.com").inboxCount(view: "inbox/FMfc") == 2)
        #expect(PageTitle(unread: 0, hasCount: false, email: "me@x.com").inboxCount(view: "inbox/FMfc") == nil)
    }

    @Test(arguments: ["starred", "sent", "inboxes", "label/inbox", "#inbox", " inbox", "search/inbox", "inbox "])
    func otherViewsDontCount(view: String) {
        #expect(PageTitle(unread: 5, hasCount: true, email: "me@x.com").inboxCount(view: view) == nil)
    }

    @Test func loadingTitleHasNoCount() {
        #expect(PageTitle(unread: 0, hasCount: false, email: nil).inboxCount(view: "inbox") == nil)
        #expect(PageTitle(unread: 7, hasCount: true, email: nil).inboxCount(view: "") == nil)
    }
}

struct UnreadTallyTests {
    private let a = UUID()
    private let b = UUID()

    @Test func setAndTotal() {
        var tally = UnreadTally()
        #expect(tally.total == 0)
        #expect(tally.badgeLabel == nil)
        #expect(run { tally.set(3, for: a) })
        #expect(!run { tally.set(3, for: a) })
        #expect(run { tally.set(4, for: b) })
        #expect(tally.total == 7)
        #expect(tally.badgeLabel == "7")
        #expect(tally.count(for: a) == 3)
        #expect(tally.count(for: UUID()) == 0)
        #expect(run { tally.set(nil, for: a) })
        #expect(!run { tally.set(nil, for: a) })
        #expect(tally.values[a] == nil)
        #expect(tally.total == 4)
    }

    @Test(arguments: [-1, -100, Int.min])
    func negativeCountsAreZero(count: Int) {
        var tally = UnreadTally()
        #expect(run { tally.set(count, for: a) })
        #expect(tally.count(for: a) == 0)
        #expect(tally.values[a] == 0)
        #expect(!run { tally.set(0, for: a) })
        #expect(tally.badgeLabel == nil)
    }

    @Test func totalStopsAtMax() {
        var tally = UnreadTally()
        tally.set(.max, for: a)
        tally.set(1, for: b)
        tally.set(.max, for: UUID())
        #expect(tally.total == .max)
        #expect(tally.badgeLabel == String(Int.max))
    }
}

struct FeedSummaryTests {
    @Test func normalizes() {
        let date = Date()
        let summary = FeedSummary(
            unread: -4,
            entries: [
                .init(id: "", arrived: date, sender: "x", subject: "y"),
                .init(id: "1", arrived: date, sender: "  Ann \n", subject: " \t "),
                .init(id: "2", arrived: nil, sender: nil, subject: nil),
                .init(id: "1", arrived: nil, sender: "dupe", subject: "dupe"),
            ])
        #expect(summary.unread == 0)
        #expect(summary.entries.map(\.id) == ["1", "2"])
        #expect(summary.entries[0].sender == "Ann")
        #expect(summary.entries[0].subject == nil)
        #expect(summary.entries[0].arrived == date)
    }
}

struct NewMailDetectorTests {
    private let id = UUID()
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func entry(_ id: String, _ arrived: Date?, sender: String? = "S", subject: String? = "T")
        -> FeedSummary.Entry
    {
        .init(id: id, arrived: arrived, sender: sender, subject: subject)
    }

    @Test func firstCheckIsABaseline() {
        var detector = NewMailDetector()
        #expect(run { detector.check(FeedSummary(unread: 5, entries: [entry("a", start)]), for: id, at: start) } == nil)
    }

    @Test func newArrivalsAreFound() {
        var detector = NewMailDetector()
        _ = detector.check(FeedSummary(unread: 1, entries: [entry("a", start)]), for: id, at: start)
        let later = start.addingTimeInterval(60)
        let summary = FeedSummary(unread: 2, entries: [entry("b", later), entry("a", start)])
        let mail = detector.check(summary, for: id, at: later)
        #expect(mail == NewMail(count: 1, newest: entry("b", later)))
        // The same feed again: nothing new.
        #expect(run { detector.check(summary, for: id, at: later.addingTimeInterval(60)) } == nil)
    }

    @Test func oldMailComingIntoViewOrMarkedUnreadIsNotNew() {
        var detector = NewMailDetector()
        _ = detector.check(FeedSummary(unread: 1, entries: [entry("a", start)]), for: id, at: start)
        let old = start.addingTimeInterval(-3600)
        let summary = FeedSummary(unread: 2, entries: [entry("a", start), entry("old", old)])
        #expect(run { detector.check(summary, for: id, at: start.addingTimeInterval(60)) } == nil)
    }

    @Test func entriesWithoutDateAreNotNew() {
        var detector = NewMailDetector()
        _ = detector.check(FeedSummary(unread: 0, entries: []), for: id, at: start)
        let summary = FeedSummary(unread: 1, entries: [entry("x", nil)])
        #expect(run { detector.check(summary, for: id, at: start.addingTimeInterval(60)) } == nil)
    }

    @Test func mailWithinTheClockSlackStillCounts() {
        var detector = NewMailDetector()
        _ = detector.check(FeedSummary(unread: 0, entries: []), for: id, at: start)
        // Arrived a minute before the last check, but the feed listed it only now.
        let late = start.addingTimeInterval(-60)
        let mail = detector.check(
            FeedSummary(unread: 1, entries: [entry("x", late)]), for: id, at: start.addingTimeInterval(60))
        #expect(mail?.count == 1)
        // Exactly at the slack's edge is not new.
        var edge = NewMailDetector()
        _ = edge.check(FeedSummary(unread: 0, entries: []), for: id, at: start)
        let atEdge = start.addingTimeInterval(-NewMailDetector.clockSlack)
        #expect(run { edge.check(FeedSummary(unread: 1, entries: [entry("x", atEdge)]), for: id, at: start) } == nil)
    }

    @Test func clockGoingBackwardsDoesNotInventMail() {
        var detector = NewMailDetector()
        let summary = FeedSummary(unread: 1, entries: [entry("a", start)])
        _ = detector.check(summary, for: id, at: start)
        #expect(run { detector.check(summary, for: id, at: start.addingTimeInterval(-86_400)) } == nil)
        // Mail arriving after the earlier "since" is still new afterwards.
        let mail = detector.check(
            FeedSummary(unread: 2, entries: [entry("b", start), entry("a", start)]),
            for: id, at: start.addingTimeInterval(-86_000))
        #expect(mail?.newest.id == "b")
    }

    @Test func allListedNewUsesTheCountRise() {
        var detector = NewMailDetector()
        _ = detector.check(FeedSummary(unread: 3, entries: [entry("a", start)]), for: id, at: start)
        let later = start.addingTimeInterval(60)
        let mail = detector.check(
            FeedSummary(unread: 30, entries: [entry("c", later), entry("b", later)]),
            for: id, at: later)
        #expect(mail?.count == 27)
        #expect(mail?.newest.id == "c")
    }

    @Test func countFallingKeepsTheListedNumber() {
        var detector = NewMailDetector()
        _ = detector.check(FeedSummary(unread: 10, entries: []), for: id, at: start)
        let later = start.addingTimeInterval(60)
        let mail = detector.check(
            FeedSummary(unread: 1, entries: [entry("c", later), entry("b", later)]),
            for: id, at: later)
        #expect(mail?.count == 2)
    }

    @Test func someListedNewIgnoresTheCount() {
        var detector = NewMailDetector()
        _ = detector.check(FeedSummary(unread: 1, entries: [entry("a", start)]), for: id, at: start)
        let later = start.addingTimeInterval(60)
        let mail = detector.check(
            FeedSummary(unread: 50, entries: [entry("b", later), entry("a", start)]),
            for: id, at: later)
        #expect(mail?.count == 1)
    }

    @Test func afterAPageClosedMailSinceThenIsNew() {
        var detector = NewMailDetector()
        detector.pageClosed(id, at: start)
        let later = start.addingTimeInterval(1)
        let mail = detector.check(
            FeedSummary(unread: 40, entries: [entry("b", later), entry("a", start)]),
            for: id, at: later)
        // No count was known before: only what is listed.
        #expect(mail?.count == 1)
        #expect(mail?.newest.id == "b")
    }

    @Test func forgetMakesTheNextCheckABaseline() {
        var detector = NewMailDetector()
        _ = detector.check(FeedSummary(unread: 0, entries: []), for: id, at: start)
        detector.forget(id)
        detector.forget(UUID())
        let later = start.addingTimeInterval(60)
        #expect(run { detector.check(FeedSummary(unread: 1, entries: [entry("b", later)]), for: id, at: later) } == nil)
    }

    @Test func accountsAreSeparate() {
        var detector = NewMailDetector()
        let other = UUID()
        _ = detector.check(FeedSummary(unread: 0, entries: []), for: id, at: start)
        let later = start.addingTimeInterval(60)
        #expect(
            run { detector.check(FeedSummary(unread: 1, entries: [entry("b", later)]), for: other, at: later) } == nil)
    }
}

struct MailNoticeTests {
    private let id = UUID()

    @Test func oneMessageNamesSenderAndSubject() {
        let notice = MailNotice(
            NewMail(count: 1, newest: .init(id: "1", arrived: nil, sender: "Ann", subject: "Hi")),
            accountName: "Work", accountID: id)
        #expect(notice == MailNotice(title: "Ann", subtitle: "Work", body: "Hi", accountID: id))
    }

    @Test func oneMessageFromTheFeedOpensItsConversation() {
        let entry = FeedSummary.Entry(
            id: "tag:gmail.google.com,2004:1884467202336874988", arrived: nil, sender: "Ann", subject: "Hi")
        #expect(
            MailNotice(NewMail(count: 1, newest: entry), accountName: "Work", accountID: id).conversation
                == "#inbox/1a26f8efaa29e1ec")
        // Several open the inbox.
        #expect(MailNotice(NewMail(count: 2, newest: entry), accountName: "Work", accountID: id).conversation == nil)
    }

    @Test func oneMessageWithoutDetails() {
        let notice = MailNotice(
            NewMail(count: 1, newest: .init(id: "1", arrived: nil, sender: " ", subject: nil)),
            accountName: "Work", accountID: id)
        #expect(notice == MailNotice(title: "New message", subtitle: "Work", body: "", accountID: id))
    }

    @Test(
        arguments: [("Ann", "Hi", "Ann: Hi"), (nil, "Hi", "Hi"), ("Ann", nil, "Ann"), (nil, nil, "")]
            as [(String?, String?, String)])
    func severalMessagesNameTheNewest(sender: String?, subject: String?, body: String) {
        let notice = MailNotice(
            NewMail(count: 3, newest: .init(id: "1", arrived: nil, sender: sender, subject: subject)),
            accountName: "Work", accountID: id)
        #expect(notice == MailNotice(title: "3 new messages", subtitle: "Work", body: body, accountID: id))
    }
}
