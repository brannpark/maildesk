import Foundation
import Testing

@testable import MailDeskDomain

private func url(_ string: String) -> URL { URL(string: string)! }

struct LinkPolicyTests {
    @Test(
        arguments: [
            ("https://accounts.google.com/AddSession", LinkPolicy.AccountSwitch.addAnother),
            ("https://ACCOUNTS.GOOGLE.COM/v3/signin/addsession?continue=x", .addAnother),
            ("https://accounts.google.com/AccountChooser/ADDSESSION", .addAnother),
            ("https://mail.google.com/mail/u/1", .switchToOther),
            ("https://mail.google.com/mail/u/1/", .switchToOther),
            ("https://Mail.Google.com/mail/u/12/#inbox", .switchToOther),
            ("http://mail.google.com/mail/u/9/x/y", .switchToOther),
        ] as [(String, LinkPolicy.AccountSwitch)])
    func accountSwitches(link: String, expected: LinkPolicy.AccountSwitch) {
        #expect(LinkPolicy.accountSwitch(for: url(link)) == expected)
    }

    @Test(arguments: [
        "https://mail.google.com/mail/u/0/", "https://mail.google.com/mail/u/0/#inbox",
        "https://mail.google.com/mail/u/01/", "https://mail.google.com/mail/u/1x",
        "https://mail.google.com/mail/u/", "https://mail.google.com/mail/u/-1",
        "https://mail.google.com.evil.com/mail/u/1", "https://evil.com/mail/u/1",
        "https://accounts.google.com.evil.com/AddSession", "https://evil.com/AddSession",
        "https://accounts.google.com/signin?continue=AddSession",
        "https://mail.google.com/AddSession", "about:blank", "mailto:a@b.com",
        "https://mail.google.com@evil.com/mail/u/1",
    ])
    func notAccountSwitches(link: String) {
        #expect(LinkPolicy.accountSwitch(for: url(link)) == nil)
    }

    @Test(arguments: [
        ("https://x.com", true), ("HTTP://x.com", true), ("Https://x.com", true),
        ("ftp://x.com", false), ("file:///etc/passwd", false), ("mailto:a@b.com", false),
        ("javascript:alert(1)", false), ("about:blank", false), ("httpsx://x.com", false),
    ])
    func isWeb(link: String, expected: Bool) {
        #expect(LinkPolicy.isWeb(url(link)) == expected)
    }

    @Test(arguments: [
        "https://mail.google.com/mail/u/0/", "https://MAIL.GOOGLE.COM/", "https://accounts.google.com/x",
        "https://accounts.youtube.com/", "https://myaccount.google.com/", "https://ogs.google.com/",
        "https://contacts.google.com/", "https://ssl.gstatic.com/x.png", "https://lh3.googleusercontent.com/a",
        "https://google.com/accounts/x", "https://www.google.com/a/example.com/ServiceLogin",
        "https://www.google.com/signin", "about:blank", "https:///nohost",
    ])
    func appPagesStay(link: String) {
        #expect(LinkPolicy.staysInApp(url(link)))
    }

    @Test(arguments: [
        "https://example.com/", "https://mail.google.com.evil.com/", "https://evilmail.google.com.co/",
        "https://notgoogle.com/accounts", "https://gstatic.com/", "https://evilgstatic.com/",
        "https://googleusercontent.com.evil.com/", "https://www.google.com/", "https://google.com/search?q=x",
        "https://www.google.com/url?q=https://x.com", "https://drive.google.com/", "https://google.com/a",
        "https://mail.google.com@evil.com/", "https://evil.com/#@mail.google.com", "https://mail.google.com./",
        "http://www.google.com.evil.com/accounts",
    ])
    func otherPagesLeave(link: String) {
        #expect(!LinkPolicy.staysInApp(url(link)))
    }

    @Test(arguments: [
        ("https://www.google.com/url?q=https://example.com/a?b%3Dc", "https://example.com/a?b=c"),
        ("https://google.com/url?sa=t&url=http://example.com/", "http://example.com/"),
        ("https://www.GOOGLE.com/url?q=https://example.com/", "https://example.com/"),
    ])
    func wrappedLinksAreUnwrapped(link: String, expected: String) {
        #expect(LinkPolicy.outsideTarget(for: url(link)) == url(expected))
    }

