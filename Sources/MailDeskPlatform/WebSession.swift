import AppKit
import Combine
import MailDeskData
import MailDeskDomain
import OSLog
import WebKit

/// A WKWebView for one account, with its delegates.
///
/// - `main`: the account's Gmail page in the main window (the `GmailPage` the use cases see).
/// - `compose`: a New Message window.
/// - `popup`: a window Gmail opens itself (a printed or popped-out message, …).
/// - `signIn`: the Add Account window (see `WebPlatform.openSignIn`).
///
/// What the page reports goes to the coordinator; what it may load is `NavigationPolicy`'s call.
@MainActor
public final class WebSession: NSObject, GmailPage {
    public let accountID: UUID
    let role: PageRole
    public let webView: WKWebView
    /// The window a compose, popup or sign-in session owns.
    var window: NSWindow?
    /// The sign-in window, and popups opened from it, show the page's address.
    var showsAddressBar: Bool
    /// When a macOS notification's click was last handed to Gmail (`openedFromNotification`).
    var notificationClickedAt: Date?
    /// Back and forward for the toolbar. Gmail's views are hash changes, so each folder or
    /// message opened is an entry.
    public let history = PageHistory()
    /// A main page on its way to Gmail's inbox, covered meanwhile.
    public let loading: PageLoading

    let platform: WebPlatform
    private var observations: [NSKeyValueObservation] = []
    private var themeCheck: Task<Void, Never>?
    private var titleCheck: Task<Void, Never>?
    private let relay = ScriptRelay()
    /// Popups get WebKit's configuration from their opener and must leave its handlers alone.
    private let ownsConfiguration: Bool
    /// How long a main page takes to load: signposts for Instruments, lines for `log show`.
    private static let signposter = OSSignposter(subsystem: OSEventLog.subsystem, category: "performance")
    private static let timings = Logger(subsystem: OSEventLog.subsystem, category: "performance")
    private var loadStarted: (date: Date, signpost: OSSignpostIntervalState)?
    private var uncovered: AnyCancellable?
    /// What `load` was last asked for.
    private var requested: URL?

    init(accountID: UUID, role: PageRole, platform: WebPlatform, configuration: WKWebViewConfiguration? = nil) {
        self.accountID = accountID
        self.role = role
        self.platform = platform
        loading = PageLoading(clock: platform.clock)
        ownsConfiguration = configuration == nil
        showsAddressBar = role == .signIn
        let configuration =
            configuration
            ?? Self.configuration(
                store: platform.stores.store(for: accountID), role: role,
                gmailMenu: platform.preferences.gmailMenuInSidebar,
                memory: Scripts.pageMemoryLiteral(platform.elementMemory),
                buttons: Scripts.actionBarLiteral(platform.coordinator?.actionBarButtons.all ?? []))
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()

        if ownsConfiguration {
            relay.owner = self
            let scripts = configuration.userContentController
            scripts.add(relay, name: Scripts.notifyHandler)
            if role == .main { scripts.add(relay, contentWorld: .gmailNav, name: Scripts.gmailNavHandler) }
        }
        webView.customUserAgent = ClientIdentity.userAgent
        webView.isInspectable = false  // signed-in pages stay closed to Web Inspector
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = self
        webView.uiDelegate = self
        history.observe(webView)
        observe()
        uncovered = loading.$isLoading.dropFirst().removeDuplicates().filter { !$0 }.sink { [weak self] _ in
            self?.measure("uncovered", end: true)
        }
    }

    private static func configuration(
        store: WKWebsiteDataStore, role: PageRole,
        gmailMenu: Bool, memory: String, buttons: String
    ) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        let preferences = configuration.preferences
        preferences.javaScriptCanOpenWindowsAutomatically = true
        preferences.isElementFullscreenEnabled = true
        preferences.isFraudulentWebsiteWarningEnabled = true
        // Pages of accounts not on screen keep running for their unread counts, slowed down.
        preferences.inactiveSchedulingPolicy = .throttle

