import Foundation
import MailDeskDomain
import Testing

@testable import MailDeskData

private typealias Cookie = SignInCookies.Cookie

private let sid = Cookie(name: "SID", domain: ".google.com", value: "sid-value")

private let goodFeed = Data(
    """
    <?xml version="1.0" encoding="UTF-8"?>
    <feed version="0.3" xmlns="http://purl.org/atom/ns#">
    <fullcount>1</fullcount>
    <entry><title>Hi</title><issued>2026-12-11T08:59:00Z</issued><id>tag:1</id><author><name>Ann</name></author></entry>
    </feed>
    """.utf8)

private func response(_ status: Int, url: String = "https://mail.google.com/mail/u/0/feed/atom") -> HTTPURLResponse {
    HTTPURLResponse(url: URL(string: url)!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
}

// MARK: The request

@MainActor
struct FeedRequestTests {
    @Test func requestCarriesMailGoogleCookiesOnly() throws {
        let request = try #require(
            UnreadFeedClient.request(cookies: [
                sid,
                Cookie(name: "HSID", domain: "google.com", value: "h"),
                Cookie(name: "GMAIL_AT", domain: "mail.google.com", value: "g"),
                Cookie(name: "OSID", domain: ".MAIL.Google.com", value: "o"),
                Cookie(name: "ACC", domain: "accounts.google.com", value: "no"),
                Cookie(name: "YT", domain: ".youtube.com", value: "no"),
                Cookie(name: "EVIL", domain: "mail.google.com.evil.com", value: "no"),
                Cookie(name: "LOOK", domain: "notgoogle.com", value: "no"),
                Cookie(name: "LOOK2", domain: ".ail.google.com", value: "no"),
                Cookie(name: "SUB", domain: "x.mail.google.com", value: "no"),
                Cookie(name: "EMPTY", domain: "", value: "no"),
                Cookie(name: "DOT", domain: ".", value: "no"),
            ]))
        #expect(request.value(forHTTPHeaderField: "Cookie") == "SID=sid-value; HSID=h; GMAIL_AT=g; OSID=o")
    }

    @Test func requestIsTheFeedWithoutCachesOrStoredCookies() throws {
        let request = try #require(UnreadFeedClient.request(cookies: [sid]))
        #expect(request.url == URL(string: "https://mail.google.com/mail/u/0/feed/atom"))
        #expect(request.url == UnreadFeedClient.feedURL)
        #expect(request.httpMethod == "GET")
        #expect(request.httpBody == nil)
        #expect(request.httpShouldHandleCookies == false)
        #expect(request.cachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
        #expect(request.timeoutInterval == 20)
        #expect(request.value(forHTTPHeaderField: "User-Agent") == ClientIdentity.userAgent)
        #expect(Set(request.allHTTPHeaderFields?.keys.map { $0.lowercased() } ?? []) == ["cookie", "user-agent"])
    }

    /// Google's sign-in refuses WKWebView's agent; the feed sends Safari's like the pages.
    @Test func userAgentIsSafaris() {
        let agent = ClientIdentity.userAgent
        #expect(agent.hasPrefix("Mozilla/5.0 (Macintosh;"))
        #expect(agent.contains("Safari/"))
        #expect(agent.contains("Version/"))
        #expect(!agent.contains("Chrome"))
        #expect(!agent.contains("\n") && !agent.contains("\r"))
    }

    @Test func noCookiesIsNoRequest() {
        #expect(UnreadFeedClient.request(cookies: []) == nil)
    }

    @Test(arguments: [
        "accounts.google.com", "mail.google.com.evil.com", "notgoogle.com", "evil.com",
        "gmail.com", "", ".", "x.mail.google.com", "com.mail.google", "google.co",
    ])
    func cookiesForOtherHostsAreNoRequest(_ domain: String) {
        #expect(UnreadFeedClient.request(cookies: [Cookie(name: "SID", domain: domain, value: "v")]) == nil)
    }

    /// Cookies that would break the header or add one of their own are left out.
    @Test(arguments: [
        ("a;b", "v"), ("a,b", "v"), ("a b", "v"), (" a", "v"), ("a\tb", "v"), ("", "v"),
        ("a\r\nX-Evil: 1", "v"), ("a\nb", "v"), ("a\u{0}", "v"), ("a\u{7F}", "v"), ("名前", "v"),
        ("é", "v"), ("a\u{200B}", "v"),
        ("SID", "v;x"), ("SID", "v,x"), ("SID", "v\r\nX-Evil: 1"), ("SID", "v\n"), ("SID", "\r"),
        ("SID", "\u{1}"), ("SID", "v\u{0}"), ("SID", "v\u{7F}"), ("SID", "é"), ("SID", "v\u{2028}"),
        ("SID", " lead"), ("SID", "trail "), ("SID", " "), ("SID", ""), ("SID", "a\tb"),
        ("SID", "v\u{85}x"), ("SID", "🍪"),
    ])
    func unsafeCookiesAreLeftOut(_ name: String, _ value: String) throws {
        let bad = Cookie(name: name, domain: ".google.com", value: value)
        #expect(UnreadFeedClient.request(cookies: [bad]) == nil)
        let request = try #require(
            UnreadFeedClient.request(cookies: [bad, Cookie(name: "HSID", domain: ".google.com", value: "ok")]))
        let header = try #require(request.value(forHTTPHeaderField: "Cookie"))
        #expect(header == "HSID=ok")
        #expect(request.allHTTPHeaderFields?.count == 2)
        #expect(request.value(forHTTPHeaderField: "X-Evil") == nil)
    }

    @Test(arguments: [
        ("SID", "a b"), ("SID", "AbC-123_.~!#$%&'*+/:<>?@[]^`{|}=\""), ("__Secure-3PSID", "x=y"),
        ("a!#$%&'*+-.^_`|~", "1"),
    ])
    func ordinaryCookiesAreSentAsTheyAre(_ name: String, _ value: String) throws {
        let request = try #require(
            UnreadFeedClient.request(cookies: [Cookie(name: name, domain: "google.com", value: value)]))
        #expect(request.value(forHTTPHeaderField: "Cookie") == "\(name)=\(value)")
    }

    @Test func manyCookiesAreJoined() throws {
        let cookies = (0..<100).map { Cookie(name: "C\($0)", domain: ".google.com", value: "\($0)") }
        let request = try #require(UnreadFeedClient.request(cookies: cookies))
        #expect(request.value(forHTTPHeaderField: "Cookie")?.components(separatedBy: "; ").count == 100)
    }
}

