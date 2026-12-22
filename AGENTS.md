# AGENTS.md

Guidance for coding agents (Claude Code reads it through CLAUDE.md) and people working in this
repository.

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
Outside code contributions aren't accepted (CONTRIBUTING.md; pull requests are limited to
collaborators in the repository's settings); problems and suggestions come as issues.

Stack: Swift 5.10 language mode, SwiftUI + AppKit, WebKit (`WKWebView`), macOS 14+ (developed and
tested on macOS 26), Apple silicon only.

## Build and run

```sh
./build-app.sh            # release build → build/MailDesk.app (--install: then ./install.sh --skip-build)
./Scripts/make-dmg.sh     # packs that build into MailDesk.dmg (for releases; not needed to install)
./Scripts/demo-app.sh     # opens that build as "MailDesk Demo" (own bundle id and container) for screenshots
swiftc -O -o build/capture-window Scripts/capture-window.swift   # screenshots of one window, no cursor
./install.sh              # builds, quits the running app, replaces /Applications/MailDesk.app, reopens it
./install.sh --user       # same, into ~/Applications (--skip-build installs the existing build)
open build/MailDesk.app
swift build               # compile check only
swift test                # unit tests (Swift Testing)
./Scripts/coverage.sh     # tests with coverage; fails unless DI, Domain, Data, Presentation are 100 %
./Scripts/format.sh       # formats the Swift code in place (swift-format, from Xcode)
./Scripts/lint.sh         # swift-format's layout check, then SwiftLint; warnings fail (as in CI)
```

Screenshots for the README and the project page live in `docs/images/` (WebP, 2200 px wide) and
show made-up accounts only: take them with the demo copy, then edit names, addresses and avatars
in. Stills only: plain screen recordings were tried and dropped (blurry text, hover changes
without a visible cursor).

README's "Why MailDesk" (a Mermaid diagram, which GitHub draws) and the project page's "Your mail
stays in Gmail" (the same diagram as inline SVG in the page's colours, so it follows dark mode)
say why the app is a window around Gmail and not a POP/IMAP client, with what that gives and
gives up (no offline mail). Keep the two in step.

- `build-app.sh` signs ad-hoc with a designated requirement of the bundle id, not the default
  code hash: otherwise every build is another app to macOS, and Notification Center drops clicks
  on an earlier build's notifications ("Failed to find app … for response" in `usernoted`'s log).
- `swift build` alone does **not** give a working app: notifications, `mailto:` and the sandbox
  need the signed bundle `build-app.sh` assembles (Resources/Info.plist, AppIcon.icns, ad-hoc
  signature with Resources/MailDesk.entitlements).
