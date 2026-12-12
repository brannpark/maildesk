import Foundation
import Testing

@testable import MailDeskDomain

private let a = UUID()
private let b = UUID()
private let c = UUID()
private let d = UUID()

struct EmailAddressTests {
    @Test(arguments: [
        ("me@example.com", "me@example.com"),
        ("  me@example.com\n", "me@example.com"),
        ("first.last+tag@sub.example.co.uk", "first.last+tag@sub.example.co.uk"),
        ("ME@Example.COM", "ME@Example.COM"),
    ])
    func validAddressesAreTrimmed(input: String, expected: String) {
        #expect(EmailAddress.normalized(input) == expected)
    }

    @Test(arguments: [
        "", " ", "\n\t", "me", "@example.com", "me@", "me@example", "me@.example.com", "me@example.com.",
        "me@@example.com", "a@b@example.com", "me @example.com", "me@exa mple.com", "<me@example.com>",
        "Me <me@example.com>", "me@example.com (Me)", "me\n@example.com", "me@exam\tple.com", "@",
        "me@.", "me@\u{00A0}example.com",
    ])
    func nonAddressesAreRejected(input: String) {
        #expect(EmailAddress.normalized(input) == nil)
    }

    @Test func nilIsNil() {
        #expect(EmailAddress.normalized(nil) == nil)
    }
}

struct AccountTests {
    @Test func defaultsShowANewAccount() {
        let account = Account()
        #expect(account.customName == nil)
        #expect(account.email == nil)
        #expect(account.displayName == Account.unnamed)
        #expect(account.shortName == Account.unnamed)
    }

    @Test func labelsPreferTheChosenName() {
        let account = Account(customName: "Work", email: "me@example.com")
        #expect(account.displayName == "Work")
        #expect(account.shortName == "Work")
    }

    @Test func labelsFallBackToTheAddress() {
        let account = Account(email: "me@example.com")
        #expect(account.displayName == "me@example.com")
        #expect(account.shortName == "me")
    }

    @Test(
        arguments: [
            ("", nil), ("   ", nil), ("\n\t", nil), ("  Work  ", "Work"),
            ("Line one\nLine two", "Line one Line two"), ("A\r\n\r\nB", "A B"),
            ("\nTop\n", "Top"),
        ] as [(String, String?)])
    func namesAreCleanedOnInit(input: String, expected: String?) {
        #expect(Account(customName: input).customName == expected)
    }

    @Test func invalidAddressOnInitIsDropped() {
        #expect(Account(email: "not an address").email == nil)
        #expect(Account(email: " ").email == nil)
    }

    @Test(arguments: [nil, "", "  ", "\n", "me@example.com", " me@example.com "] as [String?])
    func renameToBlankOrTheAddressShowsTheAddress(name: String?) {
        var account = Account(customName: "Work", email: "me@example.com")
        account.rename(to: name)
        #expect(account.customName == nil)
        #expect(account.displayName == "me@example.com")
    }

    @Test func renameKeepsAOneLineName() {
        var account = Account(email: "me@example.com")
        account.rename(to: " Home\nMail ")
        #expect(account.customName == "Home Mail")
    }

    @Test func setEmailIgnoresNonAddressesAndRepeats() {
        var account = Account()
        #expect(!run { account.setEmail(nil) })
        #expect(!run { account.setEmail("") })
        #expect(!run { account.setEmail("x") })
        #expect(account.email == nil)
        #expect(run { account.setEmail(" me@example.com ") })
        #expect(account.email == "me@example.com")
        #expect(!run { account.setEmail("me@example.com") })
        #expect(run { account.setEmail("other@example.com") })
        #expect(account.email == "other@example.com")
    }

    @Test func clearEmailKeepsTheName() {
        var account = Account(customName: "Work", email: "me@example.com")
        account.clearEmail()
        #expect(account.email == nil)
        #expect(account.customName == "Work")
    }
}

struct AccountListTests {
    private func list(_ ids: UUID...) -> AccountList { AccountList(ids.map { Account(id: $0) }) }

    @Test func duplicateIdsKeepTheFirst() {
        let list = AccountList([
            Account(id: a, customName: "first"), Account(id: b), Account(id: a, customName: "second"),
        ])
        #expect(list.ids == [a, b])
        #expect(list.account(a)?.customName == "first")
        #expect(list.count == 2)
        #expect(!list.isEmpty)
        #expect(AccountList().isEmpty)
    }

    @Test func lookupsOfUnknownIdsAndPositions() {
        let list = list(a, b)
        #expect(list.account(c) == nil)
        #expect(list.index(of: c) == nil)
        #expect(!list.contains(c))
        #expect(list.position(of: c) == 0)
        #expect(list.position(of: a) == 1)
        #expect(list.position(of: b) == 2)
    }

    @Test(arguments: [-1, 2, 3, Int.min, Int.max])
    func accountAtOutsideIndexIsNil(index: Int) {
        #expect(list(a, b).account(at: index) == nil)
    }

