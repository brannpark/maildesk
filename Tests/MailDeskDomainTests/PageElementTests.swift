import Foundation
import Testing

@testable import MailDeskDomain

struct ElementFingerprintTests {
    @Test func plausibleValuesAreKept() throws {
        let print = try #require(
            ElementFingerprint(
                tag: "A", role: "button", name: "sx_ten", label: "Settings",
                attributes: ["aria-label", "role", "data-tooltip"], classes: ["FH", "gb_x"],
                x: 0.934, y: 0.0149, width: 40, height: 40))
        #expect(print.tag == "a")
        #expect(print.role == "button")
        #expect(print.name == "sx_ten")
        #expect(print.label == "Settings")
        #expect(print.attributes == ["aria-label", "data-tooltip", "role"])
        #expect(print.classes == ["FH", "gb_x"])
        #expect(print.x == 0.93)
        #expect(print.y == 0.01)
        #expect(print.width == 40)
        #expect(print.height == 40)
    }

    @Test func onlyTheTagIsNeeded() throws {
        let print = try #require(ElementFingerprint(tag: "input"))
        #expect(print.role == "" && print.name == "" && print.label == "")
        #expect(print.attributes.isEmpty && print.classes.isEmpty)
        #expect(print.x == 0 && print.y == 0 && print.width == 0 && print.height == 0)
    }

    @Test(arguments: ["", "1a", "-div", "my tag", "div>", "a\"b", "dív", String(repeating: "a", count: 21)])
    func implausibleTagsAreRefused(tag: String) {
        #expect(ElementFingerprint(tag: tag) == nil)
    }

    @Test func customElementTagsAreTags() {
        #expect(ElementFingerprint(tag: "gmail-menu2")?.tag == "gmail-menu2")
    }

    @Test(arguments: ["button menu", "a\"b", "<x>", "버튼", String(repeating: "r", count: 31)])
    func oddRolesAreDropped(role: String) {
        #expect(ElementFingerprint(tag: "div", role: role)?.role == "")
    }

    @Test(arguments: ["a b", "x\"", "na'me", String(repeating: "n", count: 41)])
    func oddNamesAreDropped(name: String) {
        #expect(ElementFingerprint(tag: "input", name: name)?.name == "")
    }

    @Test func namesKeepFormPunctuation() {
        #expect(ElementFingerprint(tag: "input", name: "a[0].b:c-d_e")?.name == "a[0].b:c-d_e")
    }

    @Test(arguments: ["Google Account: Me (me@example.com)", "me@example.com", "a@b"])
    func labelsWithAnAddressAreDropped(label: String) {
        #expect(ElementFingerprint(tag: "a", label: label)?.label == "")
    }

    @Test func labelsAreOneTrimmedLineCut() {
        #expect(ElementFingerprint(tag: "a", label: "  Main\nmenu \r\n")?.label == "Main menu")
        let long = ElementFingerprint(tag: "a", label: String(repeating: "x", count: 59) + " yz")?.label
        #expect(long == String(repeating: "x", count: 59))
        #expect(ElementFingerprint(tag: "a", label: "설정")?.label == "설정")
    }

    @Test func attributesAreCleanedSortedUniqueAndCapped() {
        let print = ElementFingerprint(
            tag: "a", attributes: ["ROLE", "role", "data-x", "bad name", "on\"x", "", "x:y"])
        #expect(print?.attributes == ["data-x", "role", "x:y"])
        let many = ElementFingerprint(tag: "a", attributes: (0..<30).map { "data-\(100 + $0)" })
        #expect(many?.attributes.count == 20)
        #expect(many?.attributes.first == "data-100")
    }

    @Test func classesKeepOrderWithoutDuplicatesAndAreCapped() {
        let print = ElementFingerprint(tag: "a", classes: ["b", "a", "b", "has space", "x\"", "", "c-d_e"])
        #expect(print?.classes == ["b", "a", "c-d_e"])
        let many = ElementFingerprint(tag: "a", classes: (0..<12).map { "c\($0)" })
        #expect(many?.classes == (0..<8).map { "c\($0)" })
    }

    @Test(arguments: [
        (-0.5, 0.0), (1.7, 1.0), (Double.nan, 0.0), (Double.infinity, 0.0), (-Double.infinity, 0.0), (0.555, 0.56),
    ])
    func positionsAreFractionsOfTheWindow(value: Double, expected: Double) {
        let print = ElementFingerprint(tag: "a", x: value, y: value)
        #expect(print?.x == expected)
        #expect(print?.y == expected)
    }

    @Test(arguments: [(-3, 0), (0, 0), (64, 64), (10_000, 10_000), (Int.max, 10_000), (Int.min, 0)])
    func sizesAreClamped(value: Int, expected: Int) {
        let print = ElementFingerprint(tag: "a", width: value, height: value)
        #expect(print?.width == expected)
        #expect(print?.height == expected)
    }

    @Test func elementNamesAreStable() {
        // Stored and sent by the page script under these names.
        #expect(
            PageElement.allCases.map(\.rawValue) == [
                "settingsButton", "readingPaneOptions", "menuButton", "notificationOptions", "olderPageButton",
                "selectAllBox", "readButton", "searchField",
            ])
    }
}