    @Test(arguments: [
        "https://www.google.com/url?q=javascript:alert(1)", "https://www.google.com/url?q=file:///etc/passwd",
        "https://www.google.com/url?q=", "https://www.google.com/url", "https://www.google.com/url?x=https://a.com",
        "https://www.google.com/url?q=https://", "https://www.google.com/url?q=not%20a%20url",
        "https://google.com.evil.com/url?q=https://a.com", "https://notgoogle.com/url?q=https://a.com",
        "https://www.google.com/url2?q=https://a.com", "https://example.com/", "mailto:a@b.com",
        "https://www.google.com/url?q=mailto:a@b.com",
    ])
    func otherLinksAreOpenedAsTheyAre(link: String) {
        #expect(LinkPolicy.outsideTarget(for: url(link)) == url(link))
    }

    @Test func isGmail() {
        #expect(LinkPolicy.isGmail(url("https://mail.google.com/mail/u/0/")))
        #expect(LinkPolicy.isGmail(url("https://MAIL.google.COM/")))
        #expect(!LinkPolicy.isGmail(url("https://mail.google.com.evil.com/")))
        #expect(!LinkPolicy.isGmail(url("https://accounts.google.com/")))
        #expect(!LinkPolicy.isGmail(url("about:blank")))
        #expect(!LinkPolicy.isGmail(nil))
    }
}

