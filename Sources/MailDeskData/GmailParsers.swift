import Foundation
import MailDeskDomain

/// Reads Gmail's window title, e.g. "Inbox (12) - me@example.com - Gmail".
public enum GmailTitleParser {
    private static let addressPattern = #/[^\s()<>]+@[^\s()<>]+\.[^\s()<>]+/#
    private static let countPattern = #/\(([\d.,\s\u{00A0}]+)\)/#
    /// Gmail's titles are short; a longer one isn't Gmail's.
    static let maxLength = 1000

    /// nil for sign-in and error pages, which have other titles and say nothing about mail.
    public static func parse(_ title: String?) -> PageTitle? {
        guard let title, title.count <= maxLength,
            title.localizedCaseInsensitiveContains("gmail") || title.contains("@")
        else { return nil }
        // "View - address - Gmail": the account's address comes after the view. An open
        // message's view is its subject, which may hold other addresses, so look from the end.
        let parts = title.components(separatedBy: " - ")
        let email = parts.reversed().lazy.compactMap { $0.firstMatch(of: addressPattern) }.first.map {
            String($0.output)
        }
        // The count belongs to the view name, the part before the address. Grouping separators
        // differ by language ("1,234", "1.234", "1 234").
        let view = parts[0]
        let digits = view.firstMatch(of: countPattern).map { $0.output.1.filter(\.isASCIIDigit) } ?? ""
        // Too many digits for an Int is no count Gmail would show.
        guard let unread = digits.isEmpty ? 0 : Int(digits) else {
            return PageTitle(unread: 0, hasCount: false, email: email)
        }
        return PageTitle(unread: unread, hasCount: !digits.isEmpty, email: email)
    }
}

extension Character {
    /// 0-9 only: `isNumber` also takes other scripts' digits and fractions, which `Int` can't read.
    var isASCIIDigit: Bool { isASCII && isWholeNumber }
}

/// Reads Gmail's Atom feed (mail.google.com/mail/u/0/feed/atom): the inbox's unread count and
/// each entry's id, arrival time, sender and subject. Nothing else is kept.
public enum AtomFeedParser {
    /// Gmail lists 20; more is not its feed, and isn't read.
    static let maxEntries = 50
    /// Texts are cut at this length.
    static let maxText = 200

    /// nil when the data isn't Gmail's feed (no unread count).
    public static func parse(_ data: Data) -> FeedSummary? {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = reader
        parser.parse()
        guard let unread = reader.unread else { return nil }
        return FeedSummary(unread: unread, entries: reader.entries)
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var unread: Int?
        var entries: [FeedSummary.Entry] = []
        private var fields: [String: String] = [:]
        private var inEntry = false
        private var inAuthor = false
        private var text = ""

        private static let dates: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            return formatter
        }()

        func parser(
            _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
            qualifiedName: String?, attributes: [String: String] = [:]
        ) {
            text = ""
            if name == "entry" {
                inEntry = true
                fields = [:]
            }
            if name == "author", inEntry { inAuthor = true }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            // Only so much of any text is kept; the rest of a huge one is skipped.
            if text.count < AtomFeedParser.maxText * 2 { text += string }
        }

        func parser(
            _ parser: XMLParser, didEndElement name: String, namespaceURI: String?,
            qualifiedName: String?
        ) {
            let value = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(AtomFeedParser.maxText))
            text = ""
            guard inEntry else {
                // The feed's own count; a count inside an entry isn't it.
                if name == "fullcount", unread == nil { unread = Int(value).map { max($0, 0) } }
                return
            }
            switch name {
            case "author":
                inAuthor = false
            case "name" where inAuthor:
                fields["sender"] = value
            case "title" where !inAuthor, "id" where !inAuthor, "issued" where !inAuthor:
                fields[name] = value
            case "entry":
                inEntry = false
                guard let id = fields["id"], !id.isEmpty else { return }
                entries.append(
                    FeedSummary.Entry(
                        id: id, arrived: fields["issued"].flatMap(Self.dates.date(from:)),
                        sender: fields["sender"], subject: fields["title"]))
                if entries.count >= AtomFeedParser.maxEntries { parser.abortParsing() }
            default:
                break
            }
        }
    }
}