    @Test func accountAtIndex() {
        #expect(list(a, b).account(at: 1)?.id == b)
    }

    @Test func appendRefusesDuplicates() {
        var list = list(a)
        #expect(run { list.append(Account(id: b)) })
        #expect(!run { list.append(Account(id: a, customName: "dupe")) })
        #expect(list.ids == [a, b])
        #expect(list.account(a)?.customName == nil)
    }

    @Test func removeUnknownIsNil() {
        var list = list(a, b)
        #expect(run { list.remove(c) } == nil)
        #expect(run { list.remove(a) }?.id == a)
        #expect(run { list.remove(a) } == nil)
        #expect(list.ids == [b])
    }

    @Test func updateReportsChangesOnly() {
        var list = list(a)
        #expect(!run { list.update(c) { $0.rename(to: "x") } })
        #expect(!run { list.update(a) { $0.rename(to: "  ") } })
        #expect(run { list.update(a) { $0.rename(to: "Work") } })
        #expect(!run { list.update(a) { $0.rename(to: "Work") } })
        #expect(list.account(a)?.customName == "Work")
    }

    @Test(
        arguments: [
            // offsets, destination, expected order (of a b c d)
            ([0], 2, "bacd"),
            ([0], 4, "bcda"),
            ([3], 0, "dabc"),
            ([1, 2], 4, "adbc"),
            ([0, 2], 2, "bacd"),
            ([1], 1, "abcd"),
            ([1], 2, "abcd"),
            ([0], -5, "abcd"),
            ([0], 99, "bcda"),
            ([0], Int.max, "bcda"),
            ([3], Int.min, "dabc"),
            ([4, 7], 0, "abcd"),
            ([2, 9], 0, "cabd"),
            ([], 0, "abcd"),
        ] as [([Int], Int, String)])
    func moveFromOffsets(offsets: [Int], destination: Int, expected: String) {
        var list = list(a, b, c, d)
        let names: [UUID: Character] = [a: "a", b: "b", c: "c", d: "d"]
        let changed = list.move(fromOffsets: IndexSet(offsets), toOffset: destination)
        #expect(String(list.ids.map { names[$0]! }) == expected)
        #expect(changed == (expected != "abcd"))
    }

    @Test func moveFromOffsetsMatchesArrayMove() {
        // Every single and pair move within range agrees with the standard library.
        for first in 0..<4 {
            for second in first..<4 {
                for destination in 0...4 {
                    var list = list(a, b, c, d)
                    var expected = [a, b, c, d]
                    let offsets = IndexSet([first, second])
                    list.move(fromOffsets: offsets, toOffset: destination)
                    // SwiftUI's rule: the moved rows land before the first unmoved row at or after
                    // `destination`, or at the end.
                    let moving = offsets.map { expected[$0] }
                    let anchor = (destination..<4).first { !offsets.contains($0) }.map { expected[$0] }
                    expected.removeAll { moving.contains($0) }
                    expected.insert(
                        contentsOf: moving, at: anchor.flatMap { expected.firstIndex(of: $0) } ?? expected.count)
                    #expect(list.ids == expected)
                }
            }
        }
    }

    @Test(
        arguments: [
            (0, 1, "bacd"), (3, -1, "abdc"), (0, -1, "abcd"), (3, 1, "abcd"), (1, 10, "acdb"),
            (2, -10, "cabd"), (1, 0, "abcd"), (1, Int.max, "acdb"), (2, Int.min, "cabd"),
        ] as [(Int, Int, String)])
    func moveByStep(index: Int, step: Int, expected: String) {
        let ids = [a, b, c, d]
        var list = list(a, b, c, d)
        let names: [UUID: Character] = [a: "a", b: "b", c: "c", d: "d"]
        let moved = list.move(ids[index], by: step)
        #expect(String(list.ids.map { names[$0]! }) == expected)
        #expect(moved == (expected != "abcd"))
    }

    @Test func moveUnknownByStepDoesNothing() {
        var list = list(a, b)
        #expect(!run { list.move(c, by: 1) })
        #expect(list.ids == [a, b])
    }

    @Test(
        arguments: [
            (1, 1, 2), (3, 1, 0), (0, -1, 3), (0, 4, 0), (0, -4, 0), (2, 9, 3), (1, -9, 0), (0, 0, 0),
            (0, Int.max, 3), (0, Int.min, 0), (3, Int.max, 2), (3, Int.min, 3),
        ] as [(Int, Int, Int)])
    func neighborWrapsAround(from: Int, step: Int, expected: Int) {
        let ids = [a, b, c, d]
        #expect(list(a, b, c, d).neighbor(of: ids[from], step: step) == ids[expected])
    }

    @Test func neighborOfUnknownOrNilCountsFromTheFirst() {
        let list = list(a, b, c)
        #expect(list.neighbor(of: nil, step: 1) == b)
        #expect(list.neighbor(of: d, step: -1) == c)
        #expect(AccountList().neighbor(of: a, step: 1) == nil)
        #expect(AccountList([Account(id: a)]).neighbor(of: a, step: -7) == a)
    }
}