struct GmailLinksTests {
    @Test func aFeedEntryGivesItsConversationInHex() {
        #expect(
            GmailLinks.conversation(feedEntryID: "tag:gmail.google.com,2004:1884467202336874988")
                == "#inbox/1a26f8efaa29e1ec")
        #expect(
            GmailLinks.conversation(feedEntryID: "tag:gmail.google.com,2004:18446744073709551615")
                == "#inbox/ffffffffffffffff")
    }

    @Test(arguments: [
        "", "1", "tag:gmail.google.com,2004:", "tag:gmail.google.com,2004:0", "tag:gmail.google.com,2004:-5",
        "tag:gmail.google.com,2004:12a", "tag:gmail.google.com,2004: 12", "tag:gmail.google.com,2004:١٢",
        "tag:gmail.google.com,2004:18446744073709551616", "tag:evil.example,2004:12",
        "xtag:gmail.google.com,2004:12", "tag:gmail.google.com,2004:12/../settings",
    ])
    func anythingElseGivesNone(_ id: String) {
        #expect(GmailLinks.conversation(feedEntryID: id) == nil)
    }

    @Test func onlyItsOwnHashesAreConversations() {
        #expect(GmailLinks.isConversation("#inbox/1a26f8efaa29e1ec"))
        #expect(GmailLinks.isConversation("#inbox/f"))
        for hash in [
            "", "#inbox/", "#inbox/1A26", "#inbox/1a26f8efaa29e1ec0", "#settings/general", "#inbox/12/../x",
            "#all/12",
            "all/12", "#inbox/12 ",
        ] {
            #expect(!GmailLinks.isConversation(hash), "\(hash)")
        }
    }

    @Test(arguments: [
        "https://mail.google.com/mail/u/0/popout?ver=1a2b&search=inbox&th=#thread-f:1884468911284055748&cvid=1",
        "https://mail.google.com/mail/u/0/popout?search=inbox&th=%23thread-f%3A1884468911284055748&cvid=1",
        "https://MAIL.google.com/mail/u/0/popout?th=#thread-f:1884468911284055748",
        "https://mail.google.com/mail/popout?th=thread-f%3A1884468911284055748",
    ])
    func gmailsPopoutGivesItsConversation(_ link: String) {
        #expect(GmailLinks.conversation(popout: URL(string: link)!) == "#inbox/1a26fa7d8f5a6ec4")
    }

    @Test(arguments: [
        "http://mail.google.com/mail/u/0/popout?th=#thread-f:12",
        "https://mail.google.com.evil.example/mail/u/0/popout?th=#thread-f:12",
        "https://evil.example/mail/u/0/popout?th=#thread-f:12",
        "https://mail.google.com/mail/u/0/?th=#thread-f:12",
        "https://mail.google.com/other/popout?th=#thread-f:12",
        "https://mail.google.com/mail/u/0/popout?th=#thread-a:r123",
        "https://mail.google.com/mail/u/0/popout?th=#thread-f:12a",
        "https://mail.google.com/mail/u/0/popout?th=#thread-f:",
        "https://mail.google.com/mail/u/0/popout",
        "https://mail.google.com/mail/u/0/popout?th=#inbox",
    ])
    func otherAddressesGiveNone(_ link: String) {
        #expect(GmailLinks.conversation(popout: URL(string: link)!) == nil)
    }

    @Test func theInboxOpensAtAHash() {
        #expect(GmailLinks.inbox(at: "#inbox/1a2").absoluteString == "https://mail.google.com/mail/u/0/#inbox/1a2")
        #expect(GmailLinks.inbox(at: "") == GmailLinks.inbox)
        #expect(GmailLinks.inbox(at: "all/1a2") == GmailLinks.inbox)
        #expect(GmailLinks.inbox(at: "#a b").absoluteString == "https://mail.google.com/mail/u/0/#a%20b")
    }

    private func query(_ link: URL) -> [String: String] {
        let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
    }

    private let base = ["view": "cm", "fs": "1", "tf": "1"]

    @Test func fixedAddresses() {
        #expect(GmailLinks.inbox.absoluteString == "https://mail.google.com/mail/u/0/")
        #expect(GmailLinks.generalSettings.fragment == "settings/general")
        #expect(LinkPolicy.isGmail(GmailLinks.generalSettings))
    }

    @Test func emptyCompose() {
        let link = GmailLinks.compose()
        #expect(link.host() == "mail.google.com")
        #expect(link.path() == "/mail/u/0/")
        #expect(query(link) == base)
    }

    @Test(arguments: ["https://example.com/?to=a@b.com", "tel:123", "MAILTOX:a@b.com", "about:blank"])
    func nonMailtoGivesAnEmptyMessage(link: String) {
        #expect(query(GmailLinks.compose(from: url(link))) == base)
    }

    @Test func mailtoFieldsMapOntoGmail() {
        let link = GmailLinks.compose(
            from: url(
                "MAILTO:a@b.com?Subject=Hi%20there&CC=c@d.com&bcc=e@f.com&body=Line%0Atwo&to=g@h.com&foo=bar"))
        var expected = base
        expected["to"] = "a@b.com,g@h.com"
        expected["su"] = "Hi there"
        expected["cc"] = "c@d.com"
        expected["bcc"] = "e@f.com"
        expected["body"] = "Line\ntwo"
        #expect(query(link) == expected)
    }

    @Test func mailtoCannotOverrideGmailsParameters() {
        let link = GmailLinks.compose(from: url("mailto:a@b.com?view=xx&fs=0&tf=0&su=evil&to=&cc=%20"))
        var expected = base
        expected["to"] = "a@b.com"
        #expect(query(link) == expected)
        let items = URLComponents(url: link, resolvingAgainstBaseURL: false)!.queryItems!
        #expect(items.filter { $0.name == "view" }.count == 1)
    }

    @Test func blankMailtoGivesAnEmptyMessage() {
        #expect(query(GmailLinks.compose(from: url("mailto:"))) == base)
        #expect(query(GmailLinks.compose(from: url("mailto:%20%20?subject=%20&body="))) == base)
        #expect(query(GmailLinks.compose(from: url("mailto:?subject"))) == base)
    }

    @Test func specialCharactersSurvive() {
        let link = GmailLinks.compose(from: url("mailto:me+tag@b.com?body=1+1%3D2%20%26%20x%23y&subject=a%2Bb"))
        let fields = query(link)
        #expect(fields["to"] == "me+tag@b.com")
        #expect(fields["body"] == "1+1=2 & x#y")
        #expect(fields["su"] == "a+b")
        // Gmail reads a bare "+" as a space.
        #expect(!(link.query(percentEncoded: true) ?? "").contains("+"))
        #expect(link.fragment == nil)
    }
}

