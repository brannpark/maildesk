import Foundation
import MailDeskDomain

/// What the Gmail menu script reports (see the Platform's page scripts). Messages come from a
/// web page, so every field is checked: anything unexpected is dropped, never trusted.
public enum GmailMenuMessage: Equatable {
    case status(GmailMenuSnapshot.Status)
    case menu(items: [GmailMenuSnapshot.Item], current: String?, language: String?)
    case location(String)
    case pane(ReadingPane)
    /// Gmail has drawn its mail list (or whatever the main area shows) since the page loaded.
    case drawn
    /// The shown list's pager; nil when no paged list is shown.
    case pager(GmailPager?)

    /// Reasons and names are cut at this length.
    static let maxText = 200

    /// nil for anything that isn't one of the script's messages.
    public static func parse(_ body: Any?) -> GmailMenuMessage? {
        guard let message = body as? [String: Any], let type = message["type"] as? String else { return nil }
        switch type {
        case "status":
            switch message["status"] as? String {
            case "active": return .status(.active)
            case "disabled": return .status(.disabled)
            case "unavailable":
                let reason = (message["reason"] as? String).map { String($0.prefix(maxText)) } ?? ""
                return .status(.unavailable(reason))
            case "pending": return .status(.pending)
            default: return nil
            }
        case "tree":
            guard let raw = message["items"] as? [Any] else { return nil }
            let items = raw.prefix(GmailMenuSnapshot.maxItems).compactMap { element -> GmailMenuSnapshot.Item? in
                guard let item = element as? [String: Any],
                    let link = hash(item["hash"]), let key = hash(item["key"])
                else { return nil }
                let name = (item["name"] as? String).map { String($0.prefix(maxText)) } ?? ""
                return GmailMenuSnapshot.Item(hash: link, key: key, name: name, count: count(item["count"]))
            }
            return .menu(
                items: items, current: hash(message["current"]),
                language: (message["lang"] as? String).map { String($0.prefix(16)) })
        case "location":
            return hash(message["current"]).map(GmailMenuMessage.location)
        case "pane":
            return (message["mode"] as? String).flatMap(ReadingPane.init).map(GmailMenuMessage.pane)
        case "drawn":
            return .drawn
        case "pager":
            // No buttons: no pager. Otherwise each must say plainly whether it can be pressed.
            if message["older"] == nil, message["newer"] == nil { return .pager(nil) }
            guard let older = flag(message["older"]), let newer = flag(message["newer"]) else { return nil }
            return .pager(GmailPager(range: message["range"] as? String ?? "", hasOlder: older, hasNewer: newer))
        default:
            return nil
        }
    }

    /// Applies the message to an account's snapshot.
    public func apply(to snapshot: inout GmailMenuSnapshot) {
        switch self {
        case .status(let status): snapshot.apply(status: status)
        case .menu(let items, let current, let language):
            snapshot.apply(items: items, current: current, language: language)
        case .location(let current): snapshot.apply(items: snapshot.items, current: current, language: nil)
        case .pane(let pane): snapshot.readingPane = pane
        case .pager(let pager): snapshot.pager = pager
        case .drawn: break
        }
    }

    /// A count as a JavaScript number (NSNumber); booleans, strings and fractions don't count.
    private static func count(_ value: Any?) -> Int {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return 0 }
        let double = number.doubleValue
        guard double.isFinite, double == double.rounded(), abs(double) < 1e15 else { return 0 }
        return Int(double)
    }

    /// A JavaScript boolean; numbers (also 0 and 1) and strings don't count.
    private static func flag(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    /// A location hash (also a menu link's): starts with "#", one line, not absurdly long.
    private static func hash(_ value: Any?) -> String? {
        guard let text = value as? String, text.hasPrefix("#"), text.count <= 2000,
            !text.contains(where: \.isNewline)
        else { return nil }
        return text
    }
}

/// A desktop notification Gmail raised, as the notification shim hands it over.
public struct GmailNotificationMessage: Equatable {
    public let title: String?
    public let body: String?
    /// What the shim calls this notification, to hand a click back to it: a few letters and
    /// digits, else nil.
    public let note: String?

    public init(title: String?, body: String?, note: String? = nil) {
        self.title = title
        self.body = body
        self.note = note
    }

    static let maxText = 500
    static let maxNote = 32

    /// nil unless it is a dictionary; missing or non-text fields are nil.
    public static func parse(_ body: Any?) -> GmailNotificationMessage? {
        guard let note = body as? [String: Any] else { return nil }
        let text = { (key: String) in (note[key] as? String).map { String($0.prefix(maxText)) } }
        let id = (note["id"] as? String).flatMap { id in
            !id.isEmpty && id.count <= maxNote && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
                ? id : nil
        }
        return GmailNotificationMessage(title: text("title"), body: text("body"), note: id)
    }
}

/// An extension's button in Gmail's action bar pressed (`Scripts.gmailActionBar`): its id and
/// the conversations' thread ids. Checked as everything from the page is; the ids themselves
/// are sorted out by `ActionBarButton.conversationIDs`.
public struct ActionBarPress: Equatable {
    public let id: String
    public let conversations: [String]

    public init(id: String, conversations: [String]) {
        self.id = id
        self.conversations = conversations
    }

    /// nil unless it is the script's press, with an id and a list of texts.
    public static func parse(_ body: Any?) -> ActionBarPress? {
        guard let message = body as? [String: Any], message["type"] as? String == "actionBar",
            let id = message["id"] as? String, (1...ActionBarButton.maxID).contains(id.count),
            let raw = message["conversations"] as? [Any]
        else { return nil }
        let texts = raw.prefix(ActionBarButton.maxConversations * 2).compactMap { $0 as? String }
        return ActionBarPress(id: id, conversations: texts)
    }
}
