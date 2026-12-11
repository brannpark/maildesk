import AppKit

/// Windows besides the main one: New Message and popups Gmail opens. Each owns its web session,
/// which lives until the window closes.
@MainActor
enum AuxWindows {
    private static var open: [ObjectIdentifier: (session: WebSession, observer: NSObjectProtocol)] = [:]

    static func openCompose(_ url: URL, accountID: UUID) {
        let session = WebSession(accountID: accountID, role: .compose)
        adopt(session, title: "New Message", addressBar: false, show: true)
        session.load(url)
    }

    /// Gives the session a window and keeps both until it closes.
    static func adopt(_ session: WebSession, title: String, addressBar: Bool, show: Bool) {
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
        ) { _ in
            MainActor.assumeIsolated { release(key) }
        }
        open[key] = (session, observer)

        if show {
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
        }
    }

    private static func release(_ key: ObjectIdentifier) {
        guard let entry = open.removeValue(forKey: key) else { return }
        NotificationCenter.default.removeObserver(entry.observer)
        entry.session.window = nil // already closing
        entry.session.tearDown()
    }
}
