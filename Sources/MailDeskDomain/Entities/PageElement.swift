import Foundation

/// The elements of Gmail's page that MailDesk acts on. Gmail's markup changes without notice,
/// so the page script finds each by several independent signals (see the Platform's page
/// locator) and remembers what the one it found looked like, to recognize it after a change.
public enum PageElement: String, CaseIterable, Sendable {
    /// The quick settings (gear) button in Gmail's header.
    case settingsButton
    /// The reading pane radios in the quick settings panel.
    case readingPaneOptions
    /// Gmail's main menu button, left of its logo; hidden with the menu.
    case menuButton
    /// The "Desktop notifications" radios in Gmail's General settings.
    case notificationOptions
    /// The mail list pager's older-mail button (its newer-mail neighbour is found beside it).
    case olderPageButton
    /// The checkbox above the mail list that selects every conversation on the page.
    case selectAllBox
    /// Gmail's "Mark as read" or "Mark as unread" button for what is selected or open.
    case readButton
    /// Gmail's search field in its header.
    case searchField
}

/// What an element looked like when it was last found: its tag, ARIA role, form name, label,
/// attribute names, classes, and where it sat. Nothing about the account or its mail: a label
/// holding an address is dropped. Every field is normalized, as the values come from a web page.
public struct ElementFingerprint: Equatable, Sendable {
    public let tag: String
    public let role: String
    /// A form control's name (radios: their group).
    public let name: String
    public let label: String
    /// Attribute names, sorted, without duplicates.
    public let attributes: [String]
    public let classes: [String]
    /// Left and top edge as a fraction of the window, 0...1, to two places.
    public let x: Double
    public let y: Double
    /// Size in points.
    public let width: Int
    public let height: Int

    static let maxTag = 20
    static let maxRole = 30
    static let maxName = 40
    static let maxLabel = 60
    static let maxToken = 40
    static let maxAttributes = 20
    static let maxClasses = 8
    static let maxSize = 10_000

    /// nil without a plausible tag name; every other field is cut, cleaned or dropped.
    public init?(
        tag: String, role: String = "", name: String = "", label: String = "",
        attributes: [String] = [], classes: [String] = [],
        x: Double = 0, y: Double = 0, width: Int = 0, height: Int = 0
    ) {
        let tag = tag.lowercased()
        guard (1...Self.maxTag).contains(tag.count), tag.first!.isLetter,
            tag.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
        else { return nil }
        self.tag = tag
        self.role = Self.token(role, max: Self.maxRole, extra: "-") ?? ""
        self.name = Self.token(name, max: Self.maxName, extra: "_-:.[]") ?? ""
        self.label = Self.label(label)
        self.attributes = Array(
            Set(attributes.compactMap { Self.token($0.lowercased(), max: Self.maxToken, extra: "-_:.") })
                .sorted().prefix(Self.maxAttributes))
        var seen = Set<String>()
        self.classes = Array(
            classes.compactMap { Self.token($0, max: Self.maxToken, extra: "-_") }
                .filter { seen.insert($0).inserted }.prefix(Self.maxClasses))
        self.x = Self.fraction(x)
        self.y = Self.fraction(y)
        self.width = min(max(width, 0), Self.maxSize)
        self.height = min(max(height, 0), Self.maxSize)
    }

    /// ASCII letters, digits and `extra` only, at most `max` long; nil otherwise.
    private static func token(_ value: String, max: Int, extra: String) -> String? {
        guard (1...max).contains(value.count),
            value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || extra.contains($0)) })
        else { return nil }
        return value
    }

    /// One line, trimmed and cut; empty when it holds an address (the account button's label does).
    private static func label(_ value: String) -> String {
        let line = value.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        guard !line.contains("@") else { return "" }
        return String(line.prefix(maxLabel)).trimmingCharacters(in: .whitespaces)
    }

    private static func fraction(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return (min(max(value, 0), 1) * 100).rounded() / 100
    }
}
