import AppKit
import MailDeskData
import MailDeskDomain
import OSLog
import WebKit


/// Reads the account's "Desktop notifications" setting from Gmail's settings page.
///
/// The setting isn't anywhere else on the page, so the General tab is loaded in a hidden web view
/// with the account's store, the radio group read, and the view thrown away. Its radios are named
/// `sx_ten` in every language: "^u,^i" new mail, "^u,^i,^io_im" important mail, "" off.
@MainActor
public final class GmailSettingPage: GmailSettingReader {
    private static let world = WKContentWorld.world(name: "MailDeskSettingCheck")
    /// Only the outcome and what the page showed instead; nothing about the account.
    private static let log = Logger(subsystem: OSEventLog.subsystem, category: "notifications")

    private let stores: WebKitDataStores

    public init(stores: WebKitDataStores) {
        self.stores = stores
    }

    /// On (new or important mail), off, signed out (Gmail sent the page to Google's sign-in),
    /// or nil when it couldn't be read.
    public func notificationSetting(for id: UUID) async -> GmailNotificationSetting? {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = stores.store(for: id)
        // Gmail would otherwise play its sounds or start a chat from here.
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 900), configuration: configuration)
        webView.customUserAgent = ClientIdentity.userAgent
        webView.isInspectable = false
        webView.load(URLRequest(url: GmailLinks.generalSettings))
        defer { webView.stopLoading() }

        let probe = """
          if (location.protocol !== 'https:' || location.host !== 'mail.google.com') return 'away';
          const radios = [...document.querySelectorAll('input[type="radio"][name="sx_ten"]')];
          if (radios.length < 2 || !radios.some(r => r.value === '')) return 'waiting ' + location.hash + ' radios=' + radios.length;
          const checked = radios.find(r => r.checked);
          if (!checked) return 'waiting none checked';
          return checked.value === '' ? 'off' : 'on';
        """
        var last = "nothing"
        for second in 1...40 {
            try? await Task.sleep(for: .seconds(1))
            guard !webView.isLoading || webView.url?.host == "mail.google.com" else { continue }
            let answer = (try? await webView.callAsyncJavaScript(probe, arguments: [:], in: nil, contentWorld: Self.world)) as? String
            last = answer ?? "no answer"
            switch answer {
            case "on", "off":
                Self.log.info("Gmail desktop notifications \(answer ?? "", privacy: .public) after \(second) s")
                return answer == "on" ? .on : .off
            // Sent to Google's sign-in: the store isn't signed in.
            case "away" where !webView.isLoading && webView.url?.host == "accounts.google.com":
                Self.log.info("Gmail notification setting not read: signed out")
                return .signedOut
            case "away" where !webView.isLoading:
                Self.log.info("Gmail notification setting unreadable: left mail.google.com")
                return nil
            default: continue
            }
        }
        Self.log.info("Gmail notification setting unreadable: \(last, privacy: .public)")
        return nil
    }
}
