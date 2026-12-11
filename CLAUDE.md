# CLAUDE.md

Guidance for Claude Code when working in this repository.

## Project overview

MailDesk ("MailDesk for Gmail") is an unofficial macOS app around the real Gmail website. Every
account in its sidebar keeps its own isolated web session. On top of Gmail it adds a Mail-style
sidebar (accounts, plus Gmail's folders and labels moved out of the page), unread counts in the
sidebar and Dock, macOS notifications, a reading pane control, `mailto:` handling, attachment
downloads and a sign-in window with a read-only address bar.

It is not affiliated with Google. Don't use Gmail's logo or make the app look like a Google
product; "Gmail" appears only as a description ("for Gmail").

License: MIT with the Commons Clause (anyone may use, change and share it, also at work, but not
sell it). That makes it source available, not open source: don't call it open source in the
README, the project page (`docs/`) or anywhere else.

Stack: Swift 5.10 language mode, SwiftUI + AppKit, WebKit (`WKWebView`), macOS 26+, Apple silicon only.

## Build and run

```sh
./build-app.sh            # release build → build/MailDesk.app
./Scripts/make-dmg.sh     # packs that build into MailDesk.dmg (for releases; not needed to install)
./Scripts/demo-app.sh     # opens that build as "MailDesk Demo" (own bundle id and container) for screenshots
swiftc -O -o build/capture-window Scripts/capture-window.swift   # screenshots of one window, no cursor
./install.sh              # builds, quits the running app, replaces /Applications/MailDesk.app, reopens it
./install.sh --user       # same, into ~/Applications (--skip-build installs the existing build)
open build/MailDesk.app
swift build               # compile check only
```

Screenshots for the README and the project page live in `docs/images/` (WebP, 2200 px wide) and
show made-up accounts only: take them with the demo copy, then edit names, addresses and avatars
in. Stills only: plain screen recordings were tried and dropped (blurry text, hover changes
without a visible cursor).

- `swift build` alone does **not** give a working app: notifications, `mailto:` and the sandbox
  need the signed bundle `build-app.sh` assembles (Resources/Info.plist, AppIcon.icns, ad-hoc
  signature with Resources/MailDesk.entitlements).
- macOS 26 and arm64 only. `Package.swift` (string form `.macOS("26.0")`, so tools 5.10 and the
  Swift 5 language mode stay), `LSMinimumSystemVersion`, README and `build-app.sh` must agree.
- No Xcode project and no test target. Verify by building and running the app.
- Bundle id `io.github.brannpark.MailDesk`; UserDefaults and website data live in its sandbox
  container (`~/Library/Containers/io.github.brannpark.MailDesk`).
- App icon: `swift Scripts/make-icon.swift` (from the repo root) draws the icon set and writes
  `Resources/AppIcon.icns`.

## Release

`.github/workflows/release.yml` runs on tags `v*` and fails unless the tag is `v` +
`CFBundleShortVersionString` from Resources/Info.plist. Bump that (and `CFBundleVersion`) first.
It builds, makes the dmg, checks signature, architecture and dmg, then runs
`gh release create` with `MailDesk.dmg` (the only download). Run by hand (`workflow_dispatch`) it
only builds and checks, and attaches the dmg to the run. README links
`releases/latest/download/MailDesk.dmg`, so keep that file name.

The dmg (`Scripts/make-dmg.sh`, layout in `Scripts/dmg-settings.py`) is made by dmgbuild, pinned,
in a venv under build/: its window layout lives in the image's .DS_Store, and making that
through Finder (AppleScript) is unreliable on CI. The background is a plain colour: macOS 26's
Finder showed no background picture from it.

Builds are ad-hoc signed, not notarized (the README explains the first-launch warning).

## Architecture (`Sources/MailDesk/`)

- **`MailDeskApp.swift`**: the `@main` app with one `Window` (id `main`) and `Settings`.
  `AppDelegate` takes `mailto:` Apple Events, starts `Notifier` and `AppModel`, and maps a mouse's
  back/forward buttons over the page to `goBack`/`goForward` (WKWebView ignores them).
  `MenuCommands`: ⌘N, ⇧⌘N, ⌘R, ⌘[ ⌘], ⇧⌘I, ⌃Tab/⌃⇧Tab, ⌘1–9 (sidebar order). `SettingsView` uses `Prefs`.
- **`Account.swift`**: `Account` (id, optional `customName`, detected `email`) and `AccountStorage`
  (JSON in UserDefaults). The account id also names its `WKWebsiteDataStore`: that is the isolation.
- **`AppModel.swift`**: `@MainActor` singleton owning accounts, pages, counts and theme.
  - Memory: only the `livePages = 3` most recently selected accounts keep a `WebSession` (a Gmail
    page costs 0.5–1.5 GB); others are torn down and checked every 60 s through `UnreadFeed`.
  - Unread counts come from Gmail's page title (`GmailTitle`), which also fills `Account.email`.
    `UnreadCounts`, `WindowTheme` and `GmailNavStore` are separate observable objects so frequent
    page updates don't re-render the window or rebuild menus.
  - New-mail notifications: an account with a page gets Gmail's own only (they follow its
    setting: all, important, none). Don't add a fallback from the unread count: it also rises when
    mail is marked unread, and an open account's title counts only the current view. Accounts
    without a page are told from the feed: an entry is new if the last check didn't list it and it
    arrived since (`FeedSeen`, memory only; the first check after launch is a baseline, a page
    closing starts one from then). Skipped when the account's Gmail notifications are off.
  - The window follows the selected account's **Gmail theme**, not the system (Gmail's dark mode
    is an account setting that ignores `prefers-color-scheme`). `WebSession` reads
    `underPageBackgroundColor` on `mail.google.com` only, after loading and 0.5 s without change.
    Themes are remembered per account (`ThemeMemory`); unknown keeps the current theme; changes
    cross-fade the window. `NSWindow.appearance` has no effect on the SwiftUI window.
  - Sign-out clears the store; remove deletes it (1 s later, once no web view uses it). Stores
    that belong to no account are deleted at launch, found by their folder names under
    Library/WebKit/WebsiteDataStore: `WKWebsiteDataStore.allDataStoreIdentifiers` crashes inside
    WebKit while the process hasn't opened a store yet (no accounts), so don't use it.
