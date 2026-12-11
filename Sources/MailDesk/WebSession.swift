import AppKit
import WebKit

/// A WKWebView for one account, with its delegates.
///
/// - `main`: the account's Gmail page in the main window.
/// - `compose`: a New Message window.
/// - `popup`: a window Gmail opens itself (a printed or popped-out message, …).
/// - `signIn`: the Add Account window (see SignInWindow).
@MainActor
final class WebSession: NSObject {
    enum Role { case main, compose, popup, signIn }

    /// Google's sign-in turns away WKWebView's own user agent but accepts Safari's.
    /// UnreadFeed sends the same one.
    static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

    let accountID: UUID
    let role: Role
    let webView: WKWebView
    /// The window a compose, popup or sign-in session owns.
    var window: NSWindow?
    /// The sign-in window, and popups opened from it, show the page's address.
    var showsAddressBar: Bool
    /// Back and forward for the toolbar. Gmail's views are hash changes, so each folder or
    /// message opened is an entry.
    let history = WebHistory()
    /// A main page on its way to Gmail's inbox, covered meanwhile.
    let loading = PageLoading()

    private var observations: [NSKeyValueObservation] = []
    private var themeCheck: Task<Void, Never>?
    private var titleCheck: Task<Void, Never>?
    private let relay = ScriptRelay()
    /// Popups get WebKit's configuration from their opener and must leave its handlers alone.
    private let ownsConfiguration: Bool

    init(accountID: UUID, role: Role, configuration: WKWebViewConfiguration? = nil) {
        self.accountID = accountID
        self.role = role
        ownsConfiguration = configuration == nil
        showsAddressBar = role == .signIn
        let configuration = configuration ?? Self.configuration(accountID: accountID, role: role)
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()

        if ownsConfiguration {
            relay.owner = self
            let scripts = configuration.userContentController
            scripts.add(relay, name: Scripts.notifyHandler)
            if role == .main { scripts.add(relay, contentWorld: .gmailNav, name: Scripts.gmailNavHandler) }
        }
        webView.customUserAgent = Self.userAgent
        webView.isInspectable = false // signed-in pages stay closed to Web Inspector
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = self
        webView.uiDelegate = self
        history.observe(webView)
        observe()
    }

    private static func configuration(accountID: UUID, role: Role) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = AppModel.shared.dataStore(for: accountID)
        let preferences = configuration.preferences
        preferences.javaScriptCanOpenWindowsAutomatically = true
        preferences.isElementFullscreenEnabled = true
        preferences.isFraudulentWebsiteWarningEnabled = true
        // Pages of accounts not on screen keep running for their unread counts, slowed down.
        preferences.inactiveSchedulingPolicy = .throttle

        let scripts = configuration.userContentController
        scripts.addUserScript(WKUserScript(
            source: Scripts.notificationShim, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if role == .main {
            let enabled = Prefs.flag(Prefs.gmailMenuInSidebar, default: true)
            scripts.addUserScript(WKUserScript(
                source: Scripts.gmailNav(enabled: enabled), injectionTime: .atDocumentStart,
                forMainFrameOnly: true, in: .gmailNav))
        }
        return configuration
    }

    func load(_ url: URL) {
        if role == .main { loading.start() }
        webView.load(URLRequest(url: url))
    }

    func reload() {
        if role == .main { loading.start() }
        webView.reload()
    }

    /// Stops the page and releases it; the session can't be used afterwards.
    func tearDown() {
        loading.finish()
        observations.removeAll()
        history.stop()
        themeCheck?.cancel()
        if ownsConfiguration {
            let scripts = webView.configuration.userContentController
            scripts.removeScriptMessageHandler(forName: Scripts.notifyHandler)
            if role == .main {
                scripts.removeScriptMessageHandler(forName: Scripts.gmailNavHandler, contentWorld: .gmailNav)
            }
        }
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
        window?.close()
    }

    private func observe() {
        observations.append(webView.observe(\.title, options: [.new]) { [weak self] webView, _ in
            let title = webView.title ?? ""
            Task { @MainActor in self?.titleChanged(title) }
        })
        guard role == .main else { return }
        // Gmail's dark theme is an account setting and ignores prefers-color-scheme, so the
        // window follows the page's background rather than the system.
        let recheck: @Sendable (WKWebView, Any) -> Void = { [weak self] _, _ in
            Task { @MainActor in self?.scheduleThemeCheck() }
        }
        observations += [
            webView.observe(\.underPageBackgroundColor, options: [.new]) { recheck($0, $1) },
            webView.observe(\.url, options: [.new]) { recheck($0, $1) },
            webView.observe(\.isLoading, options: [.new]) { recheck($0, $1) },
        ]
    }

    private func titleChanged(_ title: String) {
        switch role {
        case .main:
            // A title with the address comes a little before the mail list is drawn. The Gmail
            // menu probe says when it is; without the probe (turned off), this has to do.
            if GmailTitle(title)?.email != nil { loading.finish(after: 3) }
            // Gmail changes the hash and the title one after the other; read both once settled.
            titleCheck?.cancel()
            titleCheck = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                guard let self, !Task.isCancelled else { return }
                AppModel.shared.titleChanged(webView.title ?? title, view: webView.url?.fragment(percentEncoded: false) ?? "",
                                             for: accountID)
            }
        case .compose, .popup:
            if !title.isEmpty { window?.title = title }
        case .signIn:
            break
        }
    }

