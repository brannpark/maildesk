import Foundation
import Testing
import WebKit

@testable import MailDeskPlatform

/// A made-up page in a WKWebView, at a mail.google.com address (nothing is fetched: the HTML is
/// given), for running the page scripts against.
@MainActor
final class TestPage {
    let webView: WKWebView
    let messages = MessageRecorder()
    static let world = WKContentWorld.world(name: "MailDeskTests")

    /// - Parameter userScript: run at document start in the menu script's world, as the app does.
    init(_ body: String, width: CGFloat = 1280, height: CGFloat = 800, userScript: String? = nil) async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(messages, contentWorld: .gmailNav, name: Scripts.gmailNavHandler)
        if let userScript {
            configuration.userContentController.addUserScript(
                WKUserScript(
                    source: userScript, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .gmailNav))
        }
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: height), configuration: configuration)
        let html = """
            <!doctype html><html lang="en"><head><meta charset="utf-8">
            <style>body { margin: 0; font: 14px sans-serif; } a, [role=button] { display: block; }</style>
            </head><body>\(body)</body></html>
            """
        webView.loadHTMLString(html, baseURL: URL(string: "https://mail.google.com/mail/u/0/")!)
        for _ in 0..<100 where webView.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        _ = try await run("return document.readyState")
    }

    /// Runs `body` as an async function after the locator's source, in a world of its own.
    @discardableResult
    func run(_ body: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        try await webView.callAsyncJavaScript(
            Scripts.pageLocator + "\nconst L = MailDeskLocator;\n" + body,
            arguments: arguments, in: nil, contentWorld: Self.world)
    }

    /// The id of the element a locator call found, or its outcome when it found none
    /// ("none" or "ambiguous"). `call` is an expression on `L` giving a pick result.
    func found(_ call: String, element: String = "r.found", _ arguments: [String: Any] = [:]) async throws -> String {
        let value = try await run(
            """
            const r = \(call);
            return r.found ? (\(element)).id || '(no id)' : r.outcome;
            """, arguments)
        return value as? String ?? "(nothing)"
    }

    /// Waits until `test` holds, for up to `seconds`.
    func wait(_ seconds: Double = 5, until test: () async throws -> Bool) async throws -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if try await test() { return true }
            try await Task.sleep(for: .milliseconds(100))
        }
        return try await test()
    }
}

/// What the page scripts post to the app.
final class MessageRecorder: NSObject, WKScriptMessageHandler {
    private(set) var bodies: [[String: Any]] = []

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let body = message.body as? [String: Any] { bodies.append(body) }
    }

    func of(type: String) -> [[String: Any]] { bodies.filter { $0["type"] as? String == type } }
}

// MARK: Made-up Gmail parts

/// Gmail's header: menu button, logo, search, Support, Settings, apps and account buttons.
/// Each part can be changed the way a Gmail update might change it.
struct Header {
    var menuButton =
        #"<div role="button" id="menu" data-ogmb aria-expanded="true" aria-label="Main menu" class="gb_Ic" style="width:48px;height:48px"></div>"#
    var support =
        #"<a role="button" id="support" aria-label="Support" aria-haspopup="true" aria-controls="sup" class="zo" style="width:40px;height:40px"></a>"#
    var settings =
        #"<a role="button" id="gear" aria-label="Settings" data-tooltip="Settings" aria-haspopup="true" class="FH" style="width:40px;height:40px"></a>"#
    var extra = ""

    var html: String {
        """
        <header role="banner" style="display:flex;align-items:center;height:64px;gap:8px">
          \(menuButton)
          <a id="logo" href="#inbox" style="width:109px;height:40px">Mail</a>
          <form role="search" style="flex:1;display:flex">
            <input aria-label="Search mail" style="flex:1">
            <button id="searchOptions" aria-label="Advanced search options" aria-haspopup="true" style="width:40px;height:40px"></button>
          </form>
          \(support)
          \(settings)
          \(extra)
          <a role="button" id="apps" aria-label="Google apps" aria-haspopup="true" href="https://www.google.com/intl/en/about/products" style="width:40px;height:40px"></a>
          <a role="button" id="account" aria-label="Google Account: Me (me@example.com)" href="https://accounts.google.com/SignOutOptions" style="width:40px;height:40px"></a>
        </header>
        """
    }
}