- **`GmailPage.swift`**: `GmailTitle` (parses `"Inbox (12) - me@x.com - Gmail"`) and `GmailLinks`
  (inbox URL; `mailto:` to/cc/bcc/subject/body → Gmail's `?view=cm&fs=1&tf=1` compose page).
- **`UnreadFeed.swift`**: Gmail's Atom feed for unloaded accounts: ephemeral `URLSession`, that
  store's mail.google.com cookies attached by hand, redirects refused, `XMLParser`.
  Cookies come from `savedCookies()`: before a web view has used a store since launch,
  `allCookies()` returns none, so its data records are listed first to make WebKit open it.
- **`WebSession.swift`**: one `WKWebView` and its setup. Roles `.main`, `.compose`, `.popup`, `.signIn`.
  Safari user agent (Google sign-in refuses WKWebView's). `isInspectable = false`. The notification
  shim's messages are accepted only from the main frame of `https://mail.google.com`. `WebHistory`
  publishes back/forward state for the toolbar.
- **`WebSession+Navigation.swift`**: navigation and UI delegates.
  - `mailto:` → compose; other non-web schemes open only from a click, never `file:`; clicked links
    outside Google (`LinkPolicy.staysInApp`) go to the browser (or Chrome), redirects and form
    posts stay (sign-in, SSO). Attachments become `WKDownload`s.
  - **One Google account per sidebar entry**: Google's "Add another account" opens Add Account,
    `/mail/u/1+` is refused (`LinkPolicy.accountSwitch`). Keep this; it keeps sign-outs separate.
  - Popups stay hidden until their first commit, so links that go to the browser don't flash a window.
- **`LinkPolicy.swift`**: which hosts stay in the app; opening outside (unwraps `google.com/url?q=`).
- **`PageScripts.swift`**: `Scripts.notificationShim` (Gmail's web notifications → macOS).
- **`SignIn.swift`**: Add Account signs in in its own window under a read-only address bar
  (`AddressBarContainer`: host bold, path dimmed, no query, lock only for verified HTTPS with all
  content secure, click for the certificate; popups from it get the bar too) so the user sees who
  asks for the password. A fresh store; the account is created when Google hands over to
  `mail.google.com` signed in (that navigation is cancelled; the main window loads Gmail).
- **`GmailNav.swift`** and **`WebSession+GmailNav.swift`**: Gmail's left menu in the sidebar
  (pref `gmailMenuInSidebar`, on by default). `Scripts.gmailNav` runs at document start in
  `WKContentWorld.gmailNav`, invisible to Gmail.
  - Nothing changes unless a probe confirms the layout. The menu column is found by structure, not
    class names: climb from the `#inbox`/`#sent`/`#drafts` links until the parent holds
    `[role="main"]`. Workspace accounts also have a Mail/Chat/Meet `role="navigation"` rail, hidden
    too; in personal accounts the column itself is `role="navigation"`.
  - A `:has()` rule with the same structure hides the menu from the first frame; once the probe
    agrees it is swapped for a `data-maildesk-hidden` attribute rule (`:has()` is costly on Gmail's
    DOM). On disagreement, or if the mail list doesn't widen, the menu comes back (`unavailable`).
  - A `MutationObserver` reports folders, labels and counts; a 3 s check restores Gmail's menu if the
    column goes or loses the required links. Folders folded under "More" aren't in the page, so
    `MailboxEntry` lists the system folders itself, named in Gmail's page language (en/ko/ru).
  - Gmail's menu button (`[data-ogmb]`, left of the on-screen logo; a second logo link is off-screen)
    is hidden with the menu.
  - **Reading pane** (toolbar, three layouts): opens Gmail's quick settings panel (its button is
    the only header menu button without `aria-controls`) in view, scrolls to the radios
    `input[data-reading-pane-mode=nosplit|vertical|horizontal]` (same in every language), presses
    one and leaves the panel open, queued. Don't hide the panel while doing it: it still takes its
    width from the mail list, which shrinks and comes back. So the current layout is known only
    once the panel has been open, not at load. With "Show reading pane" off Gmail asks to reload
    instead; that is left to Gmail (its own Reload still shows no pane, ⌘R does).
  - **Quick settings** (gear): opens the same panel and scrolls to the reading pane options.
  - Navigation sets `location.hash`. The sidebar is one flat `List` (a DisclosureGroup coming and
    going inside it lays out badly); selection changes count only from a click or key press,
    because the List moves its selection by itself when rows change.
- **`AuxWindows.swift`**: New Message and popup windows, each keeping its session until it closes.
- **`Notifications.swift`**: `Notifier` (clicking selects the account; reminds at launch when
  notifications are off and opens System Settings at MailDesk's page).
- **`NotificationSetup.swift`**: whether new mail notifications are fully set up: macOS allows
  MailDesk's, and each account's Gmail "Desktop notifications" is on (without it the account gets
  no notifications, only its count). `GmailNotificationSetting` loads `#settings/general` in a hidden web view
  and reads the checked `sx_ten` radio (`""` is off); read only, never changed (a redirect to
  accounts.google.com counts as signed out). Accounts found on
  are saved (`gmailNotificationsOn`) and not read again. Checks are queued, one page at a time:
  8 s after launch (then one alert, unless `skipGmailNotificationReminder`), 10 s after selecting
  an account not yet read this run, and after leaving Gmail's settings. A yellow toolbar "!"
  explains what is off and opens System Settings or Gmail's settings at the row
  (`__mailDeskNav.showNotificationSetting()`). Outcomes go to `os.Logger` (category
  `notifications`), with the sidebar position instead of the account.
- **`Downloads.swift`**: saves to ~/Downloads as `name (n).ext` when taken, then shows it in Finder.
- **`ContentView.swift`**: `NavigationSplitView`; `AccountSidebar` (avatars, unread badges, Gmail
  folders under the selected account, context menu, Add Account), an empty state without accounts,
  `WebViewHost` (moves the selected account's long-lived web view in, never recreates it), and the
  toolbar (back/forward, notification setup "!", reading pane, quick settings, New Message).
  Without accounts the detail is `WelcomeView` (WelcomeView.swift: a picture of made-up accounts
  around the app icon, three lines, Add Account) and the toolbar keeps only back/forward.
  A just-added account shows a placeholder row until Gmail's title gives its address
  (`AppModel.awaitingAddress`, 30 s at most), instead of "New Account" and "Not signed in".
- **`LoadingView.swift`**: `PageLoading` covers a main page from `load`/`reload` with a spinner in
  the icon's four colours, until the `GmailNav` probe reports `active`/`unavailable` (the mail list
  is drawn) plus 1 s, or 3 s after a title with the address when the probe is off. Leaving
  mail.google.com, a failed load or 20 s uncover it at once; it shows for at least 0.8 s. Don't
  uncover on the title alone: Gmail sets it before it draws, and a white page shows meanwhile.

## Conventions and constraints

- Privacy and security are features (README "Privacy and security"). No analytics, no extra network
  requests, no Web Inspector. Gmail's pages are read in two places only, Gmail's menu (folder and
  label names, unread numbers) for the sidebar and the Desktop notifications setting, each in its
  own content world. New mail's sender and subject come only from Gmail's own notifications and
  the unread feed, for Notification Center. Message text is never read, and nothing leaves the Mac. Keep the sandbox entitlements minimal (network client,
  user-selected read-only files, Downloads); a new entitlement needs a clear reason.
- UI and model code is `@MainActor`; WebKit/AppKit callbacks hop back with
  `MainActor.assumeIsolated` or `Task { @MainActor in … }`.
- Comments explain *why*, usually a Gmail, Google or WebKit quirk. Keep them when refactoring.
- Code, comments, commit messages and UI strings are in English.
- Gmail and Google sign-in change without notice; title parsing (`GmailTitle`), host lists
  (`LinkPolicy`), the user agent, the `GmailNav` probe and the `sx_ten` radios are where things
  usually need updating.
