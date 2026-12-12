import Foundation

/// One row under the selected account in the sidebar.
public struct MailboxEntry: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case system(SystemFolder)
        case category
        case label
    }

    public let hash: String
    public let key: String
    public let name: String
    public let kind: Kind
    public let count: Int
    /// Nesting of labels ("Parent/Child" is 1); 0 for everything else.
    public let depth: Int
    public var id: String { key }
}

/// Gmail's system folders, in Gmail's order.
public enum SystemFolder: String, CaseIterable, Sendable {
    case inbox = "#inbox"
    case starred = "#starred"
    case snoozed = "#snoozed"
    case important = "#imp"
    case sent = "#sent"
    case scheduled = "#scheduled"
    case drafts = "#drafts"
    case all = "#all"
    case spam = "#spam"
    case trash = "#trash"
}

/// Builds the sidebar's folder list from what Gmail's menu reported.
public enum MailboxCatalog {
    /// Gmail's own names, for folders folded under "More" (not in the page), so the list doesn't
    /// mix languages. Other languages fall back to English.
    static let names: [String: [SystemFolder: String]] = [
        "en": [
            .inbox: "Inbox", .starred: "Starred", .snoozed: "Snoozed", .important: "Important",
            .sent: "Sent", .scheduled: "Scheduled", .drafts: "Drafts", .all: "All Mail",
            .spam: "Spam", .trash: "Trash",
        ],
        "ko": [
            .inbox: "받은편지함", .starred: "별표편지함", .snoozed: "다시 알림 항목", .important: "중요편지함",
            .sent: "보낸편지함", .scheduled: "예약됨", .drafts: "임시보관함", .all: "전체보관함",
            .spam: "스팸함", .trash: "휴지통",
        ],
        "ru": [
            .inbox: "Входящие", .starred: "Помеченные", .snoozed: "Отложенные", .important: "Важное",
            .sent: "Отправленные", .scheduled: "Запланированные", .drafts: "Черновики",
            .all: "Вся почта", .spam: "Спам", .trash: "Корзина",
        ],
    ]

    /// The system folders (always all of them: those folded under "More" aren't in the page),
    /// then categories, then labels, each in the page's order. A key reported twice counts once.
    public static func entries(from items: [GmailMenuSnapshot.Item], language: String) -> [MailboxEntry] {
        let code = String(language.trimmingCharacters(in: .whitespaces).lowercased().prefix(2))
        let fallback = names[code] ?? names["en"]!
        var unique: [GmailMenuSnapshot.Item] = []
        var seen = Set<String>()
        for item in items where seen.insert(item.key).inserted { unique.append(item) }
        let byKey = Dictionary(uniqueKeysWithValues: unique.map { ($0.key, $0) })

        var result = SystemFolder.allCases.map { folder in
            let item = byKey[folder.rawValue]
            let name = item.map(\.name).flatMap { $0.isEmpty ? nil : $0 } ?? fallback[folder]!
            return MailboxEntry(
                hash: item?.hash ?? folder.rawValue, key: folder.rawValue, name: name,
                kind: .system(folder), count: item?.count ?? 0, depth: 0)
        }
        for item in unique where item.key.hasPrefix("#category/") && item.key.count > "#category/".count {
            let name = item.name.isEmpty ? String(item.key.dropFirst("#category/".count)) : item.name
            result.append(
                MailboxEntry(
                    hash: item.hash, key: item.key, name: name, kind: .category,
                    count: item.count, depth: 0))
        }
        for item in unique where item.key.hasPrefix("#label/") {
            // Nested labels are "Parent/Child"; Gmail's link text is the last part.
            let parts = item.key.dropFirst("#label/".count).split(separator: "/")
            guard let last = parts.last else { continue }
            result.append(
                MailboxEntry(
                    hash: item.hash, key: item.key,
                    name: item.name.isEmpty ? String(last) : item.name, kind: .label,
                    count: item.count, depth: parts.count - 1))
        }
        return result
    }

    /// The entry the current location belongs to, e.g. "#inbox/FMfc…" → Inbox; the longest
    /// matching key wins ("#label/A/B" over "#label/A"). nil when none matches.
    public static func match(_ current: String, in entries: [MailboxEntry]) -> MailboxEntry? {
        entries
            .filter { current == $0.key || current.hasPrefix($0.key + "/") }
            .max { $0.key.count < $1.key.count }
    }
}