/// Gmail's quick settings panel with its reading pane radios.
struct QuickSettings {
    var heading = "Reading pane"
    var labels = ["No split", "Right of inbox", "Below inbox"]
    var modes: [String?] = ["nosplit", "vertical", "horizontal"]
    var checked = 0
    var name = "rp"
    var style = "position:absolute;right:0;top:64px;width:300px"
    var extra = ""

    var html: String {
        let radios = zip(labels, modes).enumerated().map { index, pair in
            let mode = pair.1.map { #" data-reading-pane-mode="\#($0)""# } ?? ""
            return
                #"<label style="display:block"><input type="radio" id="pane\#(index)" name="\#(name)"\#(mode)\#(index == checked ? " checked" : "")>\#(pair.0)</label>"#
        }.joined()
        return #"<div role="menu" style="\#(style)"><div>\#(heading)</div>\#(radios)\#(extra)</div>"#
    }
}

/// Gmail's General settings with the "Desktop notifications" row among others.
struct NotificationSettings {
    var rowLabel = "Desktop notifications:"
    var name = "sx_ten"
    var values = ["^u,^i", "^u,^i,^io_im", ""]
    var labels = ["New mail notifications on", "Important mail notifications on", "Mail notifications off"]
    var checked: Int? = 2
    var style = ""

    var html: String {
        let radios = zip(values, labels).enumerated().map { index, pair in
            #"<input type="radio" id="n\#(index)" name="\#(name)" value="\#(pair.0)"\#(index == checked ? " checked" : "")><label for="n\#(index)">\#(pair.1)</label><br>"#
        }.joined()
        return #"""
            <div role="main" style="\#(style)"><table>
              <tr><td>Language:</td><td><select><option>English</option></select></td></tr>
              <tr><td>Keyboard shortcuts:</td><td>
                <input type="radio" id="k0" name="bx_hs" value="0"><label for="k0">Keyboard shortcuts off</label>
                <input type="radio" id="k1" name="bx_hs" value="1" checked><label for="k1">Keyboard shortcuts on</label></td></tr>
              <tr><td>\#(rowLabel)</td><td>\#(radios)</td></tr>
              <tr><td>Conversation view:</td><td>
                <input type="radio" id="c0" name="bx_vmb" value="0" checked><label for="c0">Conversation view on</label>
                <input type="radio" id="c1" name="bx_vmb" value="1"><label for="c1">Conversation view off</label></td></tr>
            </table></div>
            """#
    }
}

// MARK: One focused page at a time

/// Pages that press keys or move the keyboard run one at a time, also across suites: run
/// beside each other (seen only in the full run, each passing alone) a page lost its focused
/// row or its messages between two key presses, as if focus moved to another test's page.
struct OneFocusedPageAtATime: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    func provideScope(
        for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void
    ) async throws {
        // The suite's own scope holds no page; its tests take the turn one by one.
        guard testCase != nil else { return try await function() }
        await FocusTurn.shared.take()
        do {
            try await function()
        } catch {
            await FocusTurn.shared.give()
            throw error
        }
        await FocusTurn.shared.give()
    }
}

extension Trait where Self == OneFocusedPageAtATime {
    static var oneFocusedPageAtATime: Self { Self() }
}

/// A turn handed from test to test, in order of asking.
private actor FocusTurn {
    static let shared = FocusTurn()
    private var taken = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func take() async {
        if !taken {
            taken = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    func give() {
        if waiting.isEmpty { taken = false } else { waiting.removeFirst().resume() }
    }
}
