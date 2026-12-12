import AppKit
import MailDeskDomain
import WebKit

/// The use cases' web pages and windows, made with WebKit and AppKit: the main window's Gmail
/// pages, New Message and popup windows (each keeping its session until it closes), and the
/// Add Account window.
@MainActor
public final class WebPlatform: GmailPageFactory, AppWindows {
    /// Set once the coordinator exists (it needs this factory first). Pages report to it.
    public weak var coordinator: AppCoordinator?

    let stores: WebKitDataStores
    let preferences: Preferences
    let clock: MailDeskDomain.Clock
    /// What Gmail's page elements looked like when last found (see `Scripts.pageLocator`).
    let elementMemory: PageElementMemory
    /// How the page locator fared, for when Gmail changes its markup.
    let pageLog: EventLog
    /// Actions that didn't work and what the locator last found, for a problem report.
    let problems: ProblemsInteractor
    let downloads = Downloads()

    private var open: [ObjectIdentifier: (session: WebSession, observer: NSObjectProtocol)] = [:]
    private var signIn: (session: WebSession, token: NSObjectProtocol)?

    public init(
        stores: WebKitDataStores, preferences: Preferences, clock: MailDeskDomain.Clock,
        elementMemory: PageElementMemory, pageLog: EventLog, problems: ProblemsInteractor
    ) {
        self.stores = stores
        self.preferences = preferences
        self.clock = clock
        self.elementMemory = elementMemory
        self.pageLog = pageLog
        self.problems = problems
    }

    // MARK: GmailPageFactory

    public func makePage(for accountID: UUID) -> GmailPage {
        WebSession(accountID: accountID, role: .main, platform: self)
    }

    // MARK: AppWindows

    public func openCompose(_ url: URL, accountID: UUID) {
        let session = WebSession(accountID: accountID, role: .compose, platform: self)
        adopt(session, title: String(localized: "New Message"), addressBar: false, show: true)
        session.load(url)
    }

    public func bringMainWindowToFront() {
        NSApp.activate()
        MainWindow.current?.makeKeyAndOrderFront(nil)
    }

    /// Lets the next rendering of the window fade in, so a theme change doesn't snap.
    /// (`NSWindow.appearance` has no effect on the SwiftUI window; the view sets the scheme.)
    public func prepareAppearanceFade() {
        guard let window = MainWindow.current, window.isVisible,
            let layer = window.contentView?.superview?.layer ?? window.contentView?.layer
        else { return }
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.45
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(fade, forKey: "theme")
    }

    /// Signing in to a new account happens in its own window, with an address bar, instead of
    /// in the main window: the user can see which site is asking for the password. The account
    /// is created only once Google hands over to Gmail; closing the window discards its store.
    public func openSignIn() {
        if let window = signIn?.session.window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let session = WebSession(accountID: UUID(), role: .signIn, platform: self)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.title = String(localized: "Add Account")
        window.isReleasedWhenClosed = false
        window.contentView = AddressBarContainer(webView: session.webView)
        window.setFrameAutosaveName("SignInWindow")
        session.window = window
        let token = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.finishSignIn(signedIn: false) }
        }
        signIn = (session, token)
        session.load(GmailLinks.inbox)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// Google signed in and is opening Gmail: the store becomes a new account.
    func signInCompleted(_ session: WebSession) {
        guard signIn?.session === session else { return }
        finishSignIn(signedIn: true)
    }

    private func finishSignIn(signedIn: Bool) {
        guard let (session, token) = signIn else { return }
        signIn = nil
        NotificationCenter.default.removeObserver(token)
        let window = session.window
        session.window = nil
        session.tearDown()
        window?.close()
        if signedIn {
            coordinator?.signInCompleted(session.accountID)
        } else {
            coordinator?.signInDiscarded(session.accountID)
        }
    }

    // MARK: Windows for compose and popups

    /// Gives the session a window and keeps both until it closes.
    func adopt(_ session: WebSession, title: String, addressBar: Bool, show: Bool) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentView = addressBar ? AddressBarContainer(webView: session.webView) : session.webView
        window.setFrameAutosaveName("MessageWindow")
        session.window = window

        let key = ObjectIdentifier(window)
        let observer = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.release(key) }
        }
        open[key] = (session, observer)

        if show {
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
        }
    }

    private func release(_ key: ObjectIdentifier) {
        guard let entry = open.removeValue(forKey: key) else { return }
        NotificationCenter.default.removeObserver(entry.observer)
        entry.session.window = nil  // already closing
        entry.session.tearDown()
    }
}

/// The SwiftUI `Window` with id "main".
@MainActor
public enum MainWindow {
    public static var current: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.contains("main") == true }
    }
}
