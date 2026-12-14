import Foundation
import MailDeskDomain
import Testing

@testable import MailDeskData

private let gear = ElementFingerprint(
    tag: "a", role: "button", label: "Settings", attributes: ["aria-haspopup", "aria-label", "role"],
    classes: ["FH"], x: 0.93, y: 0.01, width: 40, height: 40)!

private let gearDictionary: [String: Any] = [
    "tag": "a", "role": "button", "name": "", "label": "Settings",
    "attrs": ["aria-haspopup", "aria-label", "role"], "classes": ["FH"],
    "x": 0.93, "y": 0.01, "w": 40, "h": 40,
]

struct FingerprintCodingTests {
    @Test func dictionaryRoundTrips() {
        let dictionary = FingerprintCoding.dictionary(gear)
        #expect(FingerprintCoding.fingerprint(dictionary) == gear)
        #expect(dictionary["attrs"] as? [String] == gear.attributes)
        #expect(dictionary["w"] as? Int == 40)
    }

    @Test func readsWhatThePageSends() {
        #expect(FingerprintCoding.fingerprint(gearDictionary) == gear)
    }

    @Test func fractionalSizesRoundAndMissingFieldsDefault() throws {
        let print = try #require(FingerprintCoding.fingerprint(["tag": "div", "w": 39.6, "h": NSNumber(value: 12.4)]))
        #expect(print.width == 40)
        #expect(print.height == 12)
        #expect(print.role == "" && print.attributes.isEmpty && print.x == 0)
    }

    @Test(arguments: [
        Raw(nil, "nothing"), Raw("a", "a string"), Raw(["a"], "an array"), Raw(["role": "button"], "no tag"),
        Raw(["tag": 5], "a numeric tag"), Raw(["tag": "1x"], "an implausible tag"),
    ])
    func whatIsNoFingerprintIsRefused(raw: Raw) {
        #expect(FingerprintCoding.fingerprint(raw.value) == nil)
    }

    @Test func fieldsOfTheWrongTypeAreLeftOut() throws {
        let print = try #require(
            FingerprintCoding.fingerprint(
                [
                    "tag": "a", "role": 3, "name": ["x"], "label": true, "attrs": "role",
                    "classes": [1, "ok", nil as Any? as Any],
                    "x": "0.5", "y": true, "w": Double.nan, "h": Double.infinity,
                ] as [String: Any]))
        #expect(print == ElementFingerprint(tag: "a", classes: ["ok"]))
    }

    @Test func hugeAndNegativeNumbersDontTrap() throws {
        let print = try #require(
            FingerprintCoding.fingerprint([
                "tag": "a", "x": 1e300, "y": -1e300, "w": 1e300, "h": -1e300,
            ]))
        #expect(print.x == 1 && print.y == 0)
        #expect(print.width == 10_000 && print.height == 0)
    }

    @Test func longListsAreReadOnlyInPart() throws {
        let print = try #require(FingerprintCoding.fingerprint(["tag": "a", "classes": (0..<10_000).map { "c\($0)" }]))
        #expect(print.classes.count == 8)
    }

    @Test func scriptLiteralIsJSONKeyedByElement() throws {
        let literal = FingerprintCoding.scriptLiteral([.settingsButton: gear])
        let object = try #require(try JSONSerialization.jsonObject(with: Data(literal.utf8)) as? [String: Any])
        #expect(Set(object.keys) == ["settingsButton"])
        #expect(FingerprintCoding.fingerprint(object["settingsButton"]) == gear)
        #expect(FingerprintCoding.scriptLiteral([:]) == "{}")
    }

    @Test func scriptLiteralEscapesWhatALabelHolds() throws {
        // A label can't close the script: quotes and backslashes come out escaped.
        let print = try #require(ElementFingerprint(tag: "a", label: #"x"};alert(1)//\"#))
        let literal = FingerprintCoding.scriptLiteral([.menuButton: print])
        #expect(literal.contains(#"x\"};alert(1)//\\"#))
        let object = try JSONSerialization.jsonObject(with: Data(literal.utf8)) as? [String: [String: Any]]
        #expect(object?["menuButton"]?["label"] as? String == #"x"};alert(1)//\"#)
    }
}

@MainActor
struct PageElementMemoryTests {
    @Test func nothingSavedIsNothingRemembered() {
        withScratchDefaults { defaults in
            #expect(DefaultsPageElementMemory(defaults: defaults).fingerprints().isEmpty)
        }
    }

