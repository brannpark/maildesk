import Foundation
import MailDeskDomain
import Testing

@testable import MailDeskPresentation

struct ReadingPaneFormattingTests {
    @Test func everyLayoutHasItsTitleAndIcon() {
        #expect(ReadingPane.nosplit.title == "No Split")
        #expect(ReadingPane.vertical.title == "Right of Inbox")
        #expect(ReadingPane.horizontal.title == "Below Inbox")
        #expect(ReadingPane.nosplit.icon == "rectangle")
        #expect(ReadingPane.vertical.icon == "rectangle.split.2x1")
        #expect(ReadingPane.horizontal.icon == "rectangle.split.1x2")
        // The picker tells them apart by these.
        #expect(Set(ReadingPane.allCases.map(\.title)).count == ReadingPane.allCases.count)
        #expect(Set(ReadingPane.allCases.map(\.icon)).count == ReadingPane.allCases.count)
    }
}

struct MailboxIconTests {
    private func item(_ key: String) -> GmailMenuSnapshot.Item {
        GmailMenuSnapshot.Item(hash: key, key: key, name: "", count: 0)!
    }

    @Test func everySystemFolderCategoryAndLabelHasAnIcon() {
        let entries = MailboxCatalog.entries(
            from: [
                item("#category/social"), item("#label/Work"),
                item("#label/Work/Old"),
            ], language: "en")
        let icons = Dictionary(uniqueKeysWithValues: entries.map { ($0.key, $0.icon) })
        #expect(
            icons == [
                "#inbox": "tray", "#starred": "star", "#snoozed": "clock", "#imp": "exclamationmark.square",
                "#sent": "paperplane", "#scheduled": "calendar.badge.clock", "#drafts": "doc",
                "#all": "archivebox", "#spam": "xmark.bin", "#trash": "trash",
                "#category/social": "square.grid.2x2", "#label/Work": "tag", "#label/Work/Old": "tag",
            ])
        // Each system folder looks different.
        let system = entries.filter { if case .system = $0.kind { true } else { false } }
        #expect(system.count == SystemFolder.allCases.count)
        #expect(Set(system.map(\.icon)).count == system.count)
    }
}

struct UnreadTextTests {
    @Test(
        arguments: [
            (0, nil), (-1, nil), (Int.min, nil), (1, "1"), (42, "42"), (9999, "9999"),
            (10000, "9999+"), (123_456, "9999+"), (Int.max, "9999+"),
        ] as [(Int, String?)])
    func badge(count: Int, expected: String?) {
        #expect(UnreadText.badge(count) == expected)
    }

    // The number as the user's locale writes it (10,000 in English).
    @Test(
        arguments: [
            (0, nil), (-5, nil), (Int.min, nil), (1, "1 unread"), (10000, "\(10000.formatted()) unread"),
            (Int.max, "\(Int.max.formatted()) unread"),
        ] as [(Int, String?)])
    func total(count: Int, expected: String?) {
        #expect(UnreadText.total(count) == expected)
    }
}

struct AvatarStyleTests {
    /// The colour earlier versions drew (ContentView's `AccountAvatar`): users' colours must not change.
    private func oldIndex(_ id: UUID, count: Int) -> Int {
        let sum = id.uuidString.unicodeScalars.reduce(0) { ($0 &* 33) ^ Int($1.value) }
        return abs(sum) % count
    }

    @Test func matchesTheOldFormulaAndStaysInRange() {
        for _ in 0..<500 {
            let id = UUID()
            for count in [1, 2, 3, 4, 7, AvatarStyle.paletteSize, 1000] {
                let index = AvatarStyle.colorIndex(for: id, count: count)
                #expect(index == oldIndex(id, count: count))
                #expect((0..<count).contains(index))
            }
        }
    }

    @Test func fixedIdsKeepTheirColours() throws {
        // Pinned, so a change to the formula shows here, not on users' screens.
        let ids = [
            "00000000-0000-0000-0000-000000000000", "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF",
            "E621E1F8-C36C-495A-93FC-0C247A3E6E5F",
        ]
        for string in ids {
            let id = try #require(UUID(uuidString: string))
            #expect(AvatarStyle.colorIndex(for: id) == oldIndex(id, count: 10))
        }
    }

    @Test func defaultCountIsThePalette() {
        let id = UUID()
        #expect(AvatarStyle.paletteSize == 10)
        #expect(AvatarStyle.colorIndex(for: id) == AvatarStyle.colorIndex(for: id, count: 10))
    }