    // MARK: Theme

    /// Whether Gmail shows a dark theme; nil while loading and on any page but Gmail (sign-in
    /// pages follow the system themselves, and following them back would loop).
    private var gmailIsDark: Bool? {
        guard !webView.isLoading, webView.url?.host()?.lowercased() == "mail.google.com",
              let color = webView.underPageBackgroundColor.usingColorSpace(.sRGB),
              color.alphaComponent > 0.5 else { return nil }
        let luminance = 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent
        return luminance < 0.5
    }

    /// While Gmail loads, WebKit briefly reports a default background; a colour counts only
    /// once loading is done and it has held for half a second.
    private func scheduleThemeCheck() {
        themeCheck?.cancel()
        themeCheck = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self, let isDark = self.gmailIsDark else { return }
            AppModel.shared.pageAppearanceChanged(isDark, for: self.accountID)
        }
    }

    // MARK: Messages from page scripts

    fileprivate func received(_ message: WKScriptMessage) {
        switch message.name {
        case Scripts.gmailNavHandler:
            handleGmailNav(message.body, from: message.frameInfo, in: message.webView)
        case Scripts.notifyHandler:
            handleNotification(message.body, from: message.frameInfo)
        default:
            break
        }
    }

    /// Only Gmail's own top-level page may raise notifications.
    private func handleNotification(_ body: Any, from frame: WKFrameInfo) {
        let origin = frame.securityOrigin
        guard frame.isMainFrame, origin.protocol == "https", origin.host == "mail.google.com",
              let note = body as? [String: Any] else { return }
        AppModel.shared.pageNotification(
            title: note["title"] as? String ?? "Gmail",
            body: note["body"] as? String ?? "",
            accountID: accountID)
    }

    /// Popups stay hidden until their first page commits, so a link that turns out to belong
    /// in the browser never flashes an empty window.
    func revealPopupWindow() {
        guard role == .popup, let window, !window.isVisible else { return }
        window.center()
        window.makeKeyAndOrderFront(nil)
    }
}

/// Holds the session weakly: WKUserContentController keeps its handlers alive.
private final class ScriptRelay: NSObject, WKScriptMessageHandler {
    weak var owner: WebSession?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { owner?.received(message) }
    }
}

/// Whether a web view can go back or forward, published for SwiftUI.
@MainActor
final class WebHistory: ObservableObject {
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    private var observations: [NSKeyValueObservation] = []

    func observe(_ webView: WKWebView) {
        observations = [
            webView.observe(\.canGoBack, options: [.initial, .new]) { [weak self] webView, _ in
                let value = webView.canGoBack
                Task { @MainActor in if self?.canGoBack != value { self?.canGoBack = value } }
            },
            webView.observe(\.canGoForward, options: [.initial, .new]) { [weak self] webView, _ in
                let value = webView.canGoForward
                Task { @MainActor in if self?.canGoForward != value { self?.canGoForward = value } }
            },
        ]
    }

    func stop() { observations = [] }
}