struct NavigationPolicyTests {
    private final class Asked: @unchecked Sendable {
        var count = 0
    }

    private func decide(_ request: NavigationRequest, signedIn: Bool = true) async -> (NavigationDecision, Int) {
        let asked = Asked()
        let decision = await NavigationPolicy.decide(request) {
            asked.count += 1
            return signedIn
        }
        return (decision, asked.count)
    }

    private static let roles: [PageRole] = [.main, .compose, .popup, .signIn]

    @Test(arguments: roles)
    func noURLIsAllowed(role: PageRole) async {
        #expect(await decide(NavigationRequest(url: nil, role: role, isDownload: true)) == (.allow, 0))
    }

    @Test func downloadsWin() async {
        let request = NavigationRequest(url: url("https://evil.com/x.exe"), role: .main, isDownload: true)
        #expect(await decide(request) == (.download, 0))
    }

    @Test(arguments: ["mailto:a@b.com", "MAILTO:a@b.com?subject=x", "Mailto:"])
    func mailtoComposes(link: String) async {
        for click in [true, false] {
            let request = NavigationRequest(url: url(link), role: .main, isLinkClick: click)
            #expect(await decide(request) == (.compose(url(link)), 0))
        }
    }

    @Test(arguments: ["about:blank", "ABOUT:srcdoc", "blob:https://mail.google.com/123", "data:text/html,hi"])
    func localSchemesAreAllowed(link: String) async {
        #expect(await decide(NavigationRequest(url: url(link), role: .popup, isLinkClick: true)) == (.allow, 0))
    }

    @Test(arguments: ["file:///etc/passwd", "FILE:///Users/x", "relative/path", "//host/path"])
    func filesAndSchemelessAreCancelled(link: String) async {
        let request = NavigationRequest(url: url(link), role: .main, isLinkClick: true)
        #expect(await decide(request) == (.cancel, 0))
    }

