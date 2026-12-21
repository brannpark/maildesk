import AppKit
import MailDeskDomain
import WebKit

// MARK: - Navigation

extension WebSession: WKNavigationDelegate {
    public func webView(
        _ webView: WKWebView,
        decidePolicyFor action: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        let request = NavigationRequest(
            url: action.request.url, role: role, isDownload: action.shouldPerformDownload,
            isLinkClick: action.navigationType == .linkActivated,
            isMainFrame: action.targetFrame?.isMainFrame ?? true,
            popupHidden: role == .popup && window?.isVisible == false)
        let decision = await NavigationPolicy.decide(request) { [weak self] in
            guard let self, let coordinator = platform.coordinator else { return false }
            return await coordinator.isSignedIn(accountID)
        }
        return carryOut(decision)
    }

    /// Does what the decision asks besides allowing or cancelling the navigation.
    func carryOut(_ decision: NavigationDecision) -> WKNavigationActionPolicy {
        let coordinator = platform.coordinator
        switch decision {
        case .allow:
            return .allow
        case .cancel:
            return .cancel
        case .download:
            return .download
        case .compose(let url):
            coordinator?.compose(mailto: url)
        case .openInOtherApp(let url):
            coordinator?.openInOtherApp(url)
        case .openInBrowser(let url, let closeWindow):
            coordinator?.openInBrowser(url)
            if closeWindow { window?.close() }
        case .completeSignIn:
            // Sign-in ends when Google hands over to Gmail. The main window then loads Gmail
            // with this store, so the sign-in window doesn't load it as well.
            platform.signInCompleted(self)
        case .addAccount:
            coordinator?.addAccount()
        case .refuseAccountSwitch(let reloadInbox):
            coordinator?.refuseAccountSwitch(reloadInboxOf: reloadInbox ? accountID : nil)
        }
        return .cancel
    }

    public func webView(
        _ webView: WKWebView,
        decidePolicyFor response: WKNavigationResponse
    ) async -> WKNavigationResponsePolicy {
        if !response.canShowMIMEType { return .download }
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")
        if disposition?.lowercased().hasPrefix("attachment") == true { return .download }
        return .allow
    }

    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        revealPopupWindow()
        // Somewhere other than Gmail (Google's sign-in when signed out): nothing to wait for.
        if role == .main, !LinkPolicy.isGmail(webView.url) { loading.finish() }
        if role == .main { platform.coordinator?.pageArrived(for: accountID) }
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loading.finish()
        reportFailure(error)
    }

    public func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        loading.finish()
        reportFailure(error)
    }

    /// Without a connection the window shows why instead of a blank page.
    private func reportFailure(_ error: Error) {
        guard role == .main else { return }
        let error = error as NSError
        platform.coordinator?.pageFailed(
            for: accountID, offline: NetworkFailure.isOffline(domain: error.domain, code: error.code))
    }

    public func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = platform.downloads
    }

    public func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload)
    {
        download.delegate = platform.downloads
    }

    /// The page's process ended (memory pressure, a crash): bring it back.
    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        reload()
    }
}

// MARK: - Windows, file picker and JavaScript dialogs

extension WebSession: WKUIDelegate {
    public func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if openedFromNotification(action.request.url) { return DiscardedPopup.make(configuration) }
        switch NavigationPolicy.newWindow(for: action.request.url) {
        case .accountSwitch(let url):
            Task { [weak self] in
                guard let self else { return }
                let decision = await NavigationPolicy.accountSwitch(url, role: role) { [weak self] in
                    guard let self, let coordinator = platform.coordinator else { return false }
                    return await coordinator.isSignedIn(accountID)
                }
                if let decision { _ = carryOut(decision) }
            }
            return nil
        case .openInBrowser(let url):
            platform.coordinator?.openInBrowser(url)
            return nil
        case .popup:
            // Gmail often opens about:blank and only then sets the address, so the window
            // stays hidden until it commits a page (revealPopupWindow).
            let popup = WebSession(accountID: accountID, role: .popup, platform: platform, configuration: configuration)
            popup.showsAddressBar = showsAddressBar
            platform.adopt(popup, title: "MailDesk", addressBar: showsAddressBar, show: false)
            return popup.webView
        }
    }

    public func webViewDidClose(_ webView: WKWebView) {
        if role != .main { window?.close() }
    }

    public func webView(
        _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo
    ) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        let response =
            if let window = webView.window {
                await panel.beginSheetModal(for: window)
            } else {
                panel.runModal()
            }
        return response == .OK ? panel.urls : nil
    }

    public func webView(
        _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
    }

    public func webView(
        _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo
    ) async -> Bool {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }
}

/// A window Gmail asked for that isn't shown: refused (nil), Gmail tells the user to turn off
/// their popup blocker. It gets a web view that loads nothing, out of any window, let go of
/// after a few seconds.
@MainActor
private final class DiscardedPopup: NSObject, WKNavigationDelegate {
    private static var kept: [WKWebView] = []
    private static let refuse = DiscardedPopup()

    static func make(_ configuration: WKWebViewConfiguration) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = refuse
        kept.append(webView)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            kept.removeAll { $0 === webView }
        }
        return webView
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        .cancel
    }
}
