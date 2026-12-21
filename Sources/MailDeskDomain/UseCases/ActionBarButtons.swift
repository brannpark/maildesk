import Foundation

/// A button an extension adds to Gmail's action bar (the one with Archive, Delete and Mark as
/// read, shown once mail is ticked or a conversation is open). Pressed, it hands the extension
/// the conversations it acts on, by Gmail's thread ids.
public struct ActionBarButton: Equatable, Sendable, Identifiable {
    /// Letters, digits and dashes; it names the button in the page.
    public let id: String
    /// The button's tooltip and accessibility label; already localized.
    public let title: String
    /// The icon: SVG path data for a 24 × 24 view box, drawn in the action bar's colour.
    public let iconPath: String

    public static let maxID = 40
    static let maxTitle = 80
    static let maxPath = 4000

    /// - Returns: nil unless the id is plain, the title isn't blank and the icon is path data only.
    public init?(id: String, title: String, iconPath: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...Self.maxID).contains(id.count),
            id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
            (1...Self.maxTitle).contains(title.count),
            (1...Self.maxPath).contains(iconPath.count),
            // Path commands, numbers and separators only: the script sets it as an attribute.
            iconPath.allSatisfy({ $0.isASCII && ("MmLlHhVvCcSsQqTtAaZzEe0123456789.,- ".contains($0)) })
        else { return nil }
        self.id = id
        self.title = title
        self.iconPath = iconPath
    }

    /// Gmail's thread ids as the page reported them: hexadecimal, as the Gmail API names
    /// threads. Others are dropped, repeats once, at most `maxConversations`.
    public static func conversationIDs(_ raw: [String]) -> [String] {
        var ids: [String] = []
        for id in raw.map({ $0.lowercased() }) where ids.count < maxConversations {
            if (1...20).contains(id.count), id.allSatisfy(\.isHexDigit), !ids.contains(id) { ids.append(id) }
        }
        return ids
    }

    /// More than this many ticked at once are cut (a whole page of a long list is 100).
    public static let maxConversations = 100
}

/// The extensions' action bar buttons and what pressing each does.
@MainActor
public final class ActionBarButtons {
    /// In the order they were added; pages made from now on show them.
    public private(set) var all: [ActionBarButton] = []
    private var handlers: [String: (UUID, [String]) -> Void] = [:]

    public init() {}

    /// A second button with an id already added is ignored.
    /// - Parameter pressed: the account whose page it was, and the conversations (never empty).
    public func add(_ button: ActionBarButton, pressed: @escaping (_ account: UUID, _ conversations: [String]) -> Void)
    {
        guard handlers[button.id] == nil else { return }
        all.append(button)
        handlers[button.id] = pressed
    }

    /// The page says the button was pressed: unknown ids, and presses without a conversation
    /// the page could name, do nothing.
    public func pressed(_ id: String, conversations: [String], for account: UUID) {
        let conversations = ActionBarButton.conversationIDs(conversations)
        guard let handler = handlers[id], !conversations.isEmpty else { return }
        handler(account, conversations)
    }
}
