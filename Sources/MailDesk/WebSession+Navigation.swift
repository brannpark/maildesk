import AppKit
import WebKit

// MARK: - One Google account per sidebar entry

extension WebSession {
    /// Every entry keeps exactly one Google account in its own store, so a sign-out never
    /// reaches the others. Google's "Add another account" opens Add Account instead, and a
    /// switch to a second account in the same store is refused.
    /// Returns true when the navigation was taken care of here.
    func handleAccountSwitch(_ url: URL) async -> Bool {
        switch LinkPolicy.accountSwitch(for: url) {
        case nil:
            return false
        case .addAnother:
            // With nobody signed in yet, Google uses this same page for the first sign-in.
            guard await AppModel.shared.isSignedIn(accountID) else { return false }
            AppModel.shared.addAccount()
            return true
        case .switchToOther:
            if role == .main { load(GmailLinks.inbox) }
            AppModel.shared.explainOneAccountPerTab()
            return true
        }
    }
}

// MARK: - Navigation

extension WebSession: WKNavigationDelegate {
    func webView(_ webView: WKWebView,
                 decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .allow }
        if action.shouldPerformDownload { return .download }

        switch url.scheme?.lowercased() {
        case "mailto":
            AppModel.shared.compose(mailto: url)
            return .cancel
        case "http", "https":
            break
        case "about", "blob", "data":
            return .allow
        case "file", nil:
            return .cancel
        default:
            // tel:, facetime: and the like open their app, but only from a click, so a message
            // can't launch anything by itself.
            if action.navigationType == .linkActivated { NSWorkspace.shared.open(url) }
            return .cancel
        }

        // Frames inside the page load what they like; the rules below are for the page itself.
        guard action.targetFrame?.isMainFrame ?? true else { return .allow }

        // Sign-in ends when Google hands over to Gmail. The main window then loads Gmail with
        // this store, so the sign-in window doesn't load it as well.
        if role == .signIn, url.host()?.lowercased() == "mail.google.com",
           await AppModel.shared.isSignedIn(accountID) {
            SignInWindow.complete(self)
            return .cancel
        }

        if await handleAccountSwitch(url) { return .cancel }

        // A popup whose first real page is outside Google was just a link.
        if role == .popup, window?.isVisible == false, !LinkPolicy.staysInApp(url) {
            LinkPolicy.openOutside(url)
            window?.close()
            return .cancel
        }
        // Clicked links leave for the browser. Redirects and form posts stay, since sign-in
        // and company SSO run through other sites.
        if action.navigationType == .linkActivated, !LinkPolicy.staysInApp(url) {
            LinkPolicy.openOutside(url)
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if !response.canShowMIMEType { return .download }
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")
        if disposition?.lowercased().hasPrefix("attachment") == true { return .download }
        return .allow
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        revealPopupWindow()
        // Somewhere other than Gmail (Google's sign-in when signed out): nothing to wait for.
        if role == .main, webView.url?.host()?.lowercased() != "mail.google.com" { loading.finish() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loading.finish()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        loading.finish()
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = Downloads.shared
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = Downloads.shared
    }

    /// The page's process ended (memory pressure, a crash): bring it back.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        reload()
    }
}

// MARK: - Windows, file picker and JavaScript dialogs

extension WebSession: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if LinkPolicy.accountSwitch(for: url) != nil {
                Task { _ = await handleAccountSwitch(url) }
                return nil
            }
            if LinkPolicy.isWeb(url), !LinkPolicy.staysInApp(url) {
                LinkPolicy.openOutside(url)
                return nil
            }
        }
        // Gmail often opens about:blank and only then sets the address, so the window stays
        // hidden until it commits a page (revealPopupWindow).
        let popup = WebSession(accountID: accountID, role: .popup, configuration: configuration)
        popup.showsAddressBar = showsAddressBar
        AuxWindows.adopt(popup, title: "MailDesk", addressBar: showsAddressBar, show: false)
        return popup.webView
    }

    func webViewDidClose(_ webView: WKWebView) {
        if role != .main { window?.close() }
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        let response = if let window = webView.window {
            await panel.beginSheetModal(for: window)
        } else {
            panel.runModal()
        }
        return response == .OK ? panel.urls : nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async -> Bool {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