- macOS 14 and arm64 only. macOS 14 is the floor: each account's own website data store
  (`WKWebsiteDataStore(forIdentifier:)`) and `onKeyPress` need it. `Package.swift`,
  `LSMinimumSystemVersion`, README and the project page (`docs/index.html`) must agree. Building
  needs Xcode 26 (its SDK has macOS 26's APIs). The compiler checks every API against macOS 14;
  what is newer goes behind `#available` with the closest older look (MailDesk's own buttons
  are the design system's, drawn the same on every version). Only macOS 26 is run by hand and on CI:
  how macOS 14 and 15 behave (SwiftUI's sidebar animations, the cursor row's inset and corners
  measured on 26) is untried, and the README asks users there to report problems as issues.
  `build-app.sh` sets the binary's SDK back to 26.0 (`vtool`): SwiftPM records the deployment
  target there too, and macOS shows an app built with an older SDK in its old look.
- Speed: `WebSession` measures each main page load (signposts and log lines, category
  `performance`: "menu with n items", "mail list drawn", "uncovered" after n s); read with
  `/usr/bin/log show --info --last 10m --predicate 'subsystem == "io.github.brannpark.MailDesk" AND category == "performance"'`
  or Instruments' Points of Interest. Compare before and after a change meant to speed things up.
- No Xcode project. Logic is verified by `swift test` (Tests/, one target per layer); the page
  scripts by `MailDeskPlatformTests` (a WKWebView on made-up pages, about 70 s: the suites that
  press keys or move focus take turns, `.oneFocusedPageAtATime`, as beside each other they
  failed now and then; it also holds
  `LocalizationTests`, which checks the `.strings` files); the rest of
  WebKit, AppKit and the views by building and running the app.
- Bundle id `io.github.brannpark.MailDesk`; UserDefaults and website data live in its sandbox
  container (`~/Library/Containers/io.github.brannpark.MailDesk`).
- App icon: `swift Scripts/make-icon.swift` (from the repo root) draws the icon set and writes
  `Resources/AppIcon.icns`. Sizes of 64 px and less (Notification Center, the Dock's smallest) are drawn
  with a wider border and a heavier flap: the large drawing's lines thin out there.

## Release

Three workflows in `.github/workflows/`:

- `checks.yml` ("Checks", called only, `workflow_call`): `lint` runs `Scripts/lint.sh` (SwiftLint
  pinned by version and checksum), `test` `Scripts/coverage.sh`; then `package` builds, makes the
  dmg, checks signature, architecture and dmg, and keeps `MailDesk.dmg` as the run's artifact.
- `ci.yml` ("Build and Test"): every push to main, and by hand (`workflow_dispatch`); runs the
  checks. A newer push cancels the run still going for that branch. The README's badge shows
  main's latest run (a badge counts the default branch only, hence the main trigger).
- `release.yml` ("Release"): a pushed tag `vX.Y.Z`. First it fails unless the tag is `v` +
  `CFBundleShortVersionString` from Resources/Info.plist (bump that and `CFBundleVersion` first,
  by hand: PlistBuddy rewrites the whole file and drops its comment); then the checks, then
  `gh release create` with the checks' `MailDesk.dmg` (the only download). A newer tag pushed
  cancels a release still running. The notes are GitHub's generated ones: replace them with
  `gh release edit vX.Y.Z --notes-file …`.

README links `releases/latest/download/MailDesk.dmg`, so keep that file name. The macOS runners
are sometimes slow to come: a job that never got one ends cancelled with no steps; rerun it
(`gh run rerun <id> --failed`).

The dmg (`Scripts/make-dmg.sh`, layout in `Scripts/dmg-settings.py`) is made by dmgbuild, pinned,
in a venv under build/: its window layout lives in the image's .DS_Store, and making that
through Finder (AppleScript) is unreliable on CI. The background is a plain colour: macOS 26's
Finder showed no background picture from it.

Builds are ad-hoc signed, not notarized (the README explains the first-launch warning).

## Architecture

Clean Architecture with MVVM, one SwiftPM target per layer (see the comment in Package.swift).
Dependencies point inwards: Domain knows no other layer, and only the app target knows them all.

| Target | What | Imports | Tests |
| --- | --- | --- | --- |
| `MailDeskDI` | the DI container | – | 100 % |
| `MailDeskDomain` | entities, rules, ports (protocols), use cases | Foundation, Combine | 100 % |
| `MailDeskData` | UserDefaults stores, parsers (title, feed, page messages, crash diagnostics), feed and update clients | Domain | 100 % |
| `MailDeskPresentation` | view models and display formatting, no SwiftUI | Domain | 100 % |
| `MailDeskPlatform` | WebKit, AppKit, UserNotifications adapters for the ports | Domain, Data, Presentation | page scripts on made-up pages; run the app |
| `MailDeskAppKit` | SwiftUI views, the composition root, the plugin interface | all | run the app |
| `MailDesk` | the executable: `MailDeskAppKit` without plugins | AppKit | run the app |

- Tests check wrong and hostile input too (blank names, malformed addresses and URLs, look-alike
  hosts, negative or huge counts, damaged UserDefaults, hostile XML and page messages, unknown
  ids): each is corrected or clearly rejected. Keep that standard for new logic, and keep logic
  out of Platform and the views so it can be tested.
- **DI** (`Sources/MailDeskDI/Container.swift`): `Container` with singleton/transient lifetimes,
  names, child containers, `Assembly`, and errors for missing, duplicate and circular
  registrations. Used only in the composition root; everything else gets its dependencies through
  its initializer.
- **Composition root** (`Sources/MailDeskAppKit/CompositionRoot.swift`): one `Assembly` per layer,
  then each plugin's `assemble(into:)`.
  `AppServices` builds it at launch. The coordinator is set on `WebPlatform` (pages report to it)
  and on the notification center (clicks) after it is made.

### Domain (`Sources/MailDeskDomain/`)

- **Entities**: `Account` (id, optional `customName`, detected `email`, normalized: blank names are
  nil, a name equal to the address is nil) and `AccountList` (no duplicate ids; moves clamp).
  The account id also names its `WKWebsiteDataStore`: that is the isolation. `GmailMenuSnapshot`
  (what Gmail's menu reported), `ReadingPane`, `PageElement` and `ElementFingerprint` (what a
  Gmail element MailDesk acts on looked like when last found; no addresses, normalized).
- **Rules**: `LinkPolicy` and `GmailLinks` (hosts that stay in the app, `google.com/url?q=`
  unwrapping, `mailto:` → Gmail's `?view=cm&fs=1&tf=1` compose page), `NavigationPolicy` (what a
  page may load, see Platform), `MailboxCatalog` (sidebar folders; the system folders are listed
  here because those folded under "More" aren't in the page, named in Gmail's page language
  en/ko/ru), `PageTitle`/`UnreadTally`/`FeedSummary`/`NewMailDetector`/`MailNotice`, `PagePool`,
  `IdlePages`, `Appearance`, `DownloadName`, `OrphanStores`, `SignInCookies`.
- **Ports** (`Ports/Ports.swift`): storage, `Clock`, `GmailPage` and its factory, `WebsiteDataStores`,
  `UnreadFeedSource`, `UpdateSource`, `GmailSettingReader`, `NoticeCenter`, `DockBadge`, `LinkOpener`,
  `AppWindows`, `Dialogs`, `EventLog`, `PageElementMemory`. All `@MainActor`; time always comes from `Clock` (tests use
  a fake one).
- **Problem report**: `ProblemsInteractor` keeps this run's `ActionFailure`s (what the page
  script said didn't work), each element's last `ElementOutcome` (the locator's) and crashes
  macOS described (`CrashSummary`, MetricKit, home folder paths cut); `ProblemReport` makes them
  a new GitHub issue on the repository's form (`.github/ISSUE_TEMPLATE/problem-report.yml`,
  label `problem-report`, asks to look for an open report first): the title is the problem's
  signature (`[report] selectAll: notFound · 0.9.4`, sorted) so reports of one Gmail change
  match; the details field is filled in through the address, cut to 6000 characters. Nothing is
  sent: the browser shows the issue and the user submits it or not. No accounts, addresses,
  folder names or mail in it. Signatures reported or dismissed are kept (`handledProblems`) and
  not offered again until the app's version changes.
- **Use cases**:
  - `AccountsInteractor`: list, selection (⌘1–9, ⌃Tab wraps), add after sign-in, rename, move,
    remove. A just-added account is in `awaitingAddress` until Gmail's title gives its address
    (30 s at most); the sidebar shows a placeholder row meanwhile, the title "MailDesk".
  - `PagesInteractor`: Memory: only the 3 most recently selected accounts keep a page (`PagePool`;
    a Gmail page costs 0.5–1.5 GB); others are torn down and checked through the feed. Also each
    page's `GmailMenuSnapshot`, published apart (`menus`) so menu updates only re-render the sidebar.
    `release` closes a page out of sight, unless it shows Gmail's settings or a message being
    written (`IdlePages.mayRelease`, by its location hash).
  - `UnreadInteractor`: counts come from Gmail's page title (the inbox view only), which also
    fills `Account.email`; the feed every 60 s for accounts without a page; the Dock badge.
    New-mail notifications: an account with a page gets Gmail's own only (they follow its setting:
    all, important, none). Don't add a fallback from the unread count: it also rises when mail is
    marked unread, and an open account's title counts only the current view. Accounts without a
    page are told from the feed: an entry is new if the last check didn't list it and it arrived
    since (`NewMailDetector`, memory only; the first check after launch is a baseline, a page
    closing starts one from then). Skipped when the account's Gmail notifications are off.
  - `ThemeInteractor`: the window follows the selected account's **Gmail theme**, not the system
    (Gmail's dark mode is an account setting that ignores `prefers-color-scheme`). Remembered per
    account; unknown keeps the current theme; changes cross-fade the window.
  - `NotificationSetupInteractor`: whether new mail notifications are fully set up: macOS allows
    MailDesk's, and each account's Gmail "Desktop notifications" is on (without it the account
    gets no notifications, only its count). Accounts found on are saved (`gmailNotificationsOn`)
    and not read again; accounts found off keep the time (`gmailNotificationsFoundOff`) and count
    as off without a read for a day (a read loads a whole Gmail page). Checks are queued, one
    page at a time: 8 s after launch (then one alert, unless `skipGmailNotificationReminder`),
    10 s after selecting an account not yet read this run, and after leaving Gmail's settings
    (these two always read). Signed-out stores aren't read.
  - `TutorialInteractor` (owned by the coordinator): two `Tutorial`s of `TutorialStep`s. The
    tour explains MailDesk's controls; its end offers the shortcuts. The shortcuts tutorial has
    each key pressed (each step waits for its `TutorialEvent`s, one a key, shown as chips ticked
    off as they are pressed, in any order: the shown account's ⌘1–9; J, K and Return on the
    Inbox in the sidebar; ⌘1 again (Return took the keyboard to the mail); ⌘L; J, K; X; ⇧J, ⇧K; ⇧⌘U (after the ticks it acts on); ⌘A; Esc; Return; Space, ⇧Space; ⌘F; ⌥⌘→, ⌥⌘←; the page
    script's as it reports them done, `actionDone`, with `backward` for K, ⇧K, ⇧Space, ↑ and newer mail;
    Gmail's own ↓ ↑ on a row are only told). It is laid out for what a new user has: one account (its
    own number goes to the folders; switching needs another, so it is only mentioned), and the
    Inbox, which it opens first (only Return on the Inbox counts: another folder may be empty).
    What needs more says to skip the step without it (⌥⌘→ ⌥⌘← a second page, Space the
    reading pane); ⇧⌘U changes mail, pressed again it turns it back. The tour starts by itself once
    (`tutorialSeen`), 5 s after the first account is added or after a launch with accounts (an
    update from before the tutorial); Help › MailDesk Tour and Help › Keyboard Shortcuts
    Tutorial at any time; every step can skip the rest. The launch's notification alerts wait until it is neither due nor shown
    (`untilOver`), so they don't cover it.
  - `ShortcutsInteractor`: the menus' shortcuts (`ShortcutAction`, `KeyCombo` kept as text
    such as `shift+cmd+n`): MailDesk's own, or the user's from Settings › Shortcuts; each can be
    changed, removed or reset, all reset at once. `ShortcutRules`: a key needs ⌘ or ⌃ (else it
    would be typed into Gmail), macOS's and the fixed menus' keys (⌘Q, ⌘W, Edit, ⌘1–9…) are
    refused, as is another action's. Resetting always works: whoever holds the key loses it.
    Saved values are read one by one; a bad or taken one falls back to the default, or none.
    An action that lost its key that way keeps a `Clash` (the key and who has it), shown on its
    row in Settings and counted above the list, until either of the two changes. The shortcuts
    tutorial says at its start and end that the menus' keys can be changed there. A menu item
    has one key (macOS shows one), so an action has one.
  - `ScreenShortcutsInteractor`: plugins' screens' keys (`ScreenShortcutGroup` of
    `ScreenShortcut`s, registered at launch from the plugin's `screenShortcuts(_:)`), listed in
    Settings › Shortcuts under each screen's name after the menus'. A shortcut has any number of
    keys (`ScreenShortcutRules.maxKeys`), each added (typed) or removed on its own, and works
    only while its screen has the keyboard, so keys without ⌘ or ⌃ are its own: ⌘ and ⌃ are
    refused (the menus', which work over the screen too; that keeps the two sets apart), as are
    Tab and ⇧Tab (sidebar ↔ screen) and another shortcut's of the same screen (screens don't
    share the keyboard: each has its own set). Saved keys are read as the menus' are (bad ones
    dropped, none readable: the screen's own, a key twice: a `Clash`); what was saved for
    shortcuts not registered (another edition's) is kept. Resetting always works, as for the
    menus. The screen looks the key pressed up (`KeyCombo(event:)`, then `shortcut(for:in:)`).
  - `UpdatesInteractor`: new versions. Off until the user agrees: asked once
    (`askedAboutUpdates`), a minute after there is an account and the tutorial is over; then
    `checkForUpdates` (Settings) checks once a day while running, and MailDesk › Check for
    Updates… at any time (it also says "up to date" or that GitHub didn't answer). A newer
    `AppVersion` (plain numbers only; tags like `v1.0-beta` aren't versions) is announced with
    Download… (the latest release's page in the browser: the sandboxed, ad-hoc signed app can't
    replace itself), Later, or Skip this version (`skippedUpdate`, not told again by itself).
  - `PageLoading`: the cover over a main page from `load`/`reload` until the page script sees the
    mail list's rows on screen (`drawn`) plus 0.1 s; else the Gmail menu probe's
    `active`/`unavailable` plus 1 s, or 3 s after a title with the address when the probe is off.
    The earliest due wins, whatever order the signs come in. Leaving mail.google.com, a failed
    load or 20 s uncover it at once; it shows for at least 0.8 s. Don't uncover on the title
    alone: Gmail sets it before it draws, and a white page shows meanwhile.
  - `AppCoordinator`: ties them together: launch, what a selection, sign-in, sign-out (clears the
    store) and removal (deletes it, retried while a web view still uses it) mean for pages,
    pages out of sight closed after 10 min (`IdlePages.releaseAfter`; another round while one
    can't be released) and all but the shown one when macOS is short of memory (`memoryIsLow`),
    counts, themes and checks; stores that belong to no account are deleted at launch, found by
    their folder names (`WKWebsiteDataStore.allDataStoreIdentifiers` crashes inside WebKit while
    the process hasn't opened a store yet, so don't use it); compose; what pages report.

### Data (`Sources/MailDeskData/`)

- `Storage.swift`: the stores over an injected `UserDefaults` (keys `accounts.v1`,
  `selectedAccount`, `gmailThemeIsDark`, `gmailNotificationsOn`, `gmailNotificationsFoundOff`, `handledProblems`, `tutorialSeen`, `checkForUpdates`, `askedAboutUpdates`, `skippedUpdate`, `shortcuts.v1` (only what differs from the defaults), `screenShortcuts.v1` (the same for
  plugins' screens: `{shortcut: [key]}`), the Settings keys; the element
  fingerprints are `gmailPageElements.v1` in `PageElements.swift`). Damaged
  values are read as far as they make sense, never crash.
- `GmailParsers.swift`: `GmailTitleParser` (`"Inbox (12) - me@x.com - Gmail"`), `AtomFeedParser`
  (count, and each entry's id, arrival, sender, subject; external entities never resolved).
- `PageMessages.swift`: the Gmail menu script's and the notification shim's messages, checked
  field by field (they come from a web page). `PageElements.swift`: the locator's messages
  (`learned` fingerprints, `locate` outcomes for the log), the page script's `actionDone` and
  `actionFailed`, and the fingerprints' plist/JSON form.
- `CrashDiagnostics.swift`: MetricKit's crash diagnostics JSON → `CrashSummary` (exception and
  signal names, termination reason, the crashed thread's frames as "binary + offset").
- `GitHubReleases.swift`: the update check's request (api.github.com's latest release, no
  cookies); only a 200 from api.github.com, a published release's `tag_name`, is read. Refused
  (the API allows 60 requests an hour per address without an account, spent by others behind
  an office's shared address: 403), github.com's `/releases/latest` is asked instead and its
  redirect's Location read (`/releases/tag/<tag>` of this repository only; redirects refused).
- `UnreadFeedClient.swift`: the feed request with that store's mail.google.com cookies attached by
  hand (no header injection), through `HTTPFetching`; only a 200 from mail.google.com counts.
  `ClientIdentity.userAgent`: Safari's (Google sign-in refuses WKWebView's).

### Presentation (`Sources/MailDeskPresentation/`)

`MainWindowViewModel` (title, theme, toolbar and menu actions, Account menu), `SidebarViewModel`
(rows, selection, drag mapping, rename), `ReadingPaneViewModel`, `PagerViewModel`, `NotificationSetupViewModel`, `ProblemReportViewModel`, `TutorialViewModel` (its words),
`SettingsViewModel`, `ShortcutsViewModel` (Settings › Shortcuts: rows by menu, then by plugin screen with each key a chip to remove and + to add one, recording, why a key is refused), `LoadingCoverViewModel`, and formatting (`UnreadText`, `AvatarStyle`,
`SpinnerArc`, icons). The sidebar's `AccountGroup`s: each account with its folders (listed for
every account whose page has Gmail's menu in the sidebar, unfolded for the selected one only;
folder items carry their account). The view draws the selected account as a `DisclosureGroup`
and keeps its own copy of what is unfolded, changed inside `withAnimation`: a sidebar `List`
animates rows only that way (rows inserted into a flat list, or a custom disclosure style, jump),
and an account folding away stays a group until it has folded, and every other group with it.
Switching accounts folds one and then unfolds the other: done in one animation, a row of the one
folding (its selected folder) stayed drawn over the other's rows. The fold is then done at once,
not animated (waiting for it made ⌘1–9 feel slow), and the unfolding follows 0.05 s later. What follows a fold (the
unfolding, groups back to rows) runs on a timer after it, not on the animation's completion,
which isn't always called (an account was left folded, or without its disclosure triangle). Rows added to a group already
unfolded jump too, and the folders first appear (the system ones) with the menu's status, its
labels a moment later: a group unfolds once its folders have held still for 0.5 s (2 s at most). Selection changes count only
from a click or key press (`byUser`), because the List moves its selection by itself when rows
change. ⌘1–9 to another account puts the keyboard on its mail list (`mailListFocusRequests`;
the view calls `focusMailList` once the web view is in the window, a page still loading takes
it when drawn); ⌘1–9 of the account shown puts it in the sidebar (`sidebarFocusRequests` →
`@FocusState`), on the folder shown (the Inbox by default), with the keyboard's row on it (`cursorOnSelection`:
it follows the selection, as the folders arrive after it, until an arrow moves it). There ↑ ↓
(or J K, ⌃N ⌃P, read from the key's place with an input method that gives no Latin letter)
only move that row (the view's `cursor`, kept apart from the selection: selecting loads each
folder passed), Esc hides it and Return opens it (the folder selected, without one). It is filled like the selection, in its colour
at 0.3, as a row background of the selection's size (inset 10 pt, 8 pt corners, measured on
macOS 26; an overlay only gets the size of the row's content). A folder opened (a click or Return) takes the keyboard on to the page, on its list's
first conversation once Gmail has drawn it (`openFolder`; Gmail's rows take focus). The
highlight follows the location Gmail reports, seconds later on a slow page: the folder opened
is highlighted until that location moves (`opening`), or the row would show nothing meanwhile. Tab is left
to the list. ⌘L (Message menu, Go to Mail List) puts the keyboard in the list from anywhere
(`focusMailList`): on the row it was on last if still listed, else Gmail's selected or the first
ticked row, else the first on screen.

### Platform (`Sources/MailDeskPlatform/`)

- **`WebPlatform.swift`**: the `GmailPageFactory` and `AppWindows`: New Message and popup windows
  (each keeping its session until it closes), the Add Account window, the window fade.
- **`WebSession.swift`**: one `WKWebView` (the `GmailPage` for `.main`) and its setup. Roles
  `.main`, `.compose`, `.popup`, `.signIn`. `isInspectable = false`. Script messages are accepted
  only from the main frame of `https://mail.google.com`. Theme: `underPageBackgroundColor` on
  `mail.google.com` only, after loading and 0.5 s without change. `PageHistory` publishes
  back/forward state for the toolbar.
- **`WebSession+Navigation.swift`**: carries out `NavigationPolicy`'s decisions.
  - `mailto:` → compose; other non-web schemes open only from a click, never `file:`; clicked links
    outside Google go to the browser (or Chrome), redirects and form posts stay (sign-in, SSO).
    Attachments become `WKDownload`s (`Downloads.swift`, ~/Downloads as `name (n).ext`).
  - **One Google account per sidebar entry**: Google's "Add another account" opens Add Account,
    `/mail/u/1+` is refused (`LinkPolicy.accountSwitch`). Keep this; it keeps sign-outs separate.
  - Popups stay hidden until their first commit, so links that go to the browser don't flash a window.
- **`SignIn.swift`**: the read-only address bar of the Add Account window (`AddressBarContainer`:
  host bold, path dimmed, no query, lock only for verified HTTPS with all content secure, click
  for the certificate; popups from it get the bar too) so the user sees who asks for the
  password. A fresh store; the account is created when Google hands over to `mail.google.com`
  signed in (that navigation is cancelled; the main window loads Gmail).
- **`PageScripts.swift`**: `Scripts.notificationShim` (Gmail's web notifications → macOS). Each
  is named (`n1`, `n2`, …; the last 50 kept); clicking the macOS notification selects the account
  and hands the click back to Gmail's notification (`clickNotification`), on which Gmail opens
  the mail: in a popout window (`/popout?…th=#thread-f:<id>`) if its page was out of sight, which
  the main page, on screen by then, opens itself within 5 s of the click
  (`openedFromNotification`, `GmailLinks.conversation(popout:)`), handing Gmail a web view that
  loads nothing and isn't shown (refused, Gmail alerts about a popup blocker); an old
  notification's click Gmail ignores. Feed notifications (accounts without a page) of one message open its conversation
  (`GmailLinks.conversation`: the feed's decimal message id in hex, `#inbox/<hex>`, which Gmail
  still takes), in a new page loaded at it; of several, the inbox. Why a click didn't open the
  mail is in the log (`pages`: where it came from; `notifications`: what took Gmail's click and
  where the page went).
- **`PageLocatorScript.swift`**: `Scripts.pageLocator` (`MailDeskLocator`), how the page scripts
  find the Gmail elements they act on without depending on one detail of Gmail's markup. Each
  candidate is scored by independent signals (ARIA roles and states, form names and values, link
  targets, labels in Gmail's page languages matched as words, place and size, likeness to the
  remembered fingerprint); the best is taken only above a threshold and ahead of the next by a
  margin, otherwise nothing is touched. Callers check the effect (the gear must open a panel with
  the layout radios; of two near-tied buttons each is tried and closed again) and post a verified
  element's fingerprint (`learned`, once per page load), which the app keeps
  (`PageElementMemory`) and gives the next pages, so the remembered element follows Gmail's markup
  as it drifts. Outcomes go to the log (category `gmailPage`). Layouts that can't be told apart
  are never pressed: a wrong one would change the user's Gmail. `Tests/MailDeskPlatformTests` run
  it, and the whole menu script, in a WKWebView against made-up pages changed the way a Gmail
  update might (renamed classes and attributes, other languages, extra buttons, hidden copies).
- **`GmailNavScript.swift`** and **`WebSession+GmailNav.swift`**: Gmail's left menu in the sidebar
  (pref `gmailMenuInSidebar`, on by default). `Scripts.gmailNav` runs at document start in
  `WKContentWorld.gmailNav`, invisible to Gmail. The mail list's keys (⌘A, Esc, Return, J K,
  Space, X, ⇧↑ ⇧↓, ⌘F, ⌘L) are `Scripts.gmailNavKeyboard` (`GmailNavKeyboardScript.swift`), put into that script
  where they stand (apart for length only; tests in `GmailNavKeyboardTests.swift`).
  - Nothing changes unless a probe confirms the layout. The menu column is found by structure, not
    class names: climb from the `#inbox`/`#sent`/`#drafts` links until the parent holds
    `[role="main"]`. Workspace accounts also have a Mail/Chat/Meet `role="navigation"` rail, hidden
    too; in personal accounts the column itself is `role="navigation"`.
  - A `:has()` rule with the same structure hides the menu from the first frame; once the probe
    agrees it is swapped for a `data-maildesk-hidden` attribute rule (`:has()` is costly on Gmail's
    DOM). On disagreement, or if the mail list doesn't widen, the menu comes back (`unavailable`);
    the probe then looks again quietly, less often each time (5 s up to 2 min), never at a column
    that didn't widen the list.
  - A `MutationObserver` reports folders, labels and counts; a 3 s check restores Gmail's menu if the
    column goes or loses the required links (skipped while the page is out of sight, run when it
    comes back).
  - `drawn`: rows of the mail list (`role="grid"`) or of a conversation (`role="list"`) on screen,
    one frame later, for the loading cover. Then, as after a folder opened from the sidebar, the
    list's first conversation gets the keyboard, unless a field or a row of the list has it
    (on a slow page the user got there first; after a reload Gmail
    focuses an empty holder of its own: that doesn't count). The same once a tab of Gmail's
    inbox categories (Primary, Promotions…) clicked has drawn its list: the click leaves the
    keyboard on the tab, where the list's keys don't reach; the app makes the page first
    responder unless the keyboard is elsewhere (the sidebar after ⌘1–9, a field). Gmail rows have no focus ring (`outline: none`): Gmail draws its focus only on
    the row its own cursor is on, which its ↑ ↓ move from where it is (not from the focused
    row). So the keyboard is put on a row (here, a folder opened, ⌘L) by sending Gmail ↑ ↓
    until its cursor is there (`gmailCursorTo`; Gmail takes them synchronously), else by focus.
    Gmail's cursor stays when the keyboard leaves (the sidebar, a field), so the row that has
    the keyboard gets a 1 px outline of MailDesk's (2 px looked heavy) in the colour of Gmail's cursor bar
    (`:focus-within`, which WebKit matches only while the page has the keyboard in an active
    window): the user asked to tell real focus from Gmail's cursor. No other focus styles.
    After ⌘L the keyboard ended on the row above Gmail's cursor (seen in the split layout,
    likely the pane loading the conversation `gmailCursorTo`'s ↑ passed): the row ⌘L put the
    keyboard on is held for 1.5 s (`held`), until any key or click. Only after ⌘L: held after
    the list was drawn too, a slow page (CI) took back a row the keyboard had moved from.
  - Gmail's menu button (before the on-screen logo; a second logo link is off-screen) is hidden with
    the menu: `[data-ogmb]` in the early CSS, then the locator (`data-ogmb`, `aria-expanded`, its
    label, place).
  - **Reading pane** (toolbar, three layouts): opens Gmail's quick settings panel (the locator's
    gear: a popup button on the header's right labelled Settings, without `aria-controls`, not the
    account, apps or search buttons) in view, scrolls to the radios (Gmail's
    `data-reading-pane-mode=nosplit|vertical|horizontal`, same in every language, or their labels'
    words), presses
    one and leaves the panel open, queued. Don't hide the panel while doing it: it still takes its
    width from the mail list, which shrinks and comes back. So the current layout is known only
    once the panel has been open, not at load. With "Show reading pane" off Gmail asks to reload
    instead; that is left to Gmail (its own Reload still shows no pane, ⌘R does).
  - **Settings** (toolbar gear): Gmail's full settings (`#settings/general`), not the quick
    settings panel.
  - **Pages of the mail list**: Gmail shows its list a page at a time, with a small pager far from
    where the list ends. The end of the list's scroll area gets an "Older mail" button and its top
    a "Newer mail" one (only for pages that exist); the script reports the pager (`pager`: Gmail's
    range text, which buttons can be pressed) for the toolbar's range and ‹ › and the View menu's
    ⌥⌘← / ⌥⌘→ (`PagerViewModel`, `GmailPage.turnPage`). All press Gmail's own buttons, found by
    the address (`#inbox/p2`, `#search/…/p3`: Gmail's own buttons change it the same way, and it
    doesn't depend on Gmail's markup; a conversation's, settings' or a bare `#label` aren't
    paged); where the address doesn't turn the page (tried once per load), Gmail's buttons. Which
    pages exist comes from those buttons (by structure first; the remembered button only breaks a
    tie: learned in another view it can look like the split pane toggle beside it), else from the
    range's numbers around its dash (Korean's Sent says "41개 중 1–41"); the buttons are found by
    the locator (mostly by place: a pair of icon buttons above the list's scroll area with the
    "1–50 of n" on their left; labels count less, and Korean's aren't used: its inbox says
    이전 for older, its search results 이전 결과 for newer);
    either page is shown from the top (Gmail keeps a page it showed before where it was left). Checked every 2 s and after a
    location change, since Gmail redraws the list on its own. (Paging by scrolling on past the
    end was tried and dropped: an invisible rule, and macOS's momentum tail made it unreliable.)
  - **⌘A** in the mail list selects every conversation on the page (as in Mail), by pressing
    Gmail's select-all checkbox (the locator's `selectAllBox`: above the list's scroll area,
    inside the Select popup button, labelled Select) until it says all (`aria-checked`, as
    Gmail sets it at once: `true`, `mixed` with some, `false`) or a press ticked more. Not until
    every row's box is ticked: a sponsored row in the list has a checkbox Gmail's doesn't tick
    (⌘A's second press cleared what the first had ticked). In a
    conversation (or the reading pane after a click there; a location change, or the keyboard
    on a row again, goes back to the list: beside it J K don't change the address) it selects the text of the message clicked last, else the newest: the largest block
    in the message without an `[email]` (the header), not the whole page. Typing in a field it
    is left alone. The page gets ⌘A before the Edit menu, so Select All runs whenever the
    script leaves it.
  - **Esc** with rows ticked in the list clears them (Gmail's select-all checkbox again, until
    it says `false`); "nothing ticked" is what that checkbox says, not the rows' boxes (a
    sponsored row's ticked box made Esc tick all, the next Esc clear them); left
    to Gmail while typing or while a menu or dialog of its is open (one on screen: Gmail keeps
    closed ones in the page). After ⌘A and Esc the keyboard goes back where it was, not to
    Gmail's Select button; why either left the list alone is logged (`selectAllBox: failed`).
  - **Return** on a conversation in the list (the keyboard on its row) opens it, as a click on
    its subject would (Gmail's own Enter does only with its keyboard shortcuts on): the row's
    widest cell holding no control (checkbox, star, link, button) gets a mouse press, which
    Gmail takes from a script (seen in the split layout, the conversation shown beside). `O`
    does the same.
  - Everything in the list also works without arrow keys (keyboards without them; the aim is
    reading mail by keyboard alone), with Gmail's and Mail's keys, whether or not Gmail's
    keyboard shortcuts are on (MailDesk takes them first, so Gmail's own don't act twice).
    Letters are read from the character, or with an input method that gives none (Korean's)
    from the key's place. **J / K** (and ⌃N / ⌃P) move to the next or previous conversation by
    sending Gmail ↓ ↑ (its cursor and the conversation shown beside the list follow; with no
    cursor yet its first key only shows it, so one more; ignored, the keyboard moves by
    focus). **Space / ⇧Space** scroll the conversation shown beside the list a page, as in
    Mail, the keyboard staying in the list: the scroll area around a conversation's messages
    (a list of list items) that holds no mail list (seen on Gmail's split layout); without
    one, Space is Gmail's. **⇧J / ⇧K** are ⇧↓ / ⇧↑.
  - **X** on a conversation in the list (the keyboard on its row: a folder opened, ⌘L or
    the arrow keys) ticks or unticks it by the row's own checkbox, as Gmail's `x` does
    (that one only with Gmail's keyboard shortcuts on); the keyboard stays on the row. A row
    without exactly one checkbox is left alone. Elsewhere, and on the checkbox itself, X
    stays Gmail's. (It was Space until Space went to scrolling.) **⇧↑ / ⇧↓** there extend or shrink a run of ticked rows from the row they
    were first pressed on (its anchor, ticked by the first step), as in Mail: away from it they
    tick the next row, back toward it they untick the last one; the keyboard goes along, and
    another row focused starts a new run. Rows ticked outside the run are unticked, as Mail's
    selection would be; **⇧⌘↑ / ⇧⌘↓** keep them (macOS has no keyboard way to add to a
    selection; nothing in the list uses these keys). Held down they go on row by row. Gmail's
    cursor (with its keyboard shortcuts on, a blue bar beside the row) follows the checkbox
    pressed last, not the keyboard: a row the keyboard moves to that is ticked already gets its
    checkbox pressed twice (it stays ticked) to bring the bar along. Gmail's inbox types other than Default
    ("Unread first", Multiple inboxes…) show a grid per section: these keys, ⌘A's check and
    Esc see every section (`mailLists`), not only the locator's `mailList` (the first), and
    ⇧↑ ⇧↓ go on into the next section.
  - **⌘F** (Message menu, Search Mail): Gmail's search field (the locator's `searchField`: a
    text field in the header's search form, `q`, labelled Search), its text selected. Taken by
    a key monitor in `AppDelegate` before the menus (Edit's Find would search the page's text),
    so it works from the sidebar too.
  - **⇧⌘U** (Message menu, as in Mail): Gmail's "Mark as read" if it offers it (something
    selected or open is unread), else "Mark as unread" (the locator's `readButton`: Gmail's
    `act` 1/2 or the label, not a row's hover buttons).
  - Navigation sets `location.hash`, except a sidebar folder (`openFolder`): on a page just
    loaded Gmail ignores the address for Important (`#imp`) until it has been opened by its
    menu link once (seen on two accounts). So the hidden menu's own link is clicked, Gmail's
    "More" unfolded for a moment if the folder is folded there (its links aren't in the page
    then; the menu isn't reported meanwhile) and folded again; the address is the fallback.
  - **Actions that didn't work** (⌘A, Esc, Return, Space, X or ⇧↑ ⇧↓ on a row, a page, ⇧⌘U, ⌘F, the reading pane) are posted as
    `actionFailed` (action and reason, the script's own words) for the problem report. Only
    where something should have worked: ⇧⌘U with nothing ticked or open isn't one.
- **`GmailSettingPage.swift`**: reads Gmail's "Desktop notifications": loads `#settings/general`
  in a hidden web view and reads the checked radio of the group the locator finds (Gmail's
  `sx_ten`; else values `^…`/`""`, the row's label and an "off" option); `""` (or the radio
  labelled off) is off; read only, never changed (a redirect to accounts.google.com counts as
  signed out). A content rule list keeps that page from fetching images, media and fonts.
- **`WebKitDataStores.swift`**: the stores. Before a web view has used a store since launch,
  `allCookies()` returns none, so its data records are listed first to make WebKit open it.
- **`CrashWatch.swift`**: MetricKit subscriber; crash diagnostics delivered at a later launch go
  to `ProblemsInteractor`. `AboutTheApp`: version, build and macOS for the report.
- **`SystemAdapters.swift`**: clock, `os.Logger` (`EventLog`; accounts appear as their sidebar
  position; categories `notifications`, `unreadFeed`, `gmailPage`, `pages`), `MemoryPressureWatch`
  (macOS memory warnings → `memoryIsLow`), `NetworkWatch` (offline → online), the feed's ephemeral `URLSession` (no
  cookies or cache of its own, redirects refused), notifications (clicking selects the account;
  shown while MailDesk is in front; plugins' `ScheduledNotices` by date, ids
  `scheduled/<group>/<id>`, the pending ones compared so only changes are added or removed, a
  click handed to the group's handler), Dock badge, links (Chrome if asked), default email app,
  alerts.

### App (`Sources/MailDeskAppKit/`, `Sources/MailDesk/`)

- **`MailDeskMain.swift`** (the `MailDesk` executable): the `@main` app, `MailDeskScenes` with no
  plugins. Everything else is in `MailDeskAppKit`, a library, so MailDesk Pro's executable can
  show the same scenes with its plugins.
- **`Plugin.swift`**: see Plugins below.
- **`MailDeskScenes.swift`**: one `Window` (id `main`) and `Settings` (plus plugins' tabs).
  `AppDelegate` takes `mailto:` Apple Events, starts the coordinator, the update check and
  `CrashWatch`, maps a mouse's back/forward buttons over the page to `goBack`/`goForward`
  (WKWebView ignores them), takes ⌘F in the main window for Gmail's search, and Return for the
  tutorial tip's Next.
  `MenuCommands`: ⌘N, ⇧⌘N, ⌘R, ⌘[ ⌘], ⇧⌘I, ⌥⌘← ⌥⌘→ (newer/older mail), ⇧⌘U (read/unread), ⌘F (search), ⌘L (mail list), ⌃Tab/⌃⇧Tab, ⌘0 ⌘- ⌘= (plugins' screens), ⌘1–9 (sidebar order); all but those as
  `ShortcutsInteractor` has them (`ShortcutKeys.swift`: `KeyCombo` ↔ SwiftUI and `NSEvent`, the
  Shortcuts tab, which records a key with a local key monitor: Esc cancels, Delete removes a
  menu's key; a screen's key may be Delete itself, so there its chip's ✕ removes it).
  The ⌘F monitor follows Search Mail's key. Settings is a `TabView`: General and Shortcuts.
- **`ContentView.swift`**: `NavigationSplitView`; `AccountSidebar`, `WebViewHost` (moves the
  selected account's long-lived web view in, never recreates it), and the toolbar (back/forward,
  problem report "!", notification setup "!", the list's range and ‹ ›, reading pane, Gmail settings, New Message). Without accounts the detail
  is `WelcomeView` (a picture of made-up accounts around the app icon, three lines, Add Account),
  the sidebar folds away and the toolbar keeps only back/forward.
- **`NotificationSetupView.swift`**: the yellow toolbar "!" explains what is off and opens System
  Settings or Gmail's settings at the row (`__mailDeskNav.showNotificationSetting()`).
- **`ProblemReportView.swift`**: the toolbar's speech bubble "!", shown while something didn't
  work or MailDesk crashed last time; its popover lists what and offers Report… (the issue in
  the browser) or Dismiss. Help › Report a Problem… opens a report at any time.
- **`TutorialView.swift`**: the tutorial's tour as popovers beside their controls
  (`.tutorialTip`; Next or Return goes on, a click elsewhere leaves it open; Return is the blue
  button, marked ⏎, on every step that waits for no keys, cards too), the rest as a card over the bottom of the page
  that takes no keys, so the shortcuts it asks for reach the window.
- **`LoadingView.swift`**: the loading cover, with the design system's `DSSpinner`.
- **`DesignSystem/`**: MailDesk's own surfaces in a light and a dark form (Gmail's page has its
  own theme). `Palette`: surfaces from the back (`backdrop`, `surface`, `raised`, `bar`,
  `control`), `edge`, text in three strengths, `primary`/`onPrimary` and `danger`, `success`,
  `warning`. In dark mode each layer is a step lighter than the one under it, edges light and
  text brighter than the system's (the system's colours alone left black on black with grey
  hairlines and faint grey text). The main colour is black and white, not the accent: it sits
  beside mail and the accounts' colours. `DSButtonStyle` (`.dsPrimary` the one action a view
  leads to, `.dsSecondary`, `.dsQuiet`, `.dsDestructive`; small, regular, large),
  `DSIconButtonStyle` (`.dsIcon`, round; both draw a ring in `Palette.focus` around the
  button with the keyboard, or the one Return presses where a key monitor takes Return:
  `dsShowsFocus`), `DSKeyLabel` (a title with its key, "Next J →"), `DSProgressLabel` (a spinner and what goes on
  in the background, at a toolbar's right end; native screens keep what they show while they
  read again, only Gmail's blank loading page is covered), `DSSpinner` (a screen's loading,
  where a view has nothing to show yet: the icon's four colours, `.large` 40 pt or `.regular`
  24 pt; a spinner beside a control or a line of text stays the system's small `ProgressView`,
  as the colours drew more eye than the control at that size),
  `dsCard` (a surface with an edge and a shadow of its shape, not its content: a content
  shadow over tall web views was worked out on every frame), `dsBar`, `dsFloating`. Public:
  plugins' views use them too. New views use these, not the system's bordered or prominent
  buttons or raw colours; system controls stay where they are the system's (Settings forms,
  the sidebar list, the toolbar).

## Plugins (MailDesk Pro)

MailDesk is the free edition. MailDesk Pro is a private package (`../maildesk-pro`, its own
AGENTS.md) that depends on this one's libraries (one product per layer, so its layers keep the
same direction) and adds plugins; nothing of Pro's is in this repository, and nothing here
names a Pro feature. The extension points are generic:

- `MailDeskPlugin` (`Plugin.swift`): `assemble(into:)` registers its services after MailDesk's
  own, `start(_:)` runs at launch after the coordinator, `screens(_:)` and `settingsTabs(_:)`
  add views. `MailDeskLaunch.plugins` is set in the executable's `App.init`, before
  `MailDeskScenes` builds `AppServices`. `MailDeskLaunch.offersUpdates` (set there too) off
  leaves out the update check altogether (not asked, no Settings toggle, no Check for
  Updates…): MailDesk's releases would replace an edition released elsewhere.
- `Screens` (Domain, `AppCoordinator.screens`): a plugin's screen in the detail instead of
  Gmail, with a sidebar row above the accounts (`SidebarItem.screen`), and in the Account
  menu above them, with ⌘0, ⌘- and ⌘= in order (`screenKeys`: on along the number row after
  the accounts' ⌘1–9, so every sidebar row is ⌘ and one key; reserved in `ShortcutRules`). A row may draw the plugin's
  `sidebarDetail` under its title, its own icon (`sidebarIcon(_:)`, a badge on it, say), and a `sidebarPanel`: the screen's own choices (beside its
  view they narrowed it), rows the sidebar draws (`SidebarPanelRow`: headings and boxes, set by
  the plugin as they change), so the arrow keys walk them with the others and Return or Space
  flips a box (`SidebarCursor`). While its screen is shown its row is a `DisclosureGroup`
  unfolded like the selected account's folders (a moment after the group appears; folded at
  once on leaving), folded or not remembered (`foldedSidebarPanels`); otherwise a plain row
  (`SidebarScreens.swift`). (It was a group of its own titled by the plugin, an opaque view
  sized to the room left: a header repeating the row, and out of the keys' reach.) While a
  screen is shown every account is folded, and the menus' actions on the mail (⌘L, ⌘F, ⇧⌘U,
  reload, back, forward, Go to Inbox, the pages: `showsMail`) are off: they acted on a page out
  of sight. ⌘L is the screen's own then (`Screens.goHome`, the view's `screenHomeRequests`:
  its place to start from), and Tab in the sidebar goes on to it (`tabToScreen`). ⌘R (Reload
  Page) is the screen's too: `Screens.reload`, the view's `screenReloadRequests`, to read its
  data again quietly. On either request
  the detail column is made first responder first (`DetailResponder`): the sidebar's outline
  view kept it, and a plugin's `@FocusState` set from the other hosting view did nothing. ⌘0 (⌘-, ⌘=) shows its screen and puts the keyboard on its sidebar row, as ⌘1–9 of the
  account shown do; its row clicked, or Return on it, gives the screen the keyboard
  (`Screens.focus`, the view's `screenFocusRequests`). Choosing an account, a folder or ⌘1–9
  shows the mail again; the account shown, clicked, comes back as it was. The toolbar keeps
  only what isn't Gmail's (not New Message).
- Account screens (`Screens.addAccountScreen`, the plugin's `accountScreens(_:)`,
  `PluginAccountScreen`): a plugin's screen of one account at a time, a row after the
  account's Gmail folders (`SidebarItem.accountScreen`) under the accounts the plugin lists
  (`Screens.list`). Listed with or without Gmail's menu (offline, the selected account still
  unfolds into it). Chosen, its account is selected and the screen shown for it
  (`AppCoordinator.showAccountScreen`, `Screens.shownAccount`); the account stays unfolded
  with the row selected, and the rest is as for screens (the mail's actions off, the
  keyboard on it). Its account or one of its folders clicked shows the mail again.
- `ScheduledNotices` (Domain port, `UserNotificationCenter`): notifications macOS shows at a
  date, in groups; `AppCoordinator.onScheduledNoticeClick(group:)` says what a click does.
- `AppCoordinator.openLink`: a plugin's links go to the browser like links from mail.
  `AppCoordinator.showConversation(threadID:of:)`: a conversation by Gmail's thread id (hex,
  the API's), its account selected and its page at `#inbox/<id>` (a page made for it loads
  there).
- `ActionBarButtons` (Domain, `AppCoordinator.actionBarButtons`; the plugin's
  `actionBarButtons(_:)`): buttons the page script puts into Gmail's own action bar, after its
  read/unread button (`readButton`, sized and coloured like it; `Scripts.gmailActionBar`). Each
  is an id, a title and a 24 × 24 SVG path, all checked (`ActionBarButton`'s init). A press
  posts the conversations it is about (`actionBar`): the ticked rows of every mail list, else
  the conversation open, as Gmail's thread ids (`data-legacy-thread-id`, else
  `thread-f:<decimal>` in hex), filtered by `conversationIDs` (hex, at most 100); none is an
  `actionFailed` (`actionBar: noConversation`). Registered at launch, before the pages are
  made (their script carries the buttons). Only Gmail's action bar: buttons elsewhere in the
  page (beside the list, at its ends) were weighed and dropped as changing Gmail's page more.
- `PluginUnreachablePage` (`unreachablePage(_:)`): what the detail shows instead of an
  account's page that couldn't reach Gmail (else `UnreachableView`: Can't Reach Gmail, Try
  Again). `PagesInteractor.unreachable` holds those accounts: a main page's failed load with
  an offline error (`NetworkFailure.isOffline`) marks it, a commit clears it; selecting it
  again tries again (`retryPage`), and so does the network coming back (`NetworkWatch`, an
  `NWPathMonitor`, → `networkReturned`). Shown only for accounts with a page.
- `ScreenShortcutGroup` (`screenShortcuts(_:)`): a screen's keys, which the user may change in
  Settings › Shortcuts (see `ScreenShortcutsInteractor`). The screen asks
  `ScreenShortcutsInteractor` which shortcut the key pressed is and names its buttons' keys
  from it, not from keys of its own.
- Strings: a plugin's `Localizable.strings` are joined to MailDesk's by Pro's build-app.sh, so
  keys must not repeat MailDesk's (Pro's LocalizationTests check).

Keep these generic and covered here (`ScreensTests`); a Pro feature that needs more adds an
extension point, not its own code.

## Conventions and constraints

- Privacy and security are features (README "Privacy and security"). No analytics, no extra network
  requests (the one exception, the update check, asks GitHub for a version number only after
  the user agreed), no Web Inspector. Gmail's pages are read in two places only, Gmail's menu (folder and
  label names, unread numbers) for the sidebar and the Desktop notifications setting, each in its
  own content world. New mail's sender and subject come only from Gmail's own notifications and
  the unread feed, for Notification Center. Message text is never read, and nothing leaves the Mac. Keep the sandbox entitlements minimal (network client,
  user-selected read-only files, Downloads); a new entitlement needs a clear reason.
- UI and model code is `@MainActor`; WebKit/AppKit callbacks hop back with
  `MainActor.assumeIsolated` or `Task { @MainActor in … }`.
- Comments explain *why*, usually a Gmail, Google or WebKit quirk. Keep them when refactoring.
- Code, comments, commit messages and UI strings are in English.
- **New and changed code must follow swift-format's and SwiftLint's rules**: run
  `./Scripts/format.sh`, then `./Scripts/lint.sh`, which must pass without warnings.
- Formatting and lint: swift-format owns the layout (`.swift-format`: 4 spaces, 120 columns;
  `./Scripts/format.sh`), SwiftLint the rest (`.swiftlint.yml`; its layout rules are off so the
  two never disagree, and `Tests/.swiftlint.yml` allows forced casts and tries and long suites).
  Run format, then `./Scripts/lint.sh`, before committing: CI fails on any warning. Turn a rule
  off for a line only with a reason next to it (`// swiftlint:disable:next force_try` under a
  comment saying why it can't fail). The one-time reformat is in `.git-blame-ignore-revs`
  (`git config blame.ignoreRevsFile .git-blame-ignore-revs`).
- Languages: the UI follows macOS's language order, English where none matches (en, ko, ja,
  zh-Hans, zh-Hant, es, fr, de, it, pt-BR, ru; `CFBundleLocalizations`). The English text is the
  key: SwiftUI literals and `String(localized:)` (Domain, Presentation, Platform) look it up in
  `Resources/Localizations/<lang>.lproj/Localizable.strings`, which `build-app.sh` copies into
  the bundle. A new or changed UI string goes into every file (`LocalizationTests` checks keys
  and format specifiers; interpolations become `%@` / `%lld`, translations may reorder them as
  `%1$@`). Counts have no plural forms: word them so any number reads right. Tests run without
  the files, so they see English. Gmail's folder names, the problem report's issue text and
  the logs aren't translated.
- Gmail and Google sign-in change without notice; title parsing (`GmailTitleParser`), host lists
  (`LinkPolicy`), the user agent, the `GmailNav` probe and the locator's signals and words
  (`PageLocatorScript.swift`) are where things usually need updating. When Gmail changes, the
  `gmailPage` log says which element was missed and by which signals; add a fixture for the new
  markup to `Tests/MailDeskPlatformTests` before changing the locator.