    @Test func stableAcrossCalls() {
        let id = UUID()
        let first = AvatarStyle.colorIndex(for: id)
        for _ in 0..<100 { #expect(AvatarStyle.colorIndex(for: id) == first) }
        // Same id from its string, as after a relaunch.
        #expect(AvatarStyle.colorIndex(for: UUID(uuidString: id.uuidString)!) == first)
    }

    @Test(arguments: [0, -1, -10, Int.min])
    func countBelowOneGivesTheFirstColour(count: Int) {
        #expect(AvatarStyle.colorIndex(for: UUID(), count: count) == 0)
    }

    @Test func hugeCountStaysInRange() {
        let id = UUID()
        let index = AvatarStyle.colorIndex(for: id, count: .max)
        #expect(index >= 0 && index < .max)
        #expect(AvatarStyle.colorIndex(for: id, count: 1) == 0)
    }

    @Test(arguments: [
        ("alice", "A"), ("Bob", "B"), ("  carol  ", "C"), ("\n\tdave", "D"), ("élodie", "É"),
        ("지민", "지"), ("😀 Smile", "😀"), ("1st Account", "1"), ("me@example.com", "M"),
        ("", "?"), ("   ", "?"), ("\n\t ", "?"),
    ])
    func initial(name: String, expected: String) {
        #expect(AvatarStyle.initial(of: name) == expected)
    }

    @Test func initialKeepsAWholeCharacter() {
        // A flag and a family emoji are one character made of several scalars.
        #expect(AvatarStyle.initial(of: "🇰🇷 Seoul") == "🇰🇷")
        #expect(AvatarStyle.initial(of: "👨‍👩‍👧 Home") == "👨‍👩‍👧")
        // An accent written as a combining mark stays with its letter.
        #expect(AvatarStyle.initial(of: "e\u{301}cole") == "E\u{301}")
    }
}

struct SpinnerArcTests {
    private let period = SpinnerArc.period

    @Test func startsAsADotAtTheTop() {
        let arc = SpinnerArc.at(0)
        #expect(arc == SpinnerArc(start: 0, end: 0.02, colorIndex: 0))
    }

    @Test(arguments: [
        -1, -0.0001, -1e300, -.infinity, .infinity, .nan, -.nan, .signalingNaN,
        -.greatestFiniteMagnitude,
    ])
    func invalidTimesCountAsZero(time: Double) {
        #expect(SpinnerArc.at(time) == SpinnerArc.at(0))
        #expect(SpinnerArc.at(time, colorCount: 7) == SpinnerArc.at(0, colorCount: 7))
    }

    @Test func headLeadsInTheFirstHalfAndTailCatchesUp() {
        let half = SpinnerArc.at(period / 2)
        // At half a period the head has reached its farthest, the tail hasn't moved.
        #expect(abs((half.end - half.start) - (SpinnerArc.reach + 0.02)) < 1e-9)
        #expect(abs(half.start - period / 2 * SpinnerArc.spin) < 1e-9)
        let quarter = SpinnerArc.at(period / 4)
        #expect(quarter.end - quarter.start > 0.02)
        #expect(quarter.end - quarter.start < SpinnerArc.reach + 0.02)
        let threeQuarters = SpinnerArc.at(period * 3 / 4)
        #expect(threeQuarters.end - threeQuarters.start < half.end - half.start)
    }

    @Test func roundsJoinWithoutAJump() {
        let before = SpinnerArc.at(period - 1e-9)
        let after = SpinnerArc.at(period)
        #expect(abs(before.start - after.start) < 1e-6)
        #expect(abs(before.end - after.end) < 1e-6)
        #expect(before.colorIndex == 0)
        #expect(after.colorIndex == 1)
    }

    @Test func coloursTakeTurnsAndWrap() {
        let indices = (0..<9).map { SpinnerArc.at(Double($0) * period + period / 2).colorIndex }
        #expect(indices == [0, 1, 2, 3, 0, 1, 2, 3, 0])
        let three = (0..<4).map { SpinnerArc.at(Double($0) * period + 0.1, colorCount: 3).colorIndex }
        #expect(three == [0, 1, 2, 0])
    }

    @Test(arguments: [0, -1, Int.min, 1])
    func fewerThanTwoColoursAlwaysUseTheFirst(count: Int) {
        for round in 0..<6 {
            #expect(SpinnerArc.at(Double(round) * period + 0.2, colorCount: count).colorIndex == 0)
        }
    }

    @Test(arguments: [1e6, 1e12, 1e18, 1e300, .greatestFiniteMagnitude, 800_000_000.123])
    func hugeTimesStayUsable(time: Double) {
        for count in [4, 1, 3, Int.max] {
            let arc = SpinnerArc.at(time, colorCount: count)
            #expect(arc.start.isFinite && arc.end.isFinite)
            #expect(arc.end >= arc.start)
            #expect((0..<count).contains(arc.colorIndex))
        }
    }

    @Test func arcNeverRunsBackwardsWithinARound() {
        var time = 0.0
        while time < period * 3 {
            let arc = SpinnerArc.at(time)
            #expect(arc.end >= arc.start)
            #expect(arc.end - arc.start <= SpinnerArc.reach + 0.02 + 1e-9)
            time += 0.01
        }
    }

    @Test func easeRunsFromZeroToOne() {
        #expect(SpinnerArc.ease(0) == 0)
        #expect(SpinnerArc.ease(0.5) == 0.5)
        #expect(SpinnerArc.ease(1) == 1)
        #expect(SpinnerArc.ease(0.25) < 0.25)
        #expect(SpinnerArc.ease(0.75) > 0.75)
    }
}