        let scripts = configuration.userContentController
        scripts.addUserScript(
            WKUserScript(
                source: Scripts.notificationShim, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if role == .main {
            scripts.addUserScript(
                WKUserScript(
                    source: Scripts.gmailNav(enabled: gmailMenu, memory: memory, buttons: buttons),
                    injectionTime: .atDocumentStart,
                    forMainFrameOnly: true, in: .gmailNav))
        }
        return configuration
    }

    // MARK: GmailPage

    public func load(_ url: URL) {
        requested = url
        if role == .main { startLoading() }
        webView.load(URLRequest(url: url))
    }

    public func reload() {
        if role == .main { startLoading() }
        // A first load that failed left nothing to reload: load what was asked for again.
        if webView.url == nil, let requested { webView.load(URLRequest(url: requested)) } else { webView.reload() }
    }

    private func startLoading() {
        loading.start()
        if let (_, signpost) = loadStarted { Self.signposter.endInterval("Gmail page", signpost) }
        loadStarted = (Date(), Self.signposter.beginInterval("Gmail page"))
    }

    /// Notes how long since the load started; `end` closes the measurement.
    func measure(_ event: String, end: Bool = false) {
        guard let (date, signpost) = loadStarted else { return }
        let seconds = Date().timeIntervalSince(date)
        Self.timings.info("Gmail page \(event, privacy: .public) after \(seconds, format: .fixed(precision: 2)) s")
        if end {
            Self.signposter.endInterval("Gmail page", signpost)
            loadStarted = nil
        } else {
            Self.signposter.emitEvent("Gmail page", "\(event, privacy: .public)")
        }
    }

    public func goBack() { webView.goBack() }
    public func goForward() { webView.goForward() }

    /// Stops the page and releases it; the session can't be used afterwards.
    public func tearDown() {
        loading.finish()
        uncovered = nil
        observations.removeAll()
        history.stop()
        themeCheck?.cancel()
        titleCheck?.cancel()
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
        observations.append(
            webView.observe(\.title, options: [.new]) { [weak self] webView, _ in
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
            if GmailTitleParser.parse(title)?.email != nil { loading.finish(after: PageLoading.afterTitle) }
            // Gmail changes the hash and the title one after the other; read both once settled.
            titleCheck?.cancel()
            titleCheck = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                guard let self, !Task.isCancelled else { return }
                platform.coordinator?.titleChanged(
                    GmailTitleParser.parse(webView.title ?? title),
                    view: webView.url?.fragment(percentEncoded: false) ?? "", for: accountID)
            }
        case .compose, .popup:
            if !title.isEmpty { window?.title = title }
        case .signIn:
            break
        }
    }

    // MARK: Theme

    /// Gmail's theme; nil while loading and on any page but Gmail (sign-in pages follow the
    /// system themselves, and following them back would loop).
    private var gmailAppearance: Appearance? {
        guard !webView.isLoading, LinkPolicy.isGmail(webView.url),
            let color = webView.underPageBackgroundColor.usingColorSpace(.sRGB)
        else { return nil }
        return Appearance.of(
            red: color.redComponent, green: color.greenComponent,
            blue: color.blueComponent, alpha: color.alphaComponent)
    }

    /// While Gmail loads, WebKit briefly reports a default background; a colour counts only
    /// once loading is done and it has held for half a second.
    private func scheduleThemeCheck() {
        themeCheck?.cancel()
        themeCheck = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self, let appearance = gmailAppearance else { return }
            platform.coordinator?.appearanceChanged(appearance, for: accountID)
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

    /// Whether a message comes from Gmail's own top-level page.
    static func isGmailMainFrame(_ frame: WKFrameInfo) -> Bool {
        frame.isMainFrame && frame.securityOrigin.protocol == "https" && frame.securityOrigin.host == "mail.google.com"
    }

    /// Only Gmail's own top-level page may raise notifications.
    private func handleNotification(_ body: Any, from frame: WKFrameInfo) {
        guard Self.isGmailMainFrame(frame), let note = GmailNotificationMessage.parse(body) else { return }
        platform.coordinator?.gmailNotification(title: note.title, body: note.body, note: note.note, for: accountID)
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
public final class PageHistory: ObservableObject {
    @Published public private(set) var canGoBack = false
    @Published public private(set) var canGoForward = false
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
