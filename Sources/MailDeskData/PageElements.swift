import Foundation
import MailDeskDomain

/// `ElementFingerprint` as a property list or JSON dictionary: how it is stored, sent to the page
/// script and received from it.
public enum FingerprintCoding {
    /// The fingerprint as a dictionary of strings, string arrays and numbers.
    public static func dictionary(_ print: ElementFingerprint) -> [String: Any] {
        [
            "tag": print.tag, "role": print.role, "name": print.name, "label": print.label,
            "attrs": print.attributes, "classes": print.classes,
            "x": print.x, "y": print.y, "w": print.width, "h": print.height,
        ]
    }

    /// nil unless it is a dictionary with a plausible tag; other fields of the wrong type are
    /// left out, and every value is normalized by `ElementFingerprint`.
    public static func fingerprint(_ value: Any?) -> ElementFingerprint? {
        guard let raw = value as? [String: Any], let tag = raw["tag"] as? String else { return nil }
        let text = { (key: String) in raw[key] as? String ?? "" }
        let list = { (key: String) in (raw[key] as? [Any] ?? []).prefix(100).compactMap { $0 as? String } }
        return ElementFingerprint(
            tag: tag, role: text("role"), name: text("name"), label: text("label"),
            attributes: list("attrs"), classes: list("classes"),
            x: number(raw["x"]) ?? 0, y: number(raw["y"]) ?? 0,
            // number() keeps values within ±1e9, so the conversion can't trap.
            width: Int((number(raw["w"]) ?? 0).rounded()),
            height: Int((number(raw["h"]) ?? 0).rounded()))
    }

    /// The remembered fingerprints as a JSON object literal for the page script, keyed by
    /// element name. Built from normalized values only, so it is safe to put in a script.
    public static func scriptLiteral(_ prints: [PageElement: ElementFingerprint]) -> String {
        let object = Dictionary(uniqueKeysWithValues: prints.map { ($0.key.rawValue, dictionary($0.value)) })
        // Normalized fingerprints are always valid JSON.
        // swiftlint:disable:next force_try
        let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    /// A JavaScript number (NSNumber) that is finite; booleans don't count. Large values are
    /// clamped so the conversion to Int can't trap.
    static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        guard double.isFinite else { return nil }
        return min(max(double, -1e9), 1e9)
    }
}

/// The fingerprints in UserDefaults (`gmailPageElements.v1`), one dictionary per element name.
public final class DefaultsPageElementMemory: PageElementMemory {
    public static let key = "gmailPageElements.v1"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// Unknown element names and damaged entries are skipped.
    public func fingerprints() -> [PageElement: ElementFingerprint] {
        guard let stored = defaults.dictionary(forKey: Self.key) else { return [:] }
        var prints: [PageElement: ElementFingerprint] = [:]
        for (name, value) in stored {
            if let element = PageElement(rawValue: name), let print = FingerprintCoding.fingerprint(value) {
                prints[element] = print
            }
        }
        return prints
    }

    /// Replaces that element's fingerprint; the others stay (damaged ones are dropped).
    public func remember(_ fingerprint: ElementFingerprint, for element: PageElement) {
        var prints = fingerprints()
        guard prints[element] != fingerprint else { return }
        prints[element] = fingerprint
        defaults.set(
            Dictionary(uniqueKeysWithValues: prints.map { ($0.key.rawValue, FingerprintCoding.dictionary($0.value)) }),
            forKey: Self.key)
    }
}

/// What the page locator reports besides the menu (see the Platform's page scripts): an element
/// it found and verified, to remember, how a search went, for the log, or an action the user
/// asked for that didn't work. Checked field by field.
public enum PageElementMessage: Equatable {
    case learned(PageElement, ElementFingerprint)
    case located(PageElement, outcome: Outcome, signals: [String])
    case failed(PageAction, reason: String)
    /// An action the user asked for worked (the tutorial waits for some). `backward`: up the
    /// list (K, ⇧K, ⇧Space); only `true` counts.
    case done(PageAction, backward: Bool)

    public enum Outcome: String, Sendable {
        /// One candidate clearly ahead of the others.
        case found
        /// Two or more too close to tell apart: nothing is touched.
        case ambiguous
        /// No candidate with enough signals.
        case none
        /// Found, but acting on it didn't have the expected effect.
        case failed
    }

    static let maxSignals = 12
    static let maxSignal = 30

    /// nil for anything else, including the menu script's own messages.
    public static func parse(_ body: Any?) -> PageElementMessage? {
        guard let message = body as? [String: Any], let type = message["type"] as? String else { return nil }
        if type == "actionDone" {
            let backward = message["backward"] as? Bool == true
            return (message["action"] as? String).flatMap(PageAction.init).map { .done($0, backward: backward) }
        }
        if type == "actionFailed" {
            guard let action = (message["action"] as? String).flatMap(PageAction.init),
                let reason = message["reason"] as? String, isWord(reason)
            else { return nil }
            return .failed(action, reason: reason)
        }
        guard let element = (message["element"] as? String).flatMap(PageElement.init) else { return nil }
        switch type {
        case "learned":
            return FingerprintCoding.fingerprint(message["fingerprint"]).map { .learned(element, $0) }
        case "locate":
            guard let outcome = (message["outcome"] as? String).flatMap(Outcome.init) else { return nil }
            // Signal names are the script's own words; anything else is dropped.
            let signals = (message["via"] as? [Any] ?? []).compactMap { $0 as? String }.filter(isWord)
            return .located(element, outcome: outcome, signals: Array(signals.prefix(maxSignals)))
        default:
            return nil
        }
    }

    /// The script's own words: ASCII letters, not too long.
    static func isWord(_ text: String) -> Bool {
        (1...maxSignal).contains(text.count) && text.allSatisfy { $0.isASCII && $0.isLetter }
    }

    /// A line for the log: the element, the outcome and the signals it went by.
    public var logLine: String {
        switch self {
        case .failed(let action, let reason):
            return "\(action.rawValue) didn't work: \(reason)"
        case .done(let action, let backward):
            return "\(action.rawValue) done" + (backward ? " backward" : "")
        case .learned(let element, _):
            return "\(element.rawValue): remembered"
        case .located(let element, let outcome, let signals):
            return "\(element.rawValue): \(outcome.rawValue)"
                + (signals.isEmpty ? "" : " by " + signals.joined(separator: ", "))
        }
    }
}
