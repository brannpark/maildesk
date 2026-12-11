import AppKit
import WebKit

// Gmail's menu in the sidebar and the reading pane control (see GmailNav.swift).
extension WebSession {
    /// Shows a Gmail folder or label, e.g. "#sent" or "#label/Work".
    func openMailbox(_ hash: String) {
        webView.callAsyncJavaScript(
            "location.hash = hash", arguments: ["hash": hash], in: nil, in: .gmailNav, completionHandler: nil)
    }

    /// Opens Gmail's quick settings panel with its reading pane options in view (or, if Gmail's
    /// header isn't recognized, Inbox settings). Changing settings is left to the user.
    func showQuickSettings() {
        guard role == .main else { return }
        webView.callAsyncJavaScript(
            "if (window.__mailDeskNav) { await window.__mailDeskNav.showQuickSettings(); } else { location.hash = '#settings/inbox'; }",
            arguments: [:], in: nil, in: .gmailNav, completionHandler: nil)
        webView.window?.makeFirstResponder(webView)
    }

    enum ReadingPaneResult {
        case applied
        /// Gmail asked to reload: the account's "Show reading pane" setting is off, and a reload
        /// would still show no pane.
        case needsReadingPaneOn
        case failed(String)
    }

    /// Picks a layout in Gmail's quick settings panel (kept invisible); Gmail applies it at once.
    func setReadingPane(_ pane: ReadingPane) async -> ReadingPaneResult {
        guard role == .main else { return .failed("No Gmail page") }
        let previous = AppModel.shared.gmailNav.values[accountID]?.readingPane
        paneChangeUntil = Date().addingTimeInterval(6)
        paneChangePrompted = false
        defer { paneChangeUntil = nil }
        let result = try? await webView.callAsyncJavaScript(
            "return window.__mailDeskNav ? await window.__mailDeskNav.setReadingPane(mode) : 'Gmail is not loaded'",
            arguments: ["mode": pane.rawValue], in: nil, contentWorld: .gmailNav) as? String
        if result == "needs-pane" || paneChangePrompted {
            // Gmail now reports the new mode, but shows no pane until the setting is turned on.
            paneUntrusted = true
            AppModel.shared.updateGmailNav(for: accountID) { $0.readingPane = previous }
            return .needsReadingPaneOn
        }
        if result == "ok" { return .applied }
        return .failed(result ?? "Gmail didn't respond")
    }

    /// Opens Inbox settings at the reading pane row ("Show reading pane" gets the focus while off).
    func showReadingPaneSetting() {
        guard role == .main else { return }
        webView.callAsyncJavaScript(
            "if (window.__mailDeskNav) { await window.__mailDeskNav.showReadingPaneSetting(); } else { location.hash = '#settings/inbox'; }",
            arguments: [:], in: nil, in: .gmailNav, completionHandler: nil)
        webView.window?.makeFirstResponder(webView)
    }

    /// Goes to Gmail's settings, General tab, at "Desktop notifications", once the page is ready.
    func showNotificationSetting() {
        guard role == .main else { return }
        Task { @MainActor [weak self] in
            for _ in 0..<30 {
                guard let self else { return }
                let done = try? await webView.callAsyncJavaScript(
                    "if (!window.__mailDeskNav) return false; await window.__mailDeskNav.showNotificationSetting(); return true;",
                    arguments: [:], in: nil, contentWorld: .gmailNav)
                if (done as? Bool) == true {
                    webView.window?.makeFirstResponder(webView)
                    return
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Answers Gmail's reload prompt during a reading pane change (see `paneChangeUntil`).
    func answersPaneChangePrompt(_ frame: WKFrameInfo) -> Bool {
        guard frame.isMainFrame, let until = paneChangeUntil, Date() < until else { return false }
        paneChangePrompted = true
        return true
    }

    func setGmailMenuInSidebar(_ enabled: Bool) {
        guard role == .main else { return }
        webView.callAsyncJavaScript(
            "window.__mailDeskNav && window.__mailDeskNav.setEnabled(enabled)", arguments: ["enabled": enabled],
            in: nil, in: .gmailNav, completionHandler: nil)
    }

    func handleGmailNav(_ body: Any, from frame: WKFrameInfo, in source: WKWebView?) {
        // Popups share this configuration; only this session's own page describes its menu.
        guard source === webView, frame.isMainFrame, frame.securityOrigin.protocol == "https",
              frame.securityOrigin.host == "mail.google.com",
              let dict = body as? [String: Any], let type = dict["type"] as? String else { return }
        let wasInSettings = AppModel.shared.gmailNav.values[accountID]?.current.hasPrefix("#settings") == true
        defer {
            // Leaving Gmail's settings (usually Save Changes): its notification setting may have changed.
            if wasInSettings, AppModel.shared.gmailNav.values[accountID]?.current.hasPrefix("#settings") == false {
                AppModel.shared.notificationSetup.settingsLeft(accountID)
            }
        }
        AppModel.shared.updateGmailNav(for: accountID) { snapshot in
            switch type {
            case "status":
                switch dict["status"] as? String {
                case "active": snapshot.status = .active
                case "disabled": snapshot.status = .disabled
                case "unavailable": snapshot.status = .unavailable(dict["reason"] as? String ?? "")
                default: snapshot.status = .pending
                }
                // Keep the folders while Gmail re-renders (pending), so the sidebar doesn't jump.
                switch snapshot.status {
                case .unavailable, .disabled: snapshot.items = []
                case .pending, .active: break
                }
            case "tree":
                snapshot.items = (dict["items"] as? [[String: Any]] ?? []).prefix(500).compactMap { item in
                    guard let hash = item["hash"] as? String, let key = item["key"] as? String,
                          hash.hasPrefix("#"), key.hasPrefix("#") else { return nil }
                    return GmailNavSnapshot.Item(
                        hash: hash, key: key, name: item["name"] as? String ?? "",
                        count: (item["count"] as? NSNumber)?.intValue ?? 0)
                }
                if let current = dict["current"] as? String { snapshot.current = current }
                if let language = dict["lang"] as? String { snapshot.language = language }
            case "location":
                if let current = dict["current"] as? String { snapshot.current = current }
            case "pane":
                if !paneUntrusted, let pane = (dict["mode"] as? String).flatMap(ReadingPane.init) {
                    snapshot.readingPane = pane
                }
            default:
                break
            }
        }
    }
}
