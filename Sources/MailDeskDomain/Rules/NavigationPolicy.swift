import Foundation

/// What a web page is for.
public enum PageRole: Sendable {
    /// The account's Gmail page in the main window.
    case main
    /// A New Message window.
    case compose
    /// A window Gmail opens itself (a printed or popped-out message, …).
    case popup
    /// The Add Account window.
    case signIn
}

/// A navigation the page is about to make, as far as the decision needs it.
public struct NavigationRequest: Sendable {
    public var url: URL?
    public var role: PageRole
    /// WebKit already decided it is a download (an attachment link with `download`).
    public var isDownload: Bool
    /// The user clicked a link (not a redirect, script or form post).
    public var isLinkClick: Bool
    /// The page itself, not a frame inside it.
    public var isMainFrame: Bool
    /// A popup's window is still hidden: it hasn't shown a page yet.
    public var popupHidden: Bool

    public init(
        url: URL?, role: PageRole, isDownload: Bool = false, isLinkClick: Bool = false,
        isMainFrame: Bool = true, popupHidden: Bool = false
    ) {
        self.url = url
        self.role = role
        self.isDownload = isDownload
        self.isLinkClick = isLinkClick
        self.isMainFrame = isMainFrame
        self.popupHidden = popupHidden
    }
}

public enum NavigationDecision: Equatable, Sendable {
    case allow
    case cancel
    case download
    /// Cancel and open a New Message from this mailto: link.
    case compose(URL)
    /// Cancel and hand the link (tel:, facetime:, …) to the app that opens it.
    case openInOtherApp(URL)
    /// Cancel and open in the browser; a popup that was only a link closes.
    case openInBrowser(URL, closeWindow: Bool)
    /// Cancel: sign-in is done and the account can be added.
    case completeSignIn
    /// Cancel and open Add Account (Google's "Add another account").
    case addAccount
    /// Cancel a switch to a second account in the same store; explain why, and a main page
    /// goes back to its own inbox.
    case refuseAccountSwitch(reloadInbox: Bool)
}

/// What a page may load. Every sidebar entry keeps exactly one Google account in its own store,
/// so a sign-out never reaches the others.
public enum NavigationPolicy {
    /// - Parameter isSignedIn: whether the page's store holds a Google sign-in; asked only when
    ///   the decision depends on it (reading cookies isn't free).
    public static func decide(
        _ request: NavigationRequest,
        isSignedIn: () async -> Bool
    ) async -> NavigationDecision {
        guard let url = request.url else { return .allow }
        if request.isDownload { return .download }

        switch url.scheme?.lowercased() {
        case "mailto":
            return .compose(url)
        case "http", "https":
            break
        case "about", "blob", "data":
            return .allow
        case "file", nil:
            return .cancel
        default:
            // tel:, facetime: and the like open their app, but only from a click, so a message
            // can't launch anything by itself.
            return request.isLinkClick ? .openInOtherApp(url) : .cancel
        }

        // Frames inside the page load what they like; the rules below are for the page itself.
        guard request.isMainFrame else { return .allow }

        // Sign-in ends when Google hands over to Gmail. The main window then loads Gmail with
        // this store, so the sign-in window doesn't load it as well.
        if request.role == .signIn, LinkPolicy.isGmail(url), await isSignedIn() {
            return .completeSignIn
        }

        if let decision = await accountSwitch(url, role: request.role, isSignedIn: isSignedIn) {
            return decision
        }

        // A popup whose first real page is outside Google was just a link.
        if request.role == .popup, request.popupHidden, !LinkPolicy.staysInApp(url) {
            return .openInBrowser(LinkPolicy.outsideTarget(for: url), closeWindow: true)
        }
        // Clicked links leave for the browser. Redirects and form posts stay, since sign-in
        // and company SSO run through other sites.
        if request.isLinkClick, !LinkPolicy.staysInApp(url) {
            return .openInBrowser(LinkPolicy.outsideTarget(for: url), closeWindow: false)
        }
        return .allow
    }

    /// Google's account chooser inside one entry. nil when the URL isn't one of its actions.
    public static func accountSwitch(
        _ url: URL, role: PageRole,
        isSignedIn: () async -> Bool
    ) async -> NavigationDecision? {
        switch LinkPolicy.accountSwitch(for: url) {
        case nil:
            return nil
        case .addAnother:
            // With nobody signed in yet, Google uses this same page for the first sign-in.
            return await isSignedIn() ? .addAccount : nil
        case .switchToOther:
            return .refuseAccountSwitch(reloadInbox: role == .main)
        }
    }

    /// What a page's request for a new window (target=_blank, window.open) gets.
    public enum NewWindow: Equatable, Sendable {
        /// Google's account chooser: decide with `accountSwitch` instead.
        case accountSwitch(URL)
        case openInBrowser(URL)
        /// A popup window, hidden until it shows a page (Gmail often opens about:blank first).
        case popup
    }

    public static func newWindow(for url: URL?) -> NewWindow {
        guard let url else { return .popup }
        if LinkPolicy.accountSwitch(for: url) != nil { return .accountSwitch(url) }
        if LinkPolicy.isWeb(url), !LinkPolicy.staysInApp(url) {
            return .openInBrowser(LinkPolicy.outsideTarget(for: url))
        }
        return .popup
    }
}
