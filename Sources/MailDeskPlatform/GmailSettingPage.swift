import AppKit
import MailDeskData
import MailDeskDomain
import OSLog
import WebKit

/// Reads the account's "Desktop notifications" setting from Gmail's settings page.
///
/// The setting isn't anywhere else on the page, so the General tab is loaded in a hidden web view
/// with the account's store, the radio group found by `Scripts.pageLocator` and read, and the view
/// thrown away. Gmail names the radios `sx_ten` in every language ("^u,^i" new mail,
/// "^u,^i,^io_im" important mail, "" off); the locator also knows them by their values, their
/// row's label and the remembered fingerprint, should that name change.
@MainActor
public final class GmailSettingPage: GmailSettingReader {
    private static let world = WKContentWorld.world(name: "MailDeskSettingCheck")
    /// Only the outcome and what the page showed instead; nothing about the account.
    private static let log = Logger(subsystem: OSEventLog.subsystem, category: "notifications")

    private let stores: WebKitDataStores
    private let memory: PageElementMemory
    private let pageLog: EventLog

    public init(stores: WebKitDataStores, memory: PageElementMemory, pageLog log: EventLog) {
        self.stores = stores
        self.memory = memory
        self.pageLog = log
    }

    /// The probe run each second: where the page is, and the setting once the radios are there.
    static let probe =
        Scripts.pageLocator + #"""
              if (location.protocol !== 'https:' || location.host !== 'mail.google.com') return { state: 'away' };
              const result = MailDeskLocator.notificationOptions(document, remembered, true);
              const group = result.found;
              if (!group || !group.state) {
                return { state: 'waiting', outcome: group ? 'unreadable' : result.outcome, via: result.via.join(', ') };
              }
              return { state: group.state, fingerprint: MailDeskLocator.fingerprint(group.radios[0]), via: result.via.join(', ') };
            """#

    /// The hidden page only reads a radio: pictures, sounds, videos and fonts aren't fetched.
    /// Compiled once (WebKit keeps it on disk); nil if WebKit refused it, then nothing is blocked.
    private static var lightRules: WKContentRuleList??
    private static let lightRulesSource = #"""
          [{"trigger": {"url-filter": ".*", "resource-type": ["image", "media", "font"]}, "action": {"type": "block"}}]
        """#

    private static func loadLightRules() async -> WKContentRuleList? {
        if let rules = lightRules { return rules }
        let rules = try? await WKContentRuleListStore.default()?.compileContentRuleList(
            forIdentifier: "MailDeskSettingCheckLight", encodedContentRuleList: lightRulesSource)
        lightRules = .some(rules)
        return rules
    }

    /// On (new or important mail), off, signed out (Gmail sent the page to Google's sign-in),
    /// or nil when it couldn't be read.
    public func notificationSetting(for id: UUID) async -> GmailNotificationSetting? {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = stores.store(for: id)
        // Gmail would otherwise play its sounds or start a chat from here.
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        if let rules = await Self.loadLightRules() { configuration.userContentController.add(rules) }
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 900), configuration: configuration)
        webView.customUserAgent = ClientIdentity.userAgent
        webView.isInspectable = false
        webView.load(URLRequest(url: GmailLinks.generalSettings))
        defer { webView.stopLoading() }

        let remembered: Any = memory.fingerprints()[.notificationOptions].map(FingerprintCoding.dictionary) ?? NSNull()
        var last = "nothing"
        for second in 1...40 {
            try? await Task.sleep(for: .seconds(1))
            guard !webView.isLoading || webView.url?.host == "mail.google.com" else { continue }
            let answer =
                (try? await webView.callAsyncJavaScript(
                    Self.probe, arguments: ["remembered": remembered], in: nil, contentWorld: Self.world))
                as? [String: Any]
            let state = answer?["state"] as? String
            last =
                state.map { "\($0) \(answer?["outcome"] as? String ?? "") \(answer?["via"] as? String ?? "")" }
                ?? "no answer"
            switch state {
            case "on", "off":
                Self.log.info("Gmail desktop notifications \(state ?? "", privacy: .public) after \(second) s")
                if let print = FingerprintCoding.fingerprint(answer?["fingerprint"]) {
                    memory.remember(print, for: .notificationOptions)
                }
                pageLog.note("notificationOptions: read by \(answer?["via"] as? String ?? "")")
                return state == "on" ? .on : .off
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
        pageLog.note("notificationOptions: unreadable (\(last))")
        return nil
    }
}
