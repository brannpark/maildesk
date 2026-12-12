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
