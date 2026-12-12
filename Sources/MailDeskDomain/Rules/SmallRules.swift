import Foundation

/// A window appearance; the Presentation layer turns it into SwiftUI's color scheme.
public enum Appearance: Equatable, Sendable {
    case light, dark

    /// Gmail's dark theme is an account setting and ignores prefers-color-scheme, so the window
    /// follows the page's background colour. Components are sRGB, 0…1 (out-of-range values are
    /// clamped). nil for a mostly transparent colour, which says nothing.
    public static func of(red: Double, green: Double, blue: Double, alpha: Double) -> Appearance? {
        let clamp = { (value: Double) in value.isNaN ? 0 : min(max(value, 0), 1) }
        guard clamp(alpha) > 0.5 else { return nil }
        let luminance = 0.2126 * clamp(red) + 0.7152 * clamp(green) + 0.0722 * clamp(blue)
        return luminance < 0.5 ? .dark : .light
    }
}

/// Names for downloaded attachments, saved to ~/Downloads (the one folder the sandbox may
/// write). An existing file is never overwritten: "report.pdf" becomes "report (1).pdf".
public enum DownloadName {
    public static let fallback = "Attachment"
    /// Past this many numbered names the time is added instead of trying further.
    public static let maxNumber = 9999

    /// The page's suggested name, reduced to a plain file name: only the last path component
    /// (a name must not lead outside the folder), no leading dots (hidden files) and no control
    /// characters. Empty, "." and ".." give `fallback`.
    public static func sanitized(_ suggested: String) -> String {
        let last = suggested.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        let visible = String(last.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        let trimmed = visible.trimmingCharacters(in: .whitespaces)
        // Spaces between leading dots (". .profile") would leave a name starting with a space.
        let name = String(trimmed.drop { $0 == "." || $0.isWhitespace })
        return name.isEmpty ? fallback : name
    }

    /// `name`, or "stem (n).ext" with the smallest n that `exists` doesn't report.
    /// - Parameter unique: appended when every number up to `maxNumber` is taken.
    public static func free(_ name: String, exists: (String) -> Bool, unique: () -> String) -> String {
        guard exists(name) else { return name }
        let (stem, suffix) = split(name)
        for number in 1...maxNumber {
            let candidate = "\(stem) (\(number))\(suffix)"
            if !exists(candidate) { return candidate }
        }
        return "\(stem) (\(unique()))\(suffix)"
    }

    /// "archive.tar.gz" splits as "archive.tar" and ".gz"; a name without a dot has no suffix.
    static func split(_ name: String) -> (stem: String, suffix: String) {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return (name, "") }
        return (String(name[..<dot]), String(name[dot...]))
    }
}

/// Website data stores that belong to no account (left by a sign-in window open at quit).
public enum OrphanStores {
    /// Folder names that are store ids of neither an account nor a store open right now.
    /// Names that aren't ids are someone else's and left alone.
    public static func find(folderNames: [String], accounts: Set<UUID>, open: Set<UUID>) -> [UUID] {
        var found: [UUID] = []
        for name in folderNames {
            guard let id = UUID(uuidString: name), !accounts.contains(id), !open.contains(id),
                !found.contains(id)
            else { continue }
            found.append(id)
        }
        return found
    }

    /// WebKit refuses to delete a store a web view still uses, and a torn-down Gmail page can
    /// take a few seconds to let go: the delays before each try. One still left is deleted at
    /// the next launch.
    public static let removalDelays: [TimeInterval] = [1, 3, 3, 3, 3]
}

/// Whether a store's cookies hold a Google sign-in.
public enum SignInCookies {
    public struct Cookie: Equatable, Sendable {
        public let name: String
        public let domain: String
        public let value: String

        public init(name: String, domain: String, value: String) {
            self.name = name
            self.domain = domain
            self.value = value
        }

        /// Whether a browser would send this cookie to `host` (".google.com" and "google.com"
        /// both cover "mail.google.com").
        public func applies(to host: String) -> Bool {
            let domain = domain.lowercased().trimmingPrefix(".")
            let host = host.lowercased()
            guard !domain.isEmpty, !host.isEmpty else { return false }
            return host == domain || host.hasSuffix("." + domain)
        }
    }

    /// Google's session cookie: "SID" with a value, on google.com or one of its subdomains
    /// (not on a look-alike such as "notgoogle.com").
    public static func isSignedIn(_ cookies: [Cookie]) -> Bool {
        cookies.contains { cookie in
            let domain = cookie.domain.lowercased().trimmingPrefix(".")
            return cookie.name == "SID" && !cookie.value.isEmpty
                && (domain == "google.com" || domain.hasSuffix(".google.com"))
        }
    }
}
