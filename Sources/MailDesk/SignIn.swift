import AppKit
import SecurityInterface
import WebKit

// MARK: - Add Account window

/// Signing in to a new account happens in its own window, with an address bar, instead of in
/// the main window: the user can see which site is asking for the password. The account is
/// created only once Google hands over to Gmail; closing the window discards its data store.
@MainActor
enum SignInWindow {
    private static var current: (session: WebSession, token: NSObjectProtocol)?

    static func open() {
        if let window = current?.session.window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let session = WebSession(accountID: UUID(), role: .signIn)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Add Account"
        window.isReleasedWhenClosed = false
        window.contentView = AddressBarContainer(webView: session.webView)
        window.setFrameAutosaveName("SignInWindow")
        session.window = window
        let token = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { _ in
            MainActor.assumeIsolated { finish(signedIn: false) }
        }
        current = (session, token)
        session.load(GmailLinks.inbox)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Google signed in and is opening Gmail: the store becomes a new account.
    static func complete(_ session: WebSession) {
        guard current?.session === session else { return }
        finish(signedIn: true)
    }

    private static func finish(signedIn: Bool) {
        guard let (session, token) = current else { return }
        current = nil
        NotificationCenter.default.removeObserver(token)
        let window = session.window
        session.window = nil
        session.tearDown()
        window?.close()
        if signedIn {
            AppModel.shared.addSignedInAccount(session.accountID)
        } else {
            AppModel.shared.discardSignIn(session.accountID)
        }
    }
}

// MARK: - Read-only address bar

/// A web view under an address bar that can be read and copied but not edited, so the page's
/// real host is always visible (against look-alike sign-in pages). The host is emphasised, the
/// query is left out (sign-in URLs carry long tokens), and the lock opens the certificate.
final class AddressBarContainer: NSView {
    let webView: WKWebView
    private let bar = BarBackground()
    private let lockButton = NSButton()
    private let label = NSTextField(labelWithString: "")
    private var observations: [NSKeyValueObservation] = []

    init(webView: WKWebView) {
        self.webView = webView
        super.init(frame: .zero)

        lockButton.isBordered = false
        lockButton.imagePosition = .imageOnly
        lockButton.target = self
        lockButton.action = #selector(showCertificate)
        lockButton.setButtonType(.momentaryChange)

        label.isSelectable = true
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        for view in [bar, lockButton, label, webView] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        addSubview(bar)
        bar.addSubview(lockButton)
        bar.addSubview(label)
        addSubview(webView)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            bar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            bar.heightAnchor.constraint(equalToConstant: 28),
            lockButton.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 8),
            lockButton.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: lockButton.trailingAnchor, constant: 6),
            label.trailingAnchor.constraint(lessThanOrEqualTo: bar.trailingAnchor, constant: -10),
            label.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            webView.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 8),
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        let changed: (WKWebView, Any) -> Void = { [weak self] _, _ in
            Task { @MainActor in self?.update() }
        }
        observations = [
            webView.observe(\.url, options: [.new], changeHandler: changed),
            webView.observe(\.hasOnlySecureContent, options: [.new], changeHandler: changed),
            webView.observe(\.serverTrust, options: [.new], changeHandler: changed),
        ]
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Secure only when the page itself and everything it loaded came over verified HTTPS.
    private var isSecure: Bool {
        webView.url?.scheme == "https" && webView.hasOnlySecureContent && webView.serverTrust != nil
    }

    private func update() {
        guard let url = webView.url, let host = url.host, LinkPolicy.isWeb(url) else {
            label.stringValue = ""
            lockButton.image = nil
            return
        }
        let size = NSFont.systemFontSize
        let text = NSMutableAttributedString()
        if !isSecure {
            text.append(NSAttributedString(string: "Not Secure  ", attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: .semibold),
                .foregroundColor: NSColor.systemRed,
            ]))
        }
        text.append(NSAttributedString(string: host, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
        ]))
        if url.path.count > 1 {
            text.append(NSAttributedString(string: url.path, attributes: [
                .font: NSFont.systemFont(ofSize: size),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]))
        }
        label.attributedStringValue = text
        label.toolTip = url.absoluteString

        let symbol = isSecure ? "lock.fill" : "exclamationmark.triangle.fill"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: isSecure ? "Secure" : "Not Secure")
        lockButton.image = image?.withSymbolConfiguration(
            .init(pointSize: 11, weight: .semibold)
                .applying(.init(paletteColors: [isSecure ? .secondaryLabelColor : .systemRed])))
        lockButton.toolTip = webView.serverTrust == nil ? nil : "Show Certificate"
        lockButton.isEnabled = webView.serverTrust != nil
    }

    @objc private func showCertificate() {
        guard let trust = webView.serverTrust, let window else { return }
        let host = webView.url?.host ?? ""
        SFCertificateTrustPanel.shared().beginSheet(
            for: window, modalDelegate: nil, didEnd: nil, contextInfo: nil,
            trust: trust, message: "The certificate for \(host)")
    }
}

/// The rounded field behind the address; its colour follows light and dark.
private final class BarBackground: NSView {
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.cornerRadius = 8
        layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
    }
}