    @Test func remembersPerElementAcrossInstances() throws {
        try withScratchDefaults { defaults in
            let other = try #require(ElementFingerprint(tag: "input", name: "sx_ten"))
            let memory = DefaultsPageElementMemory(defaults: defaults)
            memory.remember(gear, for: .settingsButton)
            memory.remember(other, for: .notificationOptions)
            let again = DefaultsPageElementMemory(defaults: defaults).fingerprints()
            #expect(again == [.settingsButton: gear, .notificationOptions: other])
        }
    }

    @Test func rememberingReplacesThatElementOnly() throws {
        try withScratchDefaults { defaults in
            let moved = try #require(ElementFingerprint(tag: "button", label: "Settings"))
            let other = try #require(ElementFingerprint(tag: "input", name: "sx_ten"))
            let memory = DefaultsPageElementMemory(defaults: defaults)
            memory.remember(gear, for: .settingsButton)
            memory.remember(other, for: .notificationOptions)
            memory.remember(moved, for: .settingsButton)
            #expect(memory.fingerprints() == [.settingsButton: moved, .notificationOptions: other])
        }
    }

    @Test func theSameFingerprintIsntWrittenAgain() {
        withScratchDefaults { defaults in
            let memory = DefaultsPageElementMemory(defaults: defaults)
            memory.remember(gear, for: .settingsButton)
            // Damage the store behind its back: an unchanged fingerprint must not rewrite it.
            var stored = defaults.dictionary(forKey: DefaultsPageElementMemory.key)!
            stored["menuButton"] = "kept as it is"
            defaults.set(stored, forKey: DefaultsPageElementMemory.key)
            memory.remember(gear, for: .settingsButton)
            #expect(
                defaults.dictionary(forKey: DefaultsPageElementMemory.key)?["menuButton"] as? String == "kept as it is")
        }
    }

    @Test(arguments: [
        Raw("garbage", "a string"), Raw(42, "a number"), Raw(["a", "b"], "an array"), Raw(Data([1, 2]), "data"),
    ])
    func aDamagedStoreIsEmpty(raw: Raw) {
        withScratchDefaults { defaults in
            defaults.set(raw.value, forKey: DefaultsPageElementMemory.key)
            #expect(DefaultsPageElementMemory(defaults: defaults).fingerprints().isEmpty)
        }
    }

    @Test func damagedAndUnknownEntriesAreSkippedAndDroppedOnTheNextWrite() throws {
        try withScratchDefaults { defaults in
            defaults.set(
                [
                    "settingsButton": gearDictionary,
                    "menuButton": ["tag": "1nope"],
                    "notificationOptions": "text",
                    "somethingNew": gearDictionary,
                ] as [String: Any], forKey: DefaultsPageElementMemory.key)
            let memory = DefaultsPageElementMemory(defaults: defaults)
            #expect(memory.fingerprints() == [.settingsButton: gear])
            let pane = try #require(ElementFingerprint(tag: "input", name: "rp"))
            memory.remember(pane, for: .readingPaneOptions)
            let stored = try #require(defaults.dictionary(forKey: DefaultsPageElementMemory.key))
            #expect(Set(stored.keys) == ["settingsButton", "readingPaneOptions"])
        }
    }
}

struct PageElementMessageTests {
    @Test func learnedCarriesTheFingerprint() {
        let message = PageElementMessage.parse([
            "type": "learned", "element": "settingsButton", "fingerprint": gearDictionary,
        ])
        #expect(message == .learned(.settingsButton, gear))
        #expect(message?.logLine == "settingsButton: remembered")
    }

    @Test func locateCarriesTheOutcomeAndSignals() {
        let message = PageElementMessage.parse([
            "type": "locate", "element": "readingPaneOptions", "outcome": "found", "via": ["modeAttr", "inPanel"],
        ])
        #expect(message == .located(.readingPaneOptions, outcome: .found, signals: ["modeAttr", "inPanel"]))
        #expect(message?.logLine == "readingPaneOptions: found by modeAttr, inPanel")
    }

