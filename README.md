# MailDesk for Gmail

[![Build and Test](https://github.com/brannpark/maildesk/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/brannpark/maildesk/actions/workflows/ci.yml)

A Mac app for people who live in Gmail with more than one account.

MailDesk shows the real Gmail website in a native macOS window, with a Mail-style sidebar: every
account sits on the left with its unread count, and the selected account's Gmail folders and
labels appear right under it. Each account keeps its own separate sign-in, so signing out of one
never touches the others.

Project page: [brannpark.github.io/maildesk](https://brannpark.github.io/maildesk)

<p>
  <img src="docs/images/welcome.webp" width="49%" alt="MailDesk's first window: a welcome screen with the app icon, three lines on what it does and an Add Account button">
  <img src="docs/images/accounts.webp" width="49%" alt="The MailDesk window: three accounts in the sidebar with unread counts, the selected account's Gmail folders below it, and Gmail's inbox with a reading pane">
</p>

<sub>First launch, and with three accounts. Screenshots show made-up accounts.</sub>

> MailDesk is an independent project. It is not affiliated with, endorsed by or sponsored by
> Google. Gmail is a trademark of Google LLC.

## Why MailDesk

Mail apps that use POP or IMAP download a copy of every message and keep it on the Mac. With a
large mailbox, or several of them, that copy becomes the problem: it fills the disk, fetching new
mail takes longer and longer, and what you do on one device (read, archive, label) reaches the
others late.

MailDesk keeps Gmail as the only place your mail lives. Each account is the real Gmail website in
its own web view, with its own sign-in, so there is nothing to download, copy or keep in sync.
Around it MailDesk adds what a browser tab lacks: a native sidebar, Mac-style
[keyboard shortcuts](#keyboard-shortcuts) that make MailDesk usable without a mouse, and new
mail in macOS's Notification Center and on the Dock.

```mermaid
flowchart LR
    subgraph Google["Google: the only copy of your mail"]
        GA[("Gmail<br>account A")]
        GB[("Gmail<br>account B")]
    end
    subgraph App["MailDesk on your Mac"]
        SB["Native sidebar<br>accounts, folders, unread counts"]
        WA["Gmail web page, account A<br>its own sign-in and data"]
        WB["Gmail web page, account B<br>its own sign-in and data"]
    end
    subgraph Mac["macOS"]
        KB["Keyboard"]
        NC["Notification Center<br>and Dock badge"]
    end
    GA <-->|live, nothing copied| WA
    GB <-->|live, nothing copied| WB
    WA -->|menu and counts| SB
    WB -->|menu and counts| SB
    KB -->|Mac-style shortcuts| App
    WA -->|new mail| NC
    WB -->|new mail| NC
```

**What this gives you**

- **No mailbox on the Mac.** However large your mailboxes grow, MailDesk doesn't store them, so
  they never fill the disk.
- **Nothing to fetch or sync.** An account shows what Gmail has right now. Reading, archiving and
  labelling happen in Gmail itself, so your phone and the web see them at once.
- **All of Gmail.** Search, filters, labels, categories and everything else work as on the web,
  because it is the web.
- **Keyboard only, if you like.** Switch accounts, move through the sidebar and the mail list,
  open, select, mark and search mail without a mouse, even on keyboards without arrow keys.
- **Notifications from macOS.** New mail of every account arrives in Notification Center, and
  the Dock shows the unread count.

**What it gives up**

- **No offline mail.** MailDesk keeps no copy of your messages, so without an internet
  connection you can't read, search or write mail.
- **Gmail only**, and its features follow Gmail's web page: when Google changes the page, a
  MailDesk feature may need an update (Gmail itself keeps working).

## Features

### Accounts

- **Several accounts, one window.** Switch with a click, ⌘1–⌘9 (in sidebar order) or ⌃Tab and
  ⌃⇧Tab. Drag accounts to reorder them.
- **Separate sign-ins.** Every sidebar entry is one Google account with its own cookies and data.
  Google's "Add another account" opens MailDesk's Add Account instead, so each account can be
  signed out on its own.
- **Safer sign-in.** Add Account (⇧⌘N) opens a separate sign-in window whose address bar always
  shows which site you're on, with a lock only for verified secure connections. Click the lock to
  see the certificate.
- Right-click an account to rename it, sign out of it or remove it.

### Sidebar

- **Folders and labels in the sidebar.** Gmail's own left menu moves into the native sidebar,
  under the selected account, with unread numbers. Click the chevron to fold them away. If Gmail's
  layout ever isn't recognized, Gmail's menu simply stays on the page. (Can be turned off in
  Settings.)
- **Unread counts** per account, the total above the list and on the Dock icon, also for accounts
  you aren't looking at.

### New mail

- **Notifications** in Notification Center, each naming the account the mail came to. Click one
  to go to that account.
- Notifications come from Gmail's own **Desktop notifications** (sender and subject), so they
  follow that setting for each account: new mail, important mail only, or none. Accounts whose
  page MailDesk has closed to save memory are checked every minute instead, and notify about mail
  that arrived since (any new mail: the check can't tell which mail Gmail marks important).
- **Setup check.** If macOS blocks MailDesk's notifications, or an account has Gmail's desktop
  notifications off, a yellow **!** in the toolbar says what to change and takes you to the right
  place: System Settings, or the setting itself in that account's Gmail settings. MailDesk also
  tells you once at launch (you can turn that reminder off).

### Reading and writing

- **Mail by keyboard alone**, also on keyboards without arrow keys: move through folders and
  conversations, open and scroll them, tick, select and search (see
  [Keyboard shortcuts](#keyboard-shortcuts)). The conversation that has the keyboard is outlined.
  Help › Keyboard Shortcuts Tutorial has you try each key; Help › MailDesk Tour shows the
  controls.
- **Reading pane control** in the toolbar: no split, right of the inbox or below it.
- **Gmail settings** from the toolbar's gear button.
- **New Message** (⌘N) opens in its own window (or in the main window, if you prefer).
- **Email links** (`mailto:`) open a new Gmail message once MailDesk is your default email app
  (Settings has a button for that).
- **Links in messages** open in your default browser, or in Google Chrome if you choose.
- **Attachments** go to your Downloads folder and are shown in Finder.

### Window

- **Follows Gmail's theme**: the window turns light or dark with the account's Gmail theme.
- Back and forward from the toolbar, ⌘[ ⌘], a trackpad swipe or a mouse's side buttons.
  ⌘R reloads, ⇧⌘I goes to the inbox.
- **Easy on memory.** A Gmail page can take a gigabyte of memory, so only the three most recently
  used accounts keep their page open. The others are checked for new mail every minute.

## Keyboard shortcuts

Help › Keyboard Shortcuts Tutorial walks through most of these (Help › MailDesk Tour shows the controls).
The menus' shortcuts can be changed in Settings › Shortcuts (each can go back to MailDesk's own,
or all at once); ⌘1–⌘9 and the keys in the mail list stay as they are.

**Accounts and window**

| Keys | Action |
| --- | --- |
| ⌘1 – ⌘9 | Go to an account (in sidebar order); the keyboard goes to its mail list. The account shown's own number moves the keyboard to the sidebar |
| ⌃Tab / ⌃⇧Tab | Next / previous account |
| ⇧⌘N | Add Account |
| ⌘N | New Message |
| ⌘[ / ⌘] | Back / forward |
| ⌘R | Reload the page |
| ⇧⌘I | Go to the inbox |

**Sidebar**

| Keys | Action |
| --- | --- |
| ↑ / ↓ (or J / K, ⌃N / ⌃P) | Move between folders without opening them |
| Return | Open the folder highlighted (without a highlight, the one selected); the keyboard goes on to its first conversation |
| Esc | Hide the highlight |

**Mail list**

| Keys | Action |
| --- | --- |
| ⌘L | Go to the mail list (from anywhere), on the conversation selected before or the first |
| J / K (or ↓ / ↑, ⌃N / ⌃P) | Next / previous conversation (the one beside the list follows) |
| Return or O | Open the conversation the keyboard is on |
| Space / ⇧Space | Scroll the conversation shown beside the list a page down / up |
| X | Tick or untick the conversation the keyboard is on |
| ⇧J / ⇧K (or ⇧↓ / ⇧↑) | Tick the conversations below / above too (going back unticks them); others are unticked |
| ⇧⌘↓ / ⇧⌘↑ | The same, keeping the conversations ticked before |
| ⌘A | Select every conversation on the page (in an open message: its text) |
| Esc | Clear the selection |
| ⌥⌘→ / ⌥⌘← | Older / newer mail (Gmail's next / previous page) |
| ⇧⌘U | Mark as read, or as unread |
| ⌘F | Search mail, wherever the keyboard is |

Gmail's own keyboard shortcuts (on in Gmail's settings) work too; where they share a key with
MailDesk's (J, K, O, X, Return), MailDesk's act, in the same way. The letter keys also work
with an input method that types other letters (Korean, for example).

## Requirements

macOS 14 Sonoma or later on a Mac with Apple silicon.

MailDesk is developed and tested on macOS 26 Tahoe. macOS 14 and 15 are supported but haven't
been tried on a real Mac yet: if something doesn't work there, please
[open an issue](https://github.com/brannpark/maildesk/issues/new/choose) and say which macOS
version you use.

## Install

1. Download [`MailDesk.dmg`](https://github.com/brannpark/maildesk/releases/latest/download/MailDesk.dmg)
   from the [latest release](../../releases/latest).
2. Open it and drag MailDesk onto the Applications folder, then open MailDesk from Applications.
3. macOS warns that it can't check MailDesk for malicious software. Choose **Done**, open
   **System Settings → Privacy & Security**, scroll down and choose **Open Anyway** for MailDesk,
   then confirm.

MailDesk is signed locally but not notarized by Apple, so macOS asks this once.

On first launch MailDesk asks to send notifications; allow it to hear about new mail.

## Use MailDesk instead of Mail

MailDesk works fine beside Mail or another email app. If you'd rather have MailDesk be your only
email app, so that new mail isn't announced twice and email links open in Gmail:

1. **Make MailDesk the default email app**: MailDesk › Settings › General › Make MailDesk the
   Default Email App. Email links (`mailto:`) then open a new Gmail message in MailDesk.
2. **Stop Mail from getting your Gmail**: System Settings › Internet Accounts, choose each Google
   account and turn off **Mail** (leave Contacts and Calendars on if you use them). Accounts added
   in Mail itself are under Mail › Settings › Accounts: turn off **Enable this account** or remove
   the account. Your mail stays in Gmail; only Mail's copy on this Mac goes.
3. **Stop Mail's notifications and badge**: System Settings › Notifications › Mail, turn off
   **Allow notifications**. Remove Mail from the Dock (right-click › Options › Remove from Dock)
   and from System Settings › General › Login Items & Extensions if it's there. Mail comes with
   macOS and can't be deleted, but it does nothing while it isn't open.
4. **Another email app** (Outlook, Spark and the like): remove the Gmail accounts from it, or turn
   off its notifications, and take it out of Login Items.
5. **Let MailDesk tell you about new mail**:
   - Allow MailDesk's notifications.
   - Turn on Desktop notifications in each account's Gmail settings. Until both are on, a yellow
     **!** in MailDesk's toolbar says what's missing.
   - Add MailDesk to System Settings › General › Login Items & Extensions › Open at Login.
   - MailDesk notifies only while it's running: hide it (⌘H) rather than quitting it.

Worth knowing before you switch:

- Mail isn't kept on your Mac: without a connection there is nothing to read, and Spotlight
  doesn't find your mail. Search in Gmail (⌘F) instead.
- The Share menu's **Mail** item belongs to Mail and still opens it. To send a file, attach it to
  a new message in MailDesk (⌘N).
- To go back, turn **Mail** on again in Internet Accounts; Mail downloads your mail again.

## Privacy and security

- MailDesk talks only to Google: the Gmail and Google sign-in pages you see, and Gmail's unread
  feed for accounts that aren't open. There are no analytics, no tracking and no other servers,
  with one exception you choose:
- Update checks are off until you agree (MailDesk asks once; Settings changes it). When on,
  MailDesk asks GitHub once a day for the latest release's version number, with nothing about
  you, your accounts or your mail. A new version opens its download page in your browser.
- Each account's cookies and data live in a separate WebKit store inside MailDesk's sandbox.
  Signing out clears it; removing an account deletes it.
- MailDesk reads two things from Gmail: the left menu (folder and label names and their unread
  numbers), to show it in the sidebar, and whether Gmail's Desktop notifications setting is on,
  to tell you when it's off. Both stay on your Mac. MailDesk never changes your Gmail settings.
- For notifications MailDesk gets the sender and subject of new mail, from Gmail's own desktop
  notifications or, for accounts that aren't open, from Gmail's unread feed. They go only to
  Notification Center. Message text isn't read.
- Links in messages open in your browser, not inside the app.
- The app runs in the macOS App Sandbox with network access, read access to files you choose to
  attach, and write access to Downloads. Web Inspector is disabled.

## Build from source

Requires Xcode 26 or later.

```sh
./build-app.sh            # builds build/MailDesk.app
./install.sh              # builds, then installs into /Applications and reopens it
./install.sh --user       # the same into ~/Applications (--skip-build installs the last build)
./Scripts/make-dmg.sh     # packs the last build into MailDesk.dmg (installs dmgbuild under build/)
```

`swift build` alone only checks that it compiles: notifications, email links and the sandbox need
the signed app bundle that `build-app.sh` assembles.

## License

[MIT with the Commons Clause](LICENSE): use MailDesk anywhere, at home or at work, and change
and share it freely, but don't sell it or a product or service built mainly on it. Because of
that one condition it is source available rather than open source in the OSI sense.

Pull requests aren't accepted; problems and suggestions are welcome as issues
([CONTRIBUTING.md](CONTRIBUTING.md)).
