import AppKit
import MailDeskData
import MailDeskDomain
import WebKit
import os

// Gmail's menu in the sidebar and the reading pane control (see GmailNav.swift).
extension WebSession {
    /// Shows a Gmail location, e.g. "#sent", "#settings/general" or a conversation.
    public func openMailbox(_ hash: String) {
        webView.callAsyncJavaScript(
            "location.hash = hash", arguments: ["hash": hash], in: nil, in: .gmailNav, completionHandler: nil)
    }

    /// A folder of the sidebar: opened by Gmail's own menu link (Gmail ignores the address for
    /// some, see `openFolder` in the script), and the keyboard goes to its list.
    public func openFolder(_ hash: String) {
        guard role == .main else { return }
        webView.window?.makeFirstResponder(webView)
        webView.callAsyncJavaScript(
            "if (window.__mailDeskNav) { await window.__mailDeskNav.openFolder(hash, true); } else { location.hash = hash; }",
            arguments: ["hash": hash], in: nil, in: .gmailNav, completionHandler: nil)
    }

    /// Opens Gmail's quick settings panel with its reading pane options in view (or, if Gmail's
    /// header isn't recognized, Inbox settings). Changing settings is left to the user.
    public func showQuickSettings() {
        guard role == .main else { return }
        webView.callAsyncJavaScript(
            "if (window.__mailDeskNav) { await window.__mailDeskNav.showQuickSettings(); } else { location.hash = '#settings/inbox'; }",
            arguments: [:], in: nil, in: .gmailNav, completionHandler: nil)
        webView.window?.makeFirstResponder(webView)
    }

    /// Opens Gmail's quick settings panel where the user sees it and picks the layout there.
    /// Returns nil when it worked, otherwise why not.
    public func setReadingPane(_ pane: ReadingPane) async -> String? {
        guard role == .main else { return "No Gmail page" }
        let result =
            try? await webView.callAsyncJavaScript(
                "return window.__mailDeskNav ? await window.__mailDeskNav.setReadingPane(mode) : 'Gmail is not loaded'",
                arguments: ["mode": pane.rawValue], in: nil, contentWorld: .gmailNav) as? String
        return result == "ok" ? nil : (result ?? "Gmail didn't respond")
    }

    /// Presses Gmail's older-mail or newer-mail button, as the list's own buttons do.
    public func turnPage(older: Bool) {
        guard role == .main else { return }
        webView.callAsyncJavaScript(
            "window.__mailDeskNav && await window.__mailDeskNav.turnPage(older)", arguments: ["older": older],
            in: nil, in: .gmailNav, completionHandler: nil)
    }

    /// ⌘F: the keyboard goes to the page (it may be in the sidebar), into Gmail's search field.
    public func focusSearch() {
        guard role == .main else { return }
        webView.window?.makeFirstResponder(webView)
        webView.callAsyncJavaScript(
            "window.__mailDeskNav && window.__mailDeskNav.focusSearch()", arguments: [:],
            in: nil, in: .gmailNav, completionHandler: nil)
    }

    /// ⌘L: the keyboard goes to the page, on the list's conversation selected before, else its first.
    public func focusMailList() {
        guard role == .main else { return }
        webView.window?.makeFirstResponder(webView)
        webView.callAsyncJavaScript(
            "window.__mailDeskNav && window.__mailDeskNav.focusMailList(true)", arguments: [:],
            in: nil, in: .gmailNav, completionHandler: nil)
    }

    /// Mail's ⇧⌘U: Gmail's "Mark as read" or "Mark as unread", whichever it offers.
    public func toggleRead() {
        guard role == .main else { return }
        webView.callAsyncJavaScript(
            "window.__mailDeskNav && window.__mailDeskNav.toggleRead()", arguments: [:],
            in: nil, in: .gmailNav, completionHandler: nil)
    }

