import AppKit

/// Where a link goes: Gmail and Google sign-in stay in the app, everything else opens in the
/// browser. Gmail and Google change their addresses now and then; this is the place to update.
enum LinkPolicy {
    /// Google's account chooser actions, which would put a second account into one store.
    enum AccountSwitch {
        /// "Add another account"
        case addAnother
        /// /mail/u/1 and up: another account already signed in to the same store.
        case switchToOther
    }

    static func accountSwitch(for url: URL) -> AccountSwitch? {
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

    static func isWeb(_ url: URL) -> Bool {
        url.scheme == "https" || url.scheme == "http"
    }

    /// Hosts that serve Gmail, Google sign-in and attachment previews.
    private static let appHosts: Set<String> = [
        "mail.google.com", "accounts.google.com", "accounts.youtube.com",
        "myaccount.google.com", "ogs.google.com", "contacts.google.com",
    ]
    private static let appHostSuffixes = [".gstatic.com", ".googleusercontent.com"]
    /// On google.com itself only the sign-in paths belong in the app.
    private static let signInPaths = ["/accounts", "/a/", "/signin"]

    static func staysInApp(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return true }
        if appHosts.contains(host) || appHostSuffixes.contains(where: host.hasSuffix) { return true }
        if host == "google.com" || host == "www.google.com" {
            return signInPaths.contains { url.path().hasPrefix($0) }
        }
        return false
    }

    /// Opens a link in the browser (Chrome if the user prefers it). Gmail wraps outside links
    /// in google.com/url?q=…; the wrapper is removed so the browser goes straight there.
    static func openOutside(_ url: URL) {
        let target = unwrapped(url) ?? url
        let chrome = Prefs.flag(Prefs.openLinksInChrome, default: false)
            ? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") : nil
        if let chrome {
            NSWorkspace.shared.open([target], withApplicationAt: chrome, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(target)
        }
    }

    private static func unwrapped(_ url: URL) -> URL? {
        guard let host = url.host()?.lowercased(), host == "google.com" || host.hasSuffix(".google.com"),
              url.path() == "/url",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let inner = items.first(where: { $0.name == "q" || $0.name == "url" })?.value,
              let target = URL(string: inner), isWeb(target) else { return nil }
        return target
    }
}
