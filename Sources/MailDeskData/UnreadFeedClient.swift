import Foundation
import MailDeskDomain

/// Fetches one HTTP request. The Platform's version is an ephemeral URLSession that refuses
/// redirects (cookies are attached by hand and must not travel further).
public protocol HTTPFetching: Sendable {
    /// - Returns: the body and the final response; throws on a network error.
    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// How MailDesk introduces itself to Google. Google's sign-in turns away WKWebView's own user
/// agent but accepts Safari's; the feed request sends the same one as the pages.
public enum ClientIdentity {
    public static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
}

/// Unread mail for an account whose page isn't loaded, read from Gmail's Atom feed.
///
/// Privacy: the only request goes to mail.google.com, with that account's own mail.google.com
/// cookies (what WebKit would send), and nothing is cached or stored.
@MainActor
public final class UnreadFeedClient: UnreadFeedSource {
    public static let feedURL = URL(string: "https://mail.google.com/mail/u/0/feed/atom")!

    private let http: HTTPFetching
    private let log: EventLog

    public init(http: HTTPFetching, log: EventLog) {
        self.http = http
        self.log = log
    }

    public func summary(cookies: [SignInCookies.Cookie], position: Int) async -> FeedSummary? {
        guard let request = Self.request(cookies: cookies) else {
            log.note("Account \(position): no cookies for mail.google.com (\(cookies.count) in store)")
            return nil
        }
        // `request(cookies:)` always sets the header; it is nil only when no cookie applies.
        let sent = request.value(forHTTPHeaderField: "Cookie")!.components(separatedBy: "; ").count
        guard let (data, response) = try? await http.fetch(request) else {
            log.note("Account \(position): feed request failed (\(sent) cookies)")
            return nil
        }
        // A redirect (to sign-in) must not count: only Gmail's own answer is the feed.
        guard response.statusCode == 200, response.url?.host()?.lowercased() == Self.feedURL.host() else {
            log.note("Account \(position): feed status \(response.statusCode) (\(sent) cookies)")
            return nil
        }
        guard let summary = AtomFeedParser.parse(data) else {
            log.note("Account \(position): feed unparsable (\(sent) cookies)")
            return nil
        }
        return summary
    }

    /// The feed request with the cookies that apply to mail.google.com, or nil when none do.
    /// Cookies that would break the header (separators, line breaks, control characters) are
    /// left out: a page could set such a value, and it must not add headers of its own.
    static func request(cookies: [SignInCookies.Cookie]) -> URLRequest? {
        let host = feedURL.host()!
        let pairs =
            cookies
            .filter { $0.applies(to: host) && isSafe($0.name, allowSpace: false) && isSafe($0.value, allowSpace: true) }
            .map { "\($0.name)=\($0.value)" }
        guard !pairs.isEmpty else { return nil }
        var request = URLRequest(url: feedURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 20)
        request.httpShouldHandleCookies = false
        request.setValue(pairs.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        request.setValue(ClientIdentity.userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    private static func isSafe(_ text: String, allowSpace: Bool) -> Bool {
        !text.isEmpty
            && text.unicodeScalars.allSatisfy { scalar in
                scalar.isASCII && scalar.value > 0x20 && scalar.value < 0x7F && !";,".unicodeScalars.contains(scalar)
                    || (allowSpace && scalar == " ")
            } && !(text.first == " " || text.last == " ")
    }
}