    @Test(arguments: ["tel:+123", "facetime:me@x.com", "x-apple.systempreferences:x", "zoommtg://x"])
    func otherSchemesOpenOnlyFromAClick(link: String) async {
        #expect(
            await decide(NavigationRequest(url: url(link), role: .main, isLinkClick: true))
                == (.openInOtherApp(url(link)), 0))
        #expect(await decide(NavigationRequest(url: url(link), role: .main, isLinkClick: false)) == (.cancel, 0))
    }

    @Test func framesLoadWhatTheyLike() async {
        let request = NavigationRequest(
            url: url("https://evil.com/"), role: .main, isLinkClick: true, isMainFrame: false)
        #expect(await decide(request) == (.allow, 0))
        let switching = NavigationRequest(
            url: url("https://mail.google.com/mail/u/1/"), role: .main, isMainFrame: false)
        #expect(await decide(switching) == (.allow, 0))
    }

    @Test func signInEndsAtGmailWhenSignedIn() async {
        let request = NavigationRequest(url: url("https://MAIL.google.com/mail/u/0/"), role: .signIn)
        #expect(await decide(request, signedIn: true) == (.completeSignIn, 1))
        #expect(await decide(request, signedIn: false) == (.allow, 1))
    }

    @Test(arguments: [PageRole.main, .compose, .popup])
    func gmailElsewhereIsNotASignIn(role: PageRole) async {
        let request = NavigationRequest(url: url("https://mail.google.com/mail/u/0/"), role: role)
        #expect(await decide(request) == (.allow, 0))
    }

    @Test func lookAlikeGmailDoesNotCompleteSignIn() async {
        let request = NavigationRequest(url: url("https://mail.google.com.evil.com/"), role: .signIn)
        #expect(await decide(request) == (.allow, 0))
        let click = NavigationRequest(url: url("https://mail.google.com.evil.com/"), role: .signIn, isLinkClick: true)
        #expect(
            await decide(click) == (.openInBrowser(url("https://mail.google.com.evil.com/"), closeWindow: false), 0))
    }

    @Test func addAnotherAccountOpensAddAccountWhenSignedIn() async {
        let request = NavigationRequest(
            url: url("https://accounts.google.com/AddSession"), role: .main, isLinkClick: true)
        #expect(await decide(request, signedIn: true) == (.addAccount, 1))
        // Nobody signed in yet: Google uses the page for the first sign-in.
        #expect(await decide(request, signedIn: false) == (.allow, 1))
    }

    @Test(arguments: [(PageRole.main, true), (.compose, false), (.popup, false), (.signIn, false)])
    func switchToAnotherAccountIsRefused(role: PageRole, reload: Bool) async {
        let request = NavigationRequest(url: url("https://mail.google.com/mail/u/2/#inbox"), role: role)
        let (decision, asked) = await decide(request, signedIn: false)
        if role == .signIn {
            // The sign-in window asks once for the Gmail hand-over first.
            #expect(asked == 1)
        } else {
            #expect(asked == 0)
        }
        #expect(decision == .refuseAccountSwitch(reloadInbox: reload))
    }

    @Test func hiddenPopupToOutsideWasJustALink() async {
        let link = "https://www.google.com/url?q=https://example.com/"
        let request = NavigationRequest(url: url(link), role: .popup, popupHidden: true)
        #expect(await decide(request) == (.openInBrowser(url("https://example.com/"), closeWindow: true), 0))
    }

    @Test func shownPopupOrGooglePopupStays() async {
        #expect(await decide(NavigationRequest(url: url("https://example.com/"), role: .popup)) == (.allow, 0))
        #expect(
            await decide(
                NavigationRequest(
                    url: url("https://mail.google.com/mail/u/0/?view=pt"), role: .popup,
                    popupHidden: true)) == (.allow, 0))
    }

    @Test(arguments: [PageRole.main, .compose, .signIn, .popup])
    func clickedOutsideLinksGoToTheBrowser(role: PageRole) async {
        let request = NavigationRequest(url: url("HTTPS://Example.com/x"), role: role, isLinkClick: true)
        #expect(await decide(request) == (.openInBrowser(url("HTTPS://Example.com/x"), closeWindow: false), 0))
    }

    @Test func redirectsAndPostsStay() async {
        let request = NavigationRequest(url: url("https://sso.example.com/login"), role: .signIn)
        #expect(await decide(request) == (.allow, 0))
    }

    @Test func clickedGoogleLinksStay() async {
        let request = NavigationRequest(url: url("https://accounts.google.com/x"), role: .main, isLinkClick: true)
        #expect(await decide(request) == (.allow, 0))
    }

    @Test func newWindows() {
        #expect(NavigationPolicy.newWindow(for: nil) == .popup)
        #expect(NavigationPolicy.newWindow(for: url("about:blank")) == .popup)
        #expect(NavigationPolicy.newWindow(for: url("https://mail.google.com/mail/u/0/?view=pt")) == .popup)
        #expect(
            NavigationPolicy.newWindow(for: url("https://mail.google.com/mail/u/3/"))
                == .accountSwitch(url("https://mail.google.com/mail/u/3/")))
        #expect(
            NavigationPolicy.newWindow(for: url("https://accounts.google.com/AddSession"))
                == .accountSwitch(url("https://accounts.google.com/AddSession")))
        #expect(
            NavigationPolicy.newWindow(for: url("https://google.com/url?q=https://a.com/"))
                == .openInBrowser(url("https://a.com/")))
        #expect(
            NavigationPolicy.newWindow(for: url("https://mail.google.com.evil.com/"))
                == .openInBrowser(url("https://mail.google.com.evil.com/")))
        // Not a web address: a popup, where navigation decides (mailto composes, file: is cancelled).
        #expect(NavigationPolicy.newWindow(for: url("file:///etc/passwd")) == .popup)
    }

    @Test func requestDefaults() {
        let request = NavigationRequest(url: nil, role: .main)
        #expect(!request.isDownload && !request.isLinkClick && request.isMainFrame && !request.popupHidden)
    }
}