    /// Hands a click on a macOS notification back to the Gmail notification it showed (see
    /// `Scripts.notificationShim`); Gmail then opens the mail.
    /// What took the click and where the page went 1.5 s later (a conversation or not, no
    /// names) go to the log, to tell why a click didn't open the mail.
    public func clickNotification(_ note: String) {
        guard role == .main else { return }
        notificationClickedAt = Date()
        let before = webView.url?.fragment ?? ""
        webView.callAsyncJavaScript(
            "return window.__mailDeskNotifications ? window.__mailDeskNotifications.click(id) : 'noShim'",
            arguments: ["id": note], in: nil, in: .page
        ) { [weak self] result in
            let taken = (try? result.get()) as? String ?? "failed"
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                guard let self else { return }
                let after = self.webView.url?.fragment ?? ""
                let went =
                    after == before ? "stayed" : Self.isConversation(after) ? "conversation" : "elsewhere"
                Self.notificationLog.info(
                    "Gmail notification \(note, privacy: .public): \(taken, privacy: .public), page \(went, privacy: .public)"
                )
            }
        }
    }

    /// Gmail opens a notification's conversation as a popout window while its page was out of
    /// sight (`Scripts.notificationShim`); the main page is on screen by then, so within a few
    /// seconds of a click handed over it opens that conversation itself, in the inbox. Gmail's
    /// own "open in a new window" still opens one.
    func openedFromNotification(_ url: URL?) -> Bool {
        guard role == .main, let clicked = notificationClickedAt, Date().timeIntervalSince(clicked) < 5,
            let url, let conversation = GmailLinks.conversation(popout: url)
        else { return false }
        notificationClickedAt = nil
        openMailbox(conversation)
        Self.notificationLog.info("Gmail's popout for a notification opened in the page instead")
        return true
    }

    /// A conversation's address ends in its id (`#inbox/FMfcgz…`), a long run of letters and digits.
    private static func isConversation(_ fragment: String) -> Bool {
        guard let last = fragment.split(separator: "/").last, fragment.contains("/") else { return false }
        return last.count >= 16 && last.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    private static let notificationLog = Logger(subsystem: OSEventLog.subsystem, category: "notifications")

    /// Goes to Gmail's settings, General tab, at "Desktop notifications", once the page is ready.
    public func showNotificationSetting() {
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

    public func setGmailMenuInSidebar(_ enabled: Bool) {
        guard role == .main else { return }
        webView.callAsyncJavaScript(
            "window.__mailDeskNav && window.__mailDeskNav.setEnabled(enabled)", arguments: ["enabled": enabled],
            in: nil, in: .gmailNav, completionHandler: nil)
    }

    func handleGmailNav(_ body: Any, from frame: WKFrameInfo, in source: WKWebView?) {
        // Popups share this configuration; only this session's own page describes its menu.
        guard source === webView, Self.isGmailMainFrame(frame) else { return }
        if let found = PageElementMessage.parse(body) {
            switch found {
            case .learned(let element, let fingerprint):
                platform.elementMemory.remember(fingerprint, for: element)
            case .located(let element, let outcome, let signals):
                platform.problems.located(element, outcome: outcome.rawValue, signals: signals)
            case .failed(let action, let reason):
                platform.problems.actionFailed(action, reason: reason)
            case .done(let action, let backward):
                if let event = TutorialEvent(done: action, backward: backward) {
                    platform.coordinator?.tutorial.handle(event)
                }
                return
            }
            platform.pageLog.note(found.logLine)
            return
        }
        if let press = ActionBarPress.parse(body) {
            platform.coordinator?.actionBarButtons.pressed(press.id, conversations: press.conversations, for: accountID)
            return
        }
        guard let message = GmailMenuMessage.parse(body) else { return }
        if case .drawn = message {
            measure("mail list drawn")
            takeKeyboardWhenFree()
            loading.finish(after: PageLoading.afterListDrawn)
            return
        }
        if case .status(let status) = message {
            // The probe has seen the mail list (or given up on the layout). A second more lets
            // Gmail finish drawing it. "disabled" comes at document start, so it says nothing.
            if status.pageIsDrawn { loading.finish(after: PageLoading.afterDrawn) }
        }
        if case .menu(let items, _, _) = message { measure("menu with \(items.count) items") }
        platform.coordinator?.menuChanged(for: accountID) { message.apply(to: &$0) }
    }
}

extension WebSession {
    /// The page has drawn its mail list, its first conversation focused (the script): the
    /// keyboard comes to the page too, as after a folder opened from the sidebar, unless it
    /// is somewhere the user put it (the sidebar after ⌘1–9, a field).
    private static let keyboardLog = Logger(subsystem: OSEventLog.subsystem, category: "pages")

    func takeKeyboardWhenFree() {
        guard role == .main, let window = webView.window else { return }
        let responder = window.firstResponder
        let free = responder == nil || responder === window || (responder as? NSView)?.isDescendant(of: webView) == true
        let holder = responder.map { String(describing: type(of: $0)) } ?? "nothing"
        Self.keyboardLog.info("Mail list drawn: keyboard \(free ? "taken" : "left with \(holder)", privacy: .public)")
        if free { window.makeFirstResponder(webView) }
    }
}