// MARK: Fetching

@MainActor
struct UnreadFeedClientTests {
    @Test func readsTheFeed() async throws {
        let http = FakeHTTP(body: goodFeed)
        let log = RecordingLog()
        let summary = await UnreadFeedClient(http: http, log: log).summary(cookies: [sid], position: 1)
        #expect(summary?.unread == 1)
        #expect(summary?.entries.map(\.subject) == ["Hi"])
        #expect(log.notes.isEmpty)
        #expect(http.requests.count == 1)
        #expect(http.requests.first == UnreadFeedClient.request(cookies: [sid]))
    }

    @Test func noCookiesSendsNothing() async {
        let http = FakeHTTP(body: goodFeed)
        let log = RecordingLog()
        let foreign = [
            Cookie(name: "SID", domain: "notgoogle.com", value: "x"),
            Cookie(name: "SID", domain: "mail.google.com.evil.com", value: "y"),
        ]
        let summary = await UnreadFeedClient(http: http, log: log).summary(cookies: foreign, position: 3)
        #expect(summary == nil)
        #expect(http.requests.isEmpty)
        #expect(log.notes == ["Account 3: no cookies for mail.google.com (2 in store)"])
    }

    @Test func networkErrorIsNil() async {
        let http = FakeHTTP { _ in throw FakeNetworkError() }
        let log = RecordingLog()
        let summary = await UnreadFeedClient(http: http, log: log)
            .summary(cookies: [sid, Cookie(name: "HSID", domain: "google.com", value: "h")], position: 2)
        #expect(summary == nil)
        #expect(http.requests.count == 1)
        #expect(log.notes == ["Account 2: feed request failed (2 cookies)"])
    }

