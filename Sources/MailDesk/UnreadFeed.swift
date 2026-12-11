import Foundation
import OSLog
import WebKit

/// Unread mail for an account whose page isn't loaded, read from Gmail's Atom feed.
///
/// Privacy: the only request goes to mail.google.com, with that account's own mail.google.com
/// cookies attached by hand (what WebKit would send), redirects are refused so the cookies can't
/// travel further, and nothing is cached or stored.
enum UnreadFeed {
    struct Summary {
        let unread: Int
        /// The newest unread messages in the inbox, newest first. Gmail lists at most 20.
        let entries: [Entry]
    }

    /// One unread message: just enough to tell new mail and name it in a notification.
    struct Entry {
        let id: String
        let arrived: Date?
        let sender: String?
        let subject: String?
    }

    private static let feedURL = URL(string: "https://mail.google.com/mail/u/0/feed/atom")!
    /// Only the outcome; the account appears as its sidebar position.
    private static let log = Logger(subsystem: "io.github.brannpark.MailDesk", category: "unreadFeed")

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration, delegate: RefuseRedirects(), delegateQueue: nil)
    }()

    @MainActor
    static func check(_ store: WKWebsiteDataStore, position: Int) async -> Summary? {
        let host = feedURL.host()!
        let all = await store.savedCookies()
        let cookies = all.filter { cookie in
            // ".google.com" and "mail.google.com" both apply to mail.google.com.
            let domain = cookie.domain.lowercased().trimmingPrefix(".")
            return host == domain || host.hasSuffix("." + domain)
        }
        let hasSID = cookies.contains { $0.name == "SID" }
        guard !cookies.isEmpty else {
            log.info("Account \(position): no cookies for mail.google.com (\(all.count) in store)")
            return nil
        }

        var request = URLRequest(url: feedURL)
        HTTPCookie.requestHeaderFields(with: cookies).forEach { request.setValue($1, forHTTPHeaderField: $0) }
        request.setValue(WebSession.userAgent, forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse
        else {
            log.info("Account \(position): feed request failed (\(cookies.count) cookies, SID \(hasSID))")
            return nil
        }
        guard http.statusCode == 200, http.url?.host() == host else {
            log.info("Account \(position): feed status \(http.statusCode) (\(cookies.count) cookies, SID \(hasSID))")
            return nil
        }
        let summary = FeedReader.read(data)
        // Every minute per account: success only at debug level.
        if summary == nil {
            log.info("Account \(position): feed unparsable (\(cookies.count) cookies, SID \(hasSID))")
        } else {
            log.debug("Account \(position): feed read (\(cookies.count) cookies, SID \(hasSID))")
        }
        return summary
    }
}

/// Picks the unread count and each entry's id, arrival time, sender and subject out of the feed.
private final class FeedReader: NSObject, XMLParserDelegate {
    private var unread: Int?
    private var entries: [UnreadFeed.Entry] = []
    private var fields: [String: String] = [:]
    private var inEntry = false
    private var inAuthor = false
    private var text = ""

    private static let dates: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func read(_ data: Data) -> UnreadFeed.Summary? {
        let reader = FeedReader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        parser.parse()
        guard let unread = reader.unread else { return nil }
        return UnreadFeed.Summary(unread: unread, entries: reader.entries)
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        if name == "entry" { inEntry = true; fields = [:] }
        if name == "author" { inAuthor = true }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if text.count < 500 { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        guard inEntry else {
            if name == "fullcount" { unread = Int(value) }
            return
        }
        switch name {
        case "author": inAuthor = false
        case "name" where inAuthor, "title" where !inAuthor, "id", "issued":
            if !value.isEmpty { fields[inAuthor ? "sender" : name] = String(value.prefix(200)) }
        case "entry":
            inEntry = false
            guard let id = fields["id"] else { return }
            entries.append(UnreadFeed.Entry(id: id, arrived: fields["issued"].flatMap(Self.dates.date(from:)),
                                            sender: fields["sender"], subject: fields["title"]))
        default: break
        }
    }
}

/// Cookies are set by hand on the request, so no redirect may take them to another address.
private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
