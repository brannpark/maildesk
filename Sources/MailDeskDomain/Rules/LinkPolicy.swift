import Foundation

/// Where a link goes: Gmail and Google sign-in stay in the app, everything else opens in the
/// browser. Gmail and Google change their addresses now and then; this is the place to update.
public enum LinkPolicy {
    /// Google's account chooser actions, which would put a second account into one store.
    public enum AccountSwitch: Equatable, Sendable {
        /// "Add another account"
        case addAnother
        /// /mail/u/1 and up: another account already signed in to the same store.
        case switchToOther
    }

    public static func accountSwitch(for url: URL) -> AccountSwitch? {
        guard let host = url.host()?.lowercased() else { return nil }
        if host == "accounts.google.com", url.path().localizedCaseInsensitiveContains("addsession") {
            return .addAnother
        }
        // /mail/u/0 is the store's own account.
        if host == "mail.google.com", url.path().wholeMatch(of: #/\/mail\/u\/[1-9][0-9]*(\/.*)?/#) != nil {
            return .switchToOther
        }
        return nil
    }

    public static func isWeb(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased()
        return scheme == "https" || scheme == "http"
    }

    /// Hosts that serve Gmail, Google sign-in and attachment previews.
    static let appHosts: Set<String> = [
        "mail.google.com", "accounts.google.com", "accounts.youtube.com",
        "myaccount.google.com", "ogs.google.com", "contacts.google.com",
    ]
    static let appHostSuffixes = [".gstatic.com", ".googleusercontent.com"]
    /// On google.com itself only the sign-in paths belong in the app.
    static let signInPaths = ["/accounts", "/a/", "/signin"]

    /// Whether a page belongs in the app. A URL without a host (about:blank) stays.
    public static func staysInApp(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased(), !host.isEmpty else { return true }
        if appHosts.contains(host) || appHostSuffixes.contains(where: host.hasSuffix) { return true }
        if host == "google.com" || host == "www.google.com" {
            return signInPaths.contains { url.path().hasPrefix($0) }
        }
        return false
    }

    /// The address to open in the browser: Gmail wraps outside links in google.com/url?q=…,
    /// and the wrapper is removed so the browser goes straight there. A wrapper whose target
    /// isn't a web address is opened as it is.
    public static func outsideTarget(for url: URL) -> URL {
        guard let host = url.host()?.lowercased(), host == "google.com" || host.hasSuffix(".google.com"),
            url.path() == "/url",
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
            let inner = items.first(where: { $0.name == "q" || $0.name == "url" })?.value,
            let target = URL(string: inner), isWeb(target), target.host() != nil
        else { return url }
        return target
    }

    /// Whether a page is Gmail itself.
    public static func isGmail(_ url: URL?) -> Bool {
        url?.host()?.lowercased() == "mail.google.com"
    }
}

/// Gmail addresses the app opens. Always account 0: each data store holds one account.
public enum GmailLinks {
    public static let inbox = URL(string: "https://mail.google.com/mail/u/0/")!

    /// The conversation of a message the unread feed listed, as an address hash. The feed names
    /// a message `tag:gmail.google.com,2004:<decimal id>`; Gmail's page opens the conversation
    /// of that id written in hex (the form its addresses used before their current one, still
    /// taken and turned into it). In the inbox, where the feed's mail is: `#all/` would select
    /// All Mail in the sidebar. nil for anything else.
    public static func conversation(feedEntryID: String) -> String? {
        let prefix = "tag:gmail.google.com,2004:"
        guard feedEntryID.hasPrefix(prefix) else { return nil }
        let digits = feedEntryID.dropFirst(prefix.count)
        guard !digits.isEmpty, digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber),
            let number = UInt64(digits), number > 0
        else { return nil }
        return conversationPrefix + String(number, radix: 16)
    }

    static let conversationPrefix = "#inbox/"

    /// A conversation by Gmail's thread id (hexadecimal, as the Gmail API names it); nil for
    /// anything else.
    public static func conversation(threadID: String) -> String? {
        let hash = conversationPrefix + threadID.lowercased()
        return isConversation(hash) ? hash : nil
    }

    /// The conversation of Gmail's popout window, which its notification's click opens while
    /// the page is out of sight: `/mail/u/0/popout?…&th=#thread-f:<decimal>&cvid=1`, the `#`
    /// unescaped, so the id lands in the fragment (escaped, it stays in `th`). nil for anything
    /// else.
    public static func conversation(popout url: URL) -> String? {
        guard url.scheme?.lowercased() == "https", url.host?.lowercased() == "mail.google.com",
            url.path.hasPrefix("/mail/"), url.path.hasSuffix("/popout"),
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        let candidates = [parts.fragment, parts.queryItems?.first { $0.name == "th" }?.value]
        for case let thread? in candidates {
            let id = thread.drop { $0 == "#" }.prefix { $0 != "&" }
            guard id.hasPrefix("thread-f:") else { continue }
            return conversation(feedEntryID: "tag:gmail.google.com,2004:" + id.dropFirst("thread-f:".count))
        }
        return nil
    }

    /// Whether a hash is one `conversation(feedEntryID:)` makes (it comes back through a
    /// notification's user info).
    public static func isConversation(_ hash: String) -> Bool {
        guard hash.hasPrefix(conversationPrefix) else { return false }
        let id = hash.dropFirst(conversationPrefix.count)
        return (1...16).contains(id.count) && id.allSatisfy { "0123456789abcdef".contains($0) }
    }

    /// The inbox page opened at a hash, e.g. a conversation; not a hash (no "#"): the inbox. The
    /// fragment is percent-encoded as needed, so the address always parses.
    public static func inbox(at hash: String) -> URL {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "mail.google.com"
        parts.path = inbox.path + "/"
        parts.fragment = hash.hasPrefix("#") ? String(hash.dropFirst()) : nil
        return parts.url!
    }
    /// Gmail's settings, General tab, where "Desktop notifications" is.
    public static let generalSettings = URL(string: "https://mail.google.com/mail/u/0/#settings/general")!

    /// Gmail's full-window compose page, filled in from a mailto: link when one is given.
    /// mailto fields map onto Gmail's compose parameters (subject is "su"); unknown fields and
    /// empty values are dropped, and a link that isn't mailto: gives an empty message.
    public static func compose(from mailto: URL? = nil) -> URL {
        var query = [
            URLQueryItem(name: "view", value: "cm"),
            URLQueryItem(name: "fs", value: "1"),
            URLQueryItem(name: "tf", value: "1"),
        ]
        if let mailto, mailto.scheme?.lowercased() == "mailto",
            let link = URLComponents(url: mailto, resolvingAgainstBaseURL: false)
        {
            var recipients: [String] = []
            let path = link.path.trimmingCharacters(in: .whitespaces)
            if !path.isEmpty { recipients.append(path) }
            let fieldNames = ["cc": "cc", "bcc": "bcc", "subject": "su", "body": "body"]
            for item in link.queryItems ?? [] {
                guard let value = item.value, !value.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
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
        // queryItems leaves "+" as it is, and Gmail reads it as a space: "me+tag@example.com"
        // would lose its tag. Only values can hold one, so every "+" is encoded.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url!
    }
}
