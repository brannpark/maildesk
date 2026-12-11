import Foundation

/// What Gmail's window title tells about the account, e.g. "Inbox (12) - me@example.com - Gmail".
/// Gmail updates the title as mail arrives, which makes it the cheapest unread signal.
struct GmailTitle: Equatable {
    /// Unread conversations in the current view; 0 when the title shows no count.
    let unread: Int
    /// Whether the title shows a count at all: an open message's title is its subject.
    let hasCount: Bool
    /// The signed-in address, when the title contains one.
    let email: String?

    private static let addressPattern = #/[^\s()<>]+@[^\s()<>]+\.[^\s()<>]+/#
    private static let countPattern = #/\(([\d.,\s\u{00A0}]+)\)/#

    init?(_ title: String) {
        // Sign-in and error pages have other titles; they say nothing about mail.
        guard title.localizedCaseInsensitiveContains("gmail") || title.contains("@") else { return nil }
        email = title.firstMatch(of: Self.addressPattern).map { String($0.output) }
        // The count belongs to the view name, the part before the address.
        let view = title.components(separatedBy: " - ").first ?? title
        let digits = view.firstMatch(of: Self.countPattern).map { $0.output.1.filter(\.isNumber) } ?? ""
        unread = Int(digits) ?? 0
        hasCount = !digits.isEmpty
    }
}

/// Gmail addresses the app opens. Always account 0: each data store holds one account.
enum GmailLinks {
    static let inbox = URL(string: "https://mail.google.com/mail/u/0/")!

    /// Gmail's full-window compose page, filled in from a mailto: link when one is given.
    /// mailto fields map onto Gmail's compose parameters (subject is "su").
    static func compose(from mailto: URL? = nil) -> URL {
        var query = [
            URLQueryItem(name: "view", value: "cm"),
            URLQueryItem(name: "fs", value: "1"),
            URLQueryItem(name: "tf", value: "1"),
        ]
        if let mailto, let link = URLComponents(url: mailto, resolvingAgainstBaseURL: false) {
            var recipients: [String] = []
            if let path = link.path.removingPercentEncoding, !path.isEmpty { recipients.append(path) }
            let fieldNames = ["cc": "cc", "bcc": "bcc", "subject": "su", "body": "body"]
            for item in link.queryItems ?? [] {
                guard let value = item.value, !value.isEmpty else { continue }
                let field = item.name.lowercased()
                if field == "to" {
                    recipients.append(value)
                } else if let name = fieldNames[field] {
                    query.append(URLQueryItem(name: name, value: value))
                }
            }
            if !recipients.isEmpty {
                query.append(URLQueryItem(name: "to", value: recipients.joined(separator: ",")))
            }
        }
        var components = URLComponents(url: inbox, resolvingAgainstBaseURL: false)!
        components.queryItems = query
        return components.url!
    }
}
