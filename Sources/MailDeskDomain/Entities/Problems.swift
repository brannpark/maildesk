import Foundation

/// What MailDesk does in Gmail's page at the user's request. Each depends on Gmail's markup,
/// so each can stop working when Gmail changes; the page script says when one didn't work.
public enum PageAction: String, CaseIterable, Sendable {
    /// ⌘A in the mail list.
    case selectAll
    /// Esc with rows ticked.
    case clearSelection
    /// J or K (⌃N ⌃P) on a conversation in the list.
    case moveRow
    /// Return on a conversation in the list.
    case openRow
    /// Space or ⇧Space on a conversation in the list, beside the one shown.
    case scrollPane
    /// X on a conversation in the list.
    case toggleRow
    /// ⇧↑ or ⇧↓ on a conversation in the list.
    case tickRange
    /// Newer or older mail.
    case turnPage
    /// ⇧⌘U.
    case toggleRead
    /// ⌘F.
    case focusSearch
    /// The toolbar's reading pane control.
    case readingPane
}

/// An action that didn't work this run, why (the page script's word for it), and how often.
public struct ActionFailure: Equatable, Sendable {
    public let action: PageAction
    public let reason: String
    public internal(set) var count: Int

    public init(action: PageAction, reason: String, count: Int = 1) {
        self.action = action
        self.reason = reason
        self.count = max(count, 1)
    }

    /// The same problem has the same signature, in the app and in reports' titles.
    public var signature: String { "\(action.rawValue): \(reason)" }
}

/// What the page locator last said about an element: found, ambiguous, none or failed, and by
/// which signals. Element and signal names are MailDesk's own words.
public struct ElementOutcome: Equatable, Sendable {
    public let element: PageElement
    public let outcome: String
    public let signals: [String]

    public init(element: PageElement, outcome: String, signals: [String]) {
        self.element = element
        self.outcome = outcome
        self.signals = signals
    }
}

/// A crash of MailDesk as macOS described it (MetricKit): the version, the exception or
/// signal, the reason, and the crashed thread's top frames (binary and offset). Nothing about
/// the user: home folder paths are cut down to `~`, and every text is capped.
public struct CrashSummary: Equatable, Sendable {
    public let appVersion: String
    public let exception: String
    public let reason: String
    public let frames: [String]

    static let maxText = 160
    static let maxFrames = 12

    public init(appVersion: String?, exception: String?, reason: String?, frames: [String]) {
        self.appVersion = Self.clean(appVersion).isEmpty ? "unknown" : Self.clean(appVersion)
        self.exception = Self.clean(exception).isEmpty ? "unknown" : Self.clean(exception)
        self.reason = Self.clean(reason)
        self.frames = frames.map { Self.clean($0) }.filter { !$0.isEmpty }.prefix(Self.maxFrames).map { $0 }
    }

    /// One line, no home folder, capped.
    static func clean(_ text: String?) -> String {
        guard let text else { return "" }
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let anonymous = line.replacingOccurrences(of: #"/Users/[^/\s]+"#, with: "~", options: .regularExpression)
        return String(anonymous.prefix(maxText))
    }
}