struct GmailMenuTests {
    @Test func pageIsDrawnOnlyOnceProbed() {
        #expect(GmailMenuSnapshot.Status.active.pageIsDrawn)
        #expect(GmailMenuSnapshot.Status.unavailable("x").pageIsDrawn)
        #expect(!GmailMenuSnapshot.Status.pending.pageIsDrawn)
        #expect(!GmailMenuSnapshot.Status.disabled.pageIsDrawn)
    }

    @Test(arguments: [
        ("inbox", "#inbox"), ("#inbox", "inbox"), ("", "#inbox"), ("#inbox", ""),
        ("#inbox", "#"), (" #inbox", "#inbox"),
    ])
    func itemsNeedHashes(hash: String, key: String) {
        #expect(GmailMenuSnapshot.Item(hash: hash, key: key, name: "Inbox", count: 1) == nil)
    }

    @Test(arguments: [(-1, 0), (Int.min, 0), (0, 0), (7, 7), (Int.max, Int.max)])
    func itemCountsAreNotNegative(count: Int, expected: Int) {
        #expect(GmailMenuSnapshot.Item(hash: "#inbox", key: "#inbox", name: "Inbox", count: count)?.count == expected)
    }

    @Test func itemNamesAreTrimmed() {
        let item = GmailMenuSnapshot.Item(hash: "#label/A%20B", key: "#label/A B", name: "\n A B \t", count: 0)
        #expect(item?.name == "A B")
        #expect(item?.hash == "#label/A%20B")
        #expect(item?.key == "#label/A B")
    }

    @Test func defaults() {
        let snapshot = GmailMenuSnapshot()
        #expect(snapshot.status == .pending)
        #expect(snapshot.items.isEmpty)
        #expect(snapshot.current == "#inbox")
        #expect(snapshot.language == "")
        #expect(snapshot.readingPane == nil)
        #expect(snapshot.pager == nil)
    }

    private var item: GmailMenuSnapshot.Item { .init(hash: "#sent", key: "#sent", name: "Sent", count: 0)! }

    @Test func pendingAndActiveKeepItems() {
        var snapshot = GmailMenuSnapshot(items: [item])
        snapshot.apply(status: .active)
        #expect(snapshot.items.count == 1)
        snapshot.apply(status: .pending)
        #expect(snapshot.items.count == 1)
        #expect(snapshot.status == .pending)
    }

    @Test(arguments: [GmailMenuSnapshot.Status.unavailable("gone"), .disabled])
    func unavailableAndDisabledClearItems(status: GmailMenuSnapshot.Status) {
        var snapshot = GmailMenuSnapshot(status: .active, items: [item])
        snapshot.apply(status: status)
        #expect(snapshot.items.isEmpty)
        #expect(snapshot.status == status)
    }

    @Test func applyItemsCapsAndIgnoresBadLocations() {
        var snapshot = GmailMenuSnapshot(current: "#sent", language: "ko")
        let many = (0..<(GmailMenuSnapshot.maxItems + 50)).map {
            GmailMenuSnapshot.Item(hash: "#label/\($0)", key: "#label/\($0)", name: "\($0)", count: 0)!
        }
        snapshot.apply(items: many, current: "inbox", language: nil)
        #expect(snapshot.items.count == GmailMenuSnapshot.maxItems)
        #expect(snapshot.items.last?.key == "#label/\(GmailMenuSnapshot.maxItems - 1)")
        #expect(snapshot.current == "#sent")
        #expect(snapshot.language == "ko")
        snapshot.apply(items: [], current: nil, language: "en")
        #expect(snapshot.current == "#sent")
        #expect(snapshot.language == "en")
        #expect(snapshot.items.isEmpty)
        snapshot.apply(items: [], current: "#drafts", language: nil)
        #expect(snapshot.current == "#drafts")
        snapshot.apply(items: [], current: "", language: nil)
        #expect(snapshot.current == "#drafts")
    }

    @Test func pagerKeepsGmailsRangeOnOneLine() {
        let pager = GmailPager(range: "  51–100 of 1,234 ", hasOlder: true, hasNewer: true)
        #expect(pager.range == "51–100 of 1,234")
        #expect(pager.hasOlder && pager.hasNewer)
        #expect(GmailPager(range: "1–50\nof\r\n2", hasOlder: false, hasNewer: false).range == "1–50 of 2")
        #expect(GmailPager(range: " \n ", hasOlder: true, hasNewer: false).range == "")
        let long = GmailPager(range: String(repeating: "9", count: 500), hasOlder: false, hasNewer: true)
        #expect(long.range.count == GmailPager.maxRange)
    }

    @Test func readingPaneIds() {
        #expect(ReadingPane.allCases.map(\.id) == ["nosplit", "vertical", "horizontal"])
        #expect(ReadingPane(rawValue: "Vertical") == nil)
    }
}