    @Test(arguments: ["found", "ambiguous", "none", "failed"])
    func everyOutcomeIsRead(outcome: String) {
        let message = PageElementMessage.parse(["type": "locate", "element": "menuButton", "outcome": outcome])
        #expect(message == .located(.menuButton, outcome: PageElementMessage.Outcome(rawValue: outcome)!, signals: []))
        #expect(message?.logLine == "menuButton: \(outcome)")
    }

    @Test(arguments: PageAction.allCases)
    func aFailedActionCarriesItsReason(action: PageAction) {
        let message = PageElementMessage.parse([
            "type": "actionFailed", "action": action.rawValue, "reason": "noEffect",
        ])
        #expect(message == .failed(action, reason: "noEffect"))
        #expect(message?.logLine == "\(action.rawValue) didn't work: noEffect")
    }

    @Test(arguments: PageAction.allCases)
    func aDoneActionIsRead(action: PageAction) {
        let message = PageElementMessage.parse(["type": "actionDone", "action": action.rawValue])
        #expect(message == .done(action, backward: false))
        #expect(message?.logLine == "\(action.rawValue) done")
        let backward = PageElementMessage.parse(["type": "actionDone", "action": action.rawValue, "backward": true])
        #expect(backward == .done(action, backward: true))
        #expect(backward?.logLine == "\(action.rawValue) done backward")
        // Only a true counts.
        for odd: Any in [false, "true", 1] {
            let message = PageElementMessage.parse(["type": "actionDone", "action": action.rawValue, "backward": odd])
            #expect(message == .done(action, backward: false))
        }
        #expect(PageElementMessage.parse(["type": "actionDone", "action": "deleteAll"]) == nil)
        #expect(PageElementMessage.parse(["type": "actionDone"]) == nil)
    }

    @Test func oddSignalsAreDroppedAndCapped() {
        let longest = String(repeating: "b", count: 30)
        let odd: [Any] = ["ok", "", "two words", "x<y>", "é", "s1", 7, String(repeating: "a", count: 31), longest]
        let more = (1...20).map { "s" + String(repeating: "z", count: $0) }
        guard
            case .located(_, _, let signals) = PageElementMessage.parse([
                "type": "locate", "element": "menuButton", "outcome": "none", "via": odd + more,
            ])
        else {
            Issue.record("not read")
            return
        }
        #expect(signals == ["ok", longest] + more.prefix(PageElementMessage.maxSignals - 2))
    }

    @Test(arguments: [
        Raw(nil, "nothing"), Raw("learned", "a string"), Raw(["type": "learned"], "no element"),
        Raw(["type": "learned", "element": "logo", "fingerprint": ["tag": "a"]], "an unknown element"),
        Raw(["type": "learned", "element": 3, "fingerprint": ["tag": "a"]], "a numeric element"),
        Raw(["type": "learned", "element": "menuButton"], "no fingerprint"),
        Raw(["type": "learned", "element": "menuButton", "fingerprint": ["tag": ""]], "a damaged fingerprint"),
        Raw(["type": "locate", "element": "menuButton"], "no outcome"),
        Raw(["type": "locate", "element": "menuButton", "outcome": "great"], "an unknown outcome"),
        Raw(["type": "tree", "element": "menuButton", "items": []], "a menu message"),
        Raw(["type": 1, "element": "menuButton"], "a numeric type"),
        Raw(["type": "actionFailed", "reason": "notFound"], "a failure without action"),
        Raw(["type": "actionFailed", "action": "deleteAll", "reason": "notFound"], "an unknown action"),
        Raw(["type": "actionFailed", "action": "selectAll"], "a failure without reason"),
        Raw(["type": "actionFailed", "action": "selectAll", "reason": "not found"], "a reason with a space"),
        Raw(["type": "actionFailed", "action": "selectAll", "reason": "<b>"], "a reason with markup"),
        Raw(
            ["type": "actionFailed", "action": "selectAll", "reason": String(repeating: "a", count: 31)],
            "a long reason"),
        Raw(["type": "actionFailed", "action": "selectAll", "reason": 3], "a numeric reason"),
    ])
    func whatIsNoElementMessageIsRefused(raw: Raw) {
        #expect(PageElementMessage.parse(raw.value) == nil)
    }

    @Test func aViaOfTheWrongTypeIsNoSignals() {
        let message = PageElementMessage.parse([
            "type": "locate", "element": "menuButton", "outcome": "found", "via": "label",
        ])
        #expect(message == .located(.menuButton, outcome: .found, signals: []))
    }
}
