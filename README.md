# MailDesk for Gmail

A Mac app for people who live in Gmail with more than one account.

MailDesk shows the real Gmail website in a native macOS window, with a Mail-style sidebar: every
account sits on the left with its unread count, and the selected account's Gmail folders and
labels appear right under it. Each account keeps its own separate sign-in, so signing out of one
never touches the others.

> MailDesk is an independent project. It is not affiliated with, endorsed by or sponsored by
> Google. Gmail is a trademark of Google LLC.

## Features

- **Several accounts, one window.** Switch with a click, ⌘1–⌘9 or ⌃Tab. Drag to reorder.
- **Folders and labels in the sidebar.** Gmail's own left menu moves into the native sidebar.
  If Gmail's layout ever isn't recognized, Gmail's menu simply stays where it was.
- **Unread counts** per account in the sidebar and in total on the Dock icon, also for accounts
  you aren't looking at.
- **Notifications** in Notification Center for new mail. Click one to go to its account.
- **Reading pane control** in the toolbar (no split, right or below the inbox).
- **Safer sign-in.** Adding an account opens a separate sign-in window whose address bar always
  shows which site you're on, with a lock only for verified secure connections.
- **Follows Gmail's theme**: the window turns light or dark with the account's Gmail theme.
- **Email links** (`mailto:`) open a new Gmail message, if you make MailDesk your default email app.
- **Attachments** go to your Downloads folder.
- Back and forward from the toolbar, ⌘[ ⌘], a trackpad swipe or a mouse's side buttons.

## Requirements

macOS 26 or later on a Mac with Apple silicon.

## Install

1. Download `MailDesk.zip` from the [latest release](../../releases/latest) and unzip it.
2. Move `MailDesk.app` to your Applications folder.
3. The first time, open it with a right-click (or Control-click) → **Open**, then **Open** again.

MailDesk is signed locally but not notarized by Apple, so macOS warns about it the first time.
If macOS only offers to move it to the Trash, open **System Settings → Privacy & Security** and
choose **Open Anyway** for MailDesk.

## Privacy and security

- MailDesk talks only to Google: the Gmail and Google sign-in pages you see, and Gmail's unread
  feed for accounts that aren't open. There are no analytics, no tracking and no other servers.
- Each account's cookies and data live in a separate WebKit store inside MailDesk's sandbox.
  Removing an account deletes its store.
- MailDesk reads two things from Gmail: the left menu (folder and label names and their unread
  numbers), to show it in the sidebar, and whether Gmail's Desktop notifications setting is on,
  to tell you when it's off. Both stay on your Mac. Your messages aren't read, and MailDesk never
  changes your Gmail settings.
- Links in messages open in your browser, not inside the app.
- The app runs in the macOS App Sandbox with network access, read access to files you choose to
  attach, and write access to Downloads.

## Build from source

Requires Xcode 26 or later.

```sh
./build-app.sh       # builds build/MailDesk.app and MailDesk.zip
./install.sh         # builds and installs into /Applications (--user for ~/Applications)
```

## License

[MIT](LICENSE)