    @Test func cancellationIsNil() async {
        let http = FakeHTTP { _ in throw CancellationError() }
        let log = RecordingLog()
        #expect(await UnreadFeedClient(http: http, log: log).summary(cookies: [sid], position: 1) == nil)
        #expect(log.notes.count == 1)
    }

    @Test(arguments: [0, 100, 201, 204, 301, 302, 303, 304, 400, 401, 403, 404, 429, 500, 503, 999])
    func statusOtherThan200IsNil(_ status: Int) async {
        let http = FakeHTTP { _ in (goodFeed, response(status)) }
        let log = RecordingLog()
        #expect(await UnreadFeedClient(http: http, log: log).summary(cookies: [sid], position: 4) == nil)
        #expect(log.notes == ["Account 4: feed status \(status) (1 cookies)"])
    }

    /// Only Gmail's own answer counts: one from anywhere else (a redirect to sign-in) doesn't.
    @Test(arguments: [
        "https://accounts.google.com/ServiceLogin",
        "https://mail.google.com.evil.com/mail/u/0/feed/atom",
        "https://evil.com/mail/u/0/feed/atom",
        "https://google.com/",
        "https://notmail.google.com/",
        "file:///etc/passwd",
        "about:blank",
    ])
    func answerFromAnotherHostIsNil(_ url: String) async {
        let http = FakeHTTP { _ in (goodFeed, response(200, url: url)) }
        let log = RecordingLog()
        #expect(await UnreadFeedClient(http: http, log: log).summary(cookies: [sid], position: 1) == nil)
        #expect(log.notes == ["Account 1: feed status 200 (1 cookies)"])
    }

    @Test func hostIsComparedWithoutCase() async {
        let http = FakeHTTP { _ in (goodFeed, response(200, url: "https://MAIL.Google.COM/mail/u/0/feed/atom")) }
        #expect(
            await UnreadFeedClient(http: http, log: RecordingLog()).summary(cookies: [sid], position: 1)?.unread == 1)
    }

    @Test(arguments: [
        Raw(Data(), "empty"),
        Raw(Data("<html><title>Gmail</title><body>Sign in</body></html>".utf8), "a sign-in page"),
        Raw(Data("{\"unread\": 3}".utf8), "JSON"),
        Raw(Data([0xFF, 0xFE, 0x00, 0x01]), "binary"),
        Raw(Data("<feed><title>No count</title></feed>".utf8), "a feed without a count"),
    ])
    func unparsableBodyIsNil(_ body: Raw) async {
        let http = FakeHTTP(body: body.value as! Data)
        let log = RecordingLog()
        #expect(await UnreadFeedClient(http: http, log: log).summary(cookies: [sid], position: 5) == nil)
        #expect(log.notes == ["Account 5: feed unparsable (1 cookies)"])
    }

    /// Logs name the account by position and count cookies; they never carry cookie values.
    @Test func logsCarryNoCookieValues() async {
        let secret = Cookie(name: "SID", domain: ".google.com", value: "TOP-SECRET")
        let log = RecordingLog()
        for http in [
            FakeHTTP { _ in throw FakeNetworkError() }, FakeHTTP(status: 500, body: goodFeed),
            FakeHTTP(body: Data("x".utf8)),
        ] {
            _ = await UnreadFeedClient(http: http, log: log).summary(cookies: [secret], position: 1)
        }
        #expect(log.notes.count == 3)
        #expect(!log.notes.contains { $0.contains("TOP-SECRET") || $0.contains("SID") })
    }

    /// Unsafe cookies are filtered before the count in the log and before anything is sent.
    @Test func onlyUnsafeCookiesSendNothing() async {
        let http = FakeHTTP(body: goodFeed)
        let log = RecordingLog()
        let cookies = [Cookie(name: "SID", domain: ".google.com", value: "a\r\nX: y")]
        #expect(await UnreadFeedClient(http: http, log: log).summary(cookies: cookies, position: 1) == nil)
        #expect(http.requests.isEmpty)
        #expect(log.notes == ["Account 1: no cookies for mail.google.com (1 in store)"])
    }
}
