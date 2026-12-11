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
        /// Sender and subject of the newest unread message, for a notification.
        let newest: String?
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

/// Picks the unread count and the first entry's title and author out of the Atom feed.
private final class FeedReader: NSObject, XMLParserDelegate {
    private var unread: Int?
    private var title: String?
    private var author: String?
    private var inEntry = false
    private var inAuthor = false
    private var entriesSeen = 0
    private var text = ""

    static func read(_ data: Data) -> UnreadFeed.Summary? {
        let reader = FeedReader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        parser.parse()
        guard let unread = reader.unread else { return nil }
        let newest = [reader.author, reader.title].compactMap { $0 }.joined(separator: ": ")
        return UnreadFeed.Summary(unread: unread, newest: newest.isEmpty ? nil : newest)
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        if name == "entry" { inEntry = true; entriesSeen += 1 }
        if name == "author" { inAuthor = true }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if text.count < 500 { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let value200 = value.isEmpty ? nil : String(value.prefix(200))
        switch name {
        case "fullcount" where !inEntry: unread = Int(value)
        case "title" where inEntry && entriesSeen == 1 && !inAuthor: title = value200
        case "name" where inEntry && entriesSeen == 1 && inAuthor: author = value200
        case "author": inAuthor = false
        case "entry":
            inEntry = false
            // Only the newest entry is needed.
            if entriesSeen == 1 { parser.abortParsing() }
        default: break
        }
        text = ""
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
