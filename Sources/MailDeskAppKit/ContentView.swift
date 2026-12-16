import AppKit
import MailDeskDomain
import MailDeskPlatform
import MailDeskPresentation
import SwiftUI
import WebKit

/// The views the window is made of, and the selected account's page.
@MainActor
struct WindowModels {
    let window: MainWindowViewModel
    let sidebar: SidebarViewModel
    let readingPane: ReadingPaneViewModel
    let pager: PagerViewModel
    let setup: NotificationSetupViewModel
    let problems: ProblemReportViewModel
    let tutorial: TutorialViewModel
    /// Plugins' screens' views, by `Screen.id`.
    let screenViews: [String: AnyView]
    /// What plugins draw under their screens' sidebar rows, by `Screen.id`.
    let screenDetails: [String: AnyView]
    /// What plugins draw under their screens' rows while shown, by `Screen.id`.
    let screenPanels: [String: SidebarPanel]
}

/// Mail-style window: accounts (and the selected account's Gmail folders) on the left, the
/// selected account's Gmail page on the right.
struct ContentView: View {
    let models: WindowModels
    @ObservedObject private var model: MainWindowViewModel
    @State private var columns = NavigationSplitViewVisibility.all
    @FocusState private var sidebarFocused: Bool

    init(models: WindowModels) {
        self.models = models
        model = models.window
    }

    private var session: WebSession? { model.selectedPage as? WebSession }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            AccountSidebar(
                model: models.sidebar, tutorial: models.tutorial, screenDetails: models.screenDetails,
                screenPanels: models.screenPanels,
                focused: $sidebarFocused,
                focusRequests: model.sidebarFocusRequests
            )
            .navigationSplitViewColumnWidth(min: 220, ideal: 270, max: 380)
        } detail: {
            detail
                .navigationTitle(model.title)
                .toolbar { toolbar }
        }
        // An empty sidebar only repeats the welcome screen's Add Account: fold it away until
        // there is an account, then bring it back.
        .onAppear { if !model.hasAccounts { columns = .detailOnly } }
        // ⌘1–9 of the account shown: the keyboard goes to the sidebar, on the folder shown
        // (arrows walk the folders).
        .onChange(of: model.sidebarFocusRequests) {
            if columns == .detailOnly { withAnimation { columns = .all } }
            sidebarFocused = true
        }
        // ⌘1–9 to another account: the keyboard goes to its mail list, once `WebViewHost` has
        // moved its web view into the window (the next turn of the run loop). A page still
        // loading takes it when its list is drawn.
        .onChange(of: model.mailListFocusRequests) {
            DispatchQueue.main.async { session?.focusMailList() }
        }
        .onChange(of: model.hasAccounts) { _, hasAccounts in
            withAnimation { columns = hasAccounts ? .all : .detailOnly }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if !model.hasAccounts {
            WelcomeView { model.addAccount() }
        } else if let screen = model.shownScreen {
            models.screenViews[screen.id]
        } else {
            WebViewHost(session: session)
                .overlay {
                    if let session {
                        PageLoadingCover(model: LoadingCoverViewModel(loading: session.loading))
                            .id(session.accountID)
                    }
                }
                .overlay(alignment: .bottom) {
                    TutorialCard(model: models.tutorial)
                        .animation(.snappy, value: models.tutorial.showsCard)
                }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            if let session, model.shownScreen == nil {
                HistoryButtons(model: model, history: session.history)
                    .tutorialTip(.history, models.tutorial)
            }
        }
        // Without accounts these have nothing to act on; the welcome screen says what to do.
        if model.hasAccounts {
            ToolbarItem(placement: .primaryAction) {
                ProblemReportButton(model: models.problems)
            }
            ToolbarItem(placement: .primaryAction) {
                NotificationSetupButton(setup: models.setup)
            }
        }
        // Gmail's own controls, not over a plugin's screen.
        if model.hasAccounts, model.shownScreen == nil {
            ToolbarItem(placement: .primaryAction) {
                PagerControl(model: models.pager)
            }
            ToolbarItem(placement: .primaryAction) {
                ReadingPaneControl(model: models.readingPane)
                    .tutorialTip(.readingPane, models.tutorial)
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.showAllSettings()
                } label: {
                    Label("Gmail Settings", systemImage: "gearshape")
                }
                .help("Gmail Settings")
                .tutorialTip(.gmailSettings, models.tutorial)
                .disabled(!model.hasSelectedPage)
            }
        }
        // Not over a plugin's screen either: it has its own actions (a calendar's New Event).
        if model.hasAccounts, model.shownScreen == nil {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.compose()
                } label: {
                    Label("New Message", systemImage: "square.and.pencil")
                }
                .help("New Message (⌘N)")
                .tutorialTip(.compose, models.tutorial)
                .disabled(!model.hasSelectedPage)
            }
        }
    }
}

/// Back and forward for the selected account's page, like Safari's.
struct HistoryButtons: View {
    let model: MainWindowViewModel
    @ObservedObject var history: PageHistory

    var body: some View {
        ControlGroup {
            Button {
                model.goBack()
            } label: {
                Label("Back", systemImage: "chevron.backward")
            }
            .help("Back (⌘[)")
            .disabled(!history.canGoBack)
            Button {
                model.goForward()
            } label: {
                Label("Forward", systemImage: "chevron.forward")
            }
            .help("Forward (⌘])")
            .disabled(!history.canGoForward)
        }
        .controlGroupStyle(.navigation)
    }
}

/// Where the mail list is among its pages, and the next page of newer or older mail (Gmail's
/// pager, as in Gmail: newer on the left). Only while a paged list is shown.
struct PagerControl: View {
    @ObservedObject var model: PagerViewModel

    var body: some View {
        if model.pager != nil {
            HStack(spacing: 6) {
                if !model.range.isEmpty {
                    Text(model.range)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
                ControlGroup {
                    Button {
                        model.showNewer()
                    } label: {
                        Label("Newer Mail", systemImage: "chevron.left")
                    }
                    .help("Newer Mail (⌥⌘←)")
                    .disabled(!model.canShowNewer)
                    Button {
                        model.showOlder()
                    } label: {
                        Label("Older Mail", systemImage: "chevron.right")
                    }
                    .help("Older Mail (⌥⌘→)")
                    .disabled(!model.canShowOlder)
                }
                .controlGroupStyle(.navigation)
            }
            .padding(.leading, 10)
        }
    }
}

/// Gmail's reading pane layout, picked in Gmail's quick settings in view of the user.
struct ReadingPaneControl: View {
    @ObservedObject var model: ReadingPaneViewModel

    var body: some View {
        Picker(
            "Reading Pane",
            selection: Binding(
                get: { model.current },
                set: { pane in if let pane { Task { await model.apply(pane) } } }
            )
        ) {
            ForEach(ReadingPane.allCases, id: \.self) { pane in
                Label(pane.title, systemImage: pane.icon).tag(Optional(pane))
            }
        }
        .pickerStyle(.segmented)
        .labelStyle(.iconOnly)
        .help("Reading Pane")
        .disabled(!model.isEnabled)
    }
}

/// Mail-style sidebar (see `SidebarViewModel`). Unread counts and the menu are observed here
/// only, so page updates don't re-render the web view column.
struct AccountSidebar: View {
    @ObservedObject var model: SidebarViewModel
    let tutorial: TutorialViewModel
    let screenDetails: [String: AnyView]
    let screenPanels: [String: SidebarPanel]
    /// The keyboard is in the list (⌘1–9 puts it there).
    var focused: FocusState<Bool>.Binding
    /// The row the arrow keys are on, filled; Return opens it. The arrows don't select (each
    /// folder would load as they pass), so this is kept apart from the selection; nil starts
    /// from the selected row.
    @State private var cursor: SidebarItem?
    /// ⌘1–9 of the account shown put the keyboard here on the row selected: the cursor follows the selection (an
    /// account's folders arrive after it) until an arrow moves it, so Return opens that folder
    /// and takes the keyboard on to its mail.
    @State private var cursorOnSelection = false
    /// Counts ⌘1–9 of the account shown (`MainWindowViewModel.sidebarFocusRequests`).
    let focusRequests: Int
    @State private var newName = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Accounts drawn as a disclosure group (unfolded, or folding away), and those unfolded.
    /// The model's changes (a selection, Gmail's menu arriving) come outside any animation, and
    /// a sidebar List animates rows only through a disclosure group expanding inside
    /// `withAnimation`: rows inserted or removed in a flat list, or by a custom style, just jump.
    /// So the view keeps its own copy and moves it with an animation.
    @State private var grouped: Set<UUID> = []
    @State private var expanded: Set<UUID> = []
    /// The list's height not taken by its rows (negative when they overflow), and the shown
    /// Where the list ends (less its bottom inset), the shown screen's panel is and the last
    /// row ends, in the window: what the panel may take (`panelRoom`) without pushing the rows
    /// under it out of sight.
    @State private var listBottom: CGFloat = 0
    @State private var panelFrame: CGRect = .zero
    @State private var lastRowBottom: CGFloat = 0
    @State private var panelRoom: CGFloat?
    /// Rows added to a group already unfolded don't animate either, and Gmail's menu reports
    /// its system folders first and the labels a moment later. So a group unfolds once its
    /// folders have held still for `settle` (at most `longestWait` after it was due).
    @State private var folderCounts: [UUID: Int] = [:]
    @State private var foldersChanged: [UUID: Date] = [:]
    @State private var dueSince: [UUID: Date] = [:]
    @State private var recheck: Task<Void, Never>?
    private static let settle: TimeInterval = 0.5
    private static let longestWait: TimeInterval = 2
    /// How groups fold and unfold; `foldTime` is a little longer than it takes.
    private static let fold = Animation.easeInOut(duration: 0.25)
    private static let foldTime: TimeInterval = 0.3
    /// Switching accounts: from the fold, done at once, to the unfolding (a frame or so apart).
    private static let switchPause: TimeInterval = 0.05

    var body: some View {
        let groups = model.groups
        List(selection: selection) {
            screensSection
            Section {
                ForEach(groups) { group in
                    groupView(group)
                        .background { lastRowWatch(group, groups) }
                }
                .onMove { model.moveAccounts(from: $0, to: $1) }
            } header: {
                HStack {
                    Text("Accounts")
                    Spacer()
                    if let total = model.totalUnread {
                        Text(total).monospacedDigit()
                    }
                }
                // Sidebar section headers get a leading inset but almost none on the trailing side.
                .padding(.trailing, 10)
            }
        }
        .listStyle(.sidebar)
        .modifier(
            ListEnd { bottom in
                listBottom = bottom
                measurePanelRoom()
            }
        )
        .tutorialTip(.accounts, tutorial, arrowEdge: .trailing)
        .focused(focused)
        .onKeyPress(phases: .down) { press in
            keyPressed(press, rows: rowsInOrder(groups))
        }
        // Esc: the cursor goes away, the keyboard stays in the list (as before the arrows).
        .onKeyPress(.escape) {
            guard keyboardRow != nil else { return .ignored }
            clearCursor()
            return .handled
        }
        .onChange(of: focused.wrappedValue) { if !focused.wrappedValue { clearCursor() } }
        .onChange(of: focusRequests) {
            cursor = nil
            cursorOnSelection = true
        }
        .onAppear { follow(groups, animated: false) }
        .onChange(of: groups.map { "\($0.id)\($0.isFoldable)\($0.isExpanded)" }) {
            follow(model.groups, animated: !reduceMotion)
        }
        .onChange(of: groups.map { "\($0.id):\($0.folders.count)" }) {
            follow(model.groups, animated: !reduceMotion)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                Button {
                    model.addAccount()
                } label: {
                    Label("Add Account", systemImage: "plus")
                }
                .buttonStyle(.glass)
                .help("Add Account (⇧⌘N)")
                .tutorialTip(.addAccount, tutorial, arrowEdge: .top)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .alert(
            "Rename Account",
            isPresented: Binding(
                get: { model.renaming != nil },
                set: { shown in if !shown { model.cancelRename() } }
            ), presenting: model.renaming
        ) { rename in
            TextField(rename.placeholder, text: $newName)
            Button("Rename") { model.commitRename(newName) }
            Button("Cancel", role: .cancel) { model.cancelRename() }
        } message: { _ in
            Text("Leave it empty to show the address.")
        }
        .onChange(of: model.renaming) { _, rename in
            if let rename { newName = rename.initialText }
        }
    }

    /// Only a click or a key press counts as the user's choice; the List also moves its
    /// selection by itself when rows change.
    private var selection: Binding<SidebarItem?> {
        Binding(
            get: { model.selection },
            set: { item in
                let event = NSApp.currentEvent
                let byUser = event.map { [.leftMouseDown, .leftMouseUp, .keyDown].contains($0.type) } ?? false
                if byUser { clearCursor() }
                model.select(item, byUser: byUser)
            })
    }

    /// The keyboard's row while the list has the keyboard: filled like the selection (its
    /// colour, lighter), the same size: the sidebar's selection is inset 10 pt on either side,
    /// the row's full height, with 8 pt corners (measured on macOS 26). A row background,
    /// not an overlay: an overlay takes the size of the row's content.
    @ViewBuilder
    private func cursorFill(_ item: SidebarItem) -> some View {
        if focused.wrappedValue && keyboardRow == item {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .selectedContentBackgroundColor).opacity(0.3))
                .padding(.horizontal, 10)
        }
    }

    /// Unfolds what the model unfolds. An account that is no longer foldable (another one was
    /// selected) is still drawn as a group until it has folded, then becomes a plain row again,
    /// without the disclosure triangle.
    private func follow(_ groups: [SidebarViewModel.AccountGroup], animated: Bool) {
        // Noted here, not only on the count's own change: the two onChange calls come in either
        // order, and the folders first appear with the menu's status, before its items.
        let now = Date()
        for group in groups where folderCounts[group.id] != group.folders.count {
            folderCounts[group.id] = group.folders.count
            foldersChanged[group.id] = now
        }
        let foldable = Set(groups.filter(\.isFoldable).map(\.id))
        var target = Set(groups.filter(\.isExpanded).map(\.id))
        guard animated else {
            grouped = foldable
            expanded = target
            return
        }
        // Groups about to unfold whose folders are still arriving wait a little.
        dueSince = dueSince.filter { target.contains($0.key) && !expanded.contains($0.key) }
        var wait: TimeInterval = 0
        for id in target.subtracting(expanded) {
            let due = dueSince[id] ?? now
            dueSince[id] = due
            let still = Self.settle - now.timeIntervalSince(foldersChanged[id] ?? .distantPast)
            let left = min(still, Self.longestWait - now.timeIntervalSince(due))
            if left > 0 {
                target.remove(id)
                wait = max(wait, left)
            }
        }
        // One account folding while another unfolds (switching accounts) left a row of the one
        // folding drawn over the other's, its selected folder, for good: rows removed and
        // inserted in one animation. So the fold goes first and the other unfolds after it.
        // Switching, the fold isn't animated: waiting for it before the unfolding felt slow
        // (⌘1–9 several times in a row), so the one goes at once and the other unfolds a
        // moment later, in an update of its own.
        let later = expanded.subtracting(target).isEmpty ? [] : target.subtracting(expanded)
        target.subtract(later)
        if !later.isEmpty {
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                expanded = target
                grouped = foldable.subtracting(later).union(expanded)
            }
        } else {
            grouped.formUnion(foldable)
            withAnimation(Self.fold) {
                expanded = target
            }
        }
        // Once nothing moves any more: groups folded away become plain rows again (a change to
        // the list's structure, which mid-animation also left rows drawn over each other), and
        // what waited unfolds. A timer, not the animation's completion: that one isn't called
        // every time, and an account was then left folded, or without its disclosure triangle.
        recheck?.cancel()
        let pause = max(wait, later.isEmpty ? Self.foldTime : Self.switchPause)
        let again = wait > 0 || !later.isEmpty
        recheck = Task { @MainActor in
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled else { return }
            // What waited goes first; the rows wait for the last timer, after it has moved.
            if again { return follow(model.groups, animated: !reduceMotion) }
            // Read again: the selection may have moved on meanwhile.
            let keep = Set(model.groups.filter(\.isFoldable).map(\.id))
            grouped = grouped.filter { keep.contains($0) || expanded.contains($0) }
        }
    }

    @ViewBuilder
    private func groupView(_ group: SidebarViewModel.AccountGroup) -> some View {
        if grouped.contains(group.id) {
            DisclosureGroup(
                isExpanded: Binding(
                    get: { expanded.contains(group.id) },
                    set: { model.showFolders($0, of: group.id) }
                )
            ) {
                ForEach(group.folders) { folder in
                    mailboxRow(folder)
                        .listRowBackground(cursorFill(folder.item))
                        .tutorialTip(
                            .folders, tutorial, arrowEdge: .trailing, when: folder.id == group.folders.first?.id
                        )
                        .tag(folder.item)
                        .moveDisabled(true)
                }
            } label: {
                accountRow(group.account)
                    .listRowBackground(cursorFill(.account(group.id)))
                    .tag(SidebarItem.account(group.id))
                    .contextMenu { menu(for: group.account) }
            }
        } else {
            // The selected account without Gmail's folders listed: the folders tip says why here.
            accountRow(group.account)
                .listRowBackground(cursorFill(.account(group.id)))
                .tutorialTip(.folders, tutorial, arrowEdge: .trailing, when: isSelected(group.id))
                .tag(SidebarItem.account(group.id))
                .contextMenu { menu(for: group.account) }
        }
    }

    private func isSelected(_ id: UUID) -> Bool {
        switch model.selection {
        case .account(let selected), .mailbox(let selected, _): selected == id
        case .screen, nil: false
        }
    }

    /// Room between the selected account's disclosure triangle and its avatar (the list leaves
    /// about 2 pt); every account row and folder steps in by it, so they stay lined up.
    private static let accountInset: CGFloat = 4

    private func mailboxRow(_ row: SidebarViewModel.MailboxRow) -> some View {
        HStack(spacing: 6) {
            Label(row.name, systemImage: row.icon)
                .lineLimit(1)
                // Indented under the account's name; nested labels step in further.
                .padding(.leading, Self.accountInset + 22 + CGFloat(row.depth) * 14)
            Spacer(minLength: 4)
            UnreadBadge(text: row.unread)
        }
    }

    @ViewBuilder
    private func accountRow(_ row: SidebarViewModel.AccountRow) -> some View {
        if row.isAwaitingAddress {
            awaitingRow
        } else {
            signedInRow(row)
        }
    }

    /// Just signed in, before Gmail's page has shown the address: the row's shape, without text.
    private var awaitingRow: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(.quaternary)
                .frame(width: 30, height: 30)
                .padding(.trailing, 4)
            VStack(alignment: .leading, spacing: 1) {
                Text("Account name")
                Text("someone@gmail.com").font(.caption)
            }
            .redacted(reason: .placeholder)
            Spacer(minLength: 4)
        }
        .padding(.leading, Self.accountInset)
        .phaseAnimator([false, true]) { row, dim in
            row.opacity(dim ? 0.45 : 1)
        } animation: { _ in
            .easeInOut(duration: 0.8)
        }
        .accessibilityElement()
        .accessibilityLabel("New account, loading")
    }

    private func signedInRow(_ row: SidebarViewModel.AccountRow) -> some View {
        HStack(spacing: 6) {
            AccountAvatar(initial: row.initial, colorIndex: row.colorIndex, label: row.name, size: 30)
                .padding(.trailing, 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name)
                    .fontWeight(row.isBold ? .semibold : .regular)
                    .lineLimit(1)
                Text(row.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let reason = row.menuUnavailableReason {
                    Text("Gmail menu shown in page")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .help("\(reason). Gmail's own menu stays visible.")
                }
            }
            // The disclosure triangle lines up with the label's first baseline, the name, high
            // above the avatar's middle. Moved so the triangle (centred about 4 pt above the
            // baseline) sits at the row's middle.
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            Spacer(minLength: 4)
            UnreadBadge(text: row.unread)
        }
        .padding(.vertical, 3)
        .padding(.leading, Self.accountInset)
        .help(row.help)
    }

    @ViewBuilder
    private func menu(for row: SidebarViewModel.AccountRow) -> some View {
        Button("Rename…") { model.beginRename(row.id) }
        Button("Sign Out…") { model.signOut(row.id) }
        Divider()
        Button("Move Up") { model.moveUp(row.id) }
            .disabled(!row.canMoveUp)
        Button("Move Down") { model.moveDown(row.id) }
            .disabled(!row.canMoveDown)
        Divider()
        Button("Remove Account…", role: .destructive) { model.remove(row.id) }
    }
}

/// An unread count at a sidebar row's trailing edge. Drawn here rather than with `.badge`, so
/// the counts of account rows (inside a disclosure group's label or not) and folder rows line up
/// and look the same.
struct UnreadBadge: View {
    let text: String?

    var body: some View {
        if let text {
            Text(text)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// The account's initial on a coloured disc (`AvatarStyle`).
struct AccountAvatar: View {
    let initial: String
    let colorIndex: Int
    let label: String
    let size: CGFloat

    private static let palette: [Color] = [.red, .orange, .green, .teal, .blue, .indigo, .purple, .pink, .brown, .cyan]

    /// The account's colour, also for plugins' views (`AccountColor`).
    static func color(_ index: Int) -> Color { palette[index % palette.count] }

    var body: some View {
        ZStack {
            Circle().fill(Self.color(colorIndex))
            Text(initial)
                .font(.system(size: size * 0.45, weight: .medium))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityLabel(label)
    }
}

/// Puts the selected account's web view in the detail column. Web views live in their
/// sessions, not here, so switching accounts moves an existing page instead of reloading it.
struct WebViewHost: NSViewRepresentable {
    let session: WebSession?

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ host: NSView, context: Context) {
        let current = host.subviews.first
        guard let webView = session?.webView else {
            current?.removeFromSuperview()
            return
        }
        guard current !== webView else { return }
        current?.removeFromSuperview()
        webView.removeFromSuperview()
        webView.frame = host.bounds
        webView.autoresizingMask = [.width, .height]
        host.addSubview(webView)
        host.window?.makeFirstResponder(webView)
    }
}

// The sidebar's keyboard: apart from the view's body for length only.
extension AccountSidebar {
    /// The rows as drawn, top to bottom: each account, then its folders while unfolded.
    private func rowsInOrder(_ groups: [SidebarViewModel.AccountGroup]) -> [SidebarItem] {
        model.screens.map { SidebarItem.screen($0.id) }
            + groups.flatMap { group in
                [SidebarItem.account(group.id)] + (expanded.contains(group.id) ? group.folders.map(\.item) : [])
            }
    }

    /// The row the keyboard is on, if it shows.
    private var keyboardRow: SidebarItem? { cursorOnSelection ? model.selection : cursor }

    private func clearCursor() {
        cursor = nil
        cursorOnSelection = false
    }

    /// J K and ⌃N ⌃P are ↓ ↑, for keyboards without arrow keys (as in the mail list).
    fileprivate func keyPressed(_ press: KeyPress, rows: [SidebarItem]) -> KeyPress.Result {
        let key: KeyEquivalent? =
            switch (Self.letter(of: press), press.modifiers.subtracting(.numericPad).subtracting(.function)) {
            case ("j", []), ("n", .control): .downArrow
            case ("k", []), ("p", .control): .upArrow
            case _ where [.upArrow, .downArrow].contains(press.key): press.key
            case _ where press.key == .return && press.modifiers.isEmpty: .return
            default: nil
            }
        return key.map { keyPressed($0, rows: rows) } ?? .ignored
    }

    /// The letter of a key: its character, or with an input method that gives no Latin letter
    /// (Korean's gives ㅓ for J) the letter at the key's place on a US keyboard, as the mail
    /// list's script does.
    private static func letter(of press: KeyPress) -> String {
        let typed = press.characters.lowercased()
        if typed.count == 1, typed.first?.isASCII == true, typed.first?.isLetter == true { return typed }
        guard let event = NSApp.currentEvent, event.type == .keyDown else { return "" }
        return [38: "j", 40: "k", 45: "n", 35: "p"][event.keyCode] ?? ""
    }

    /// ↑ ↓ move the cursor; Return opens its row, as a click would.
    private func keyPressed(_ key: KeyEquivalent, rows: [SidebarItem]) -> KeyPress.Result {
        let current = keyboardRow.flatMap(rows.firstIndex(of:)) ?? model.selection.flatMap(rows.firstIndex(of:))
        switch key {
        case .upArrow, .downArrow:
            guard !rows.isEmpty else { return .ignored }
            let step = key == .upArrow ? -1 : 1
            let next = current.map { min(max($0 + step, 0), rows.count - 1) } ?? 0
            cursor = rows[next]
            cursorOnSelection = false
            model.movedFromKeyboard(down: key == .downArrow)
            return .handled
        case .return:
            // Without the highlight (the list was clicked into), the folder selected.
            guard let row = keyboardRow ?? model.selection else { return .ignored }
            clearCursor()
            model.openFromKeyboard(row)
            return .handled
        default:
            return .ignored
        }
    }
}

extension AccountSidebar {
    /// Plugins' screens above the accounts, the shown one's panel under its row.
    @ViewBuilder var screensSection: some View {
        if !model.screens.isEmpty {
            Section {
                ForEach(model.screens) { screen in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(screen.title)
                            screenDetails[screen.id]
                        }
                    } icon: {
                        Image(systemName: screen.systemImage)
                    }
                    .padding(.leading, Self.accountInset)
                    .listRowBackground(cursorFill(.screen(screen.id)))
                    .tag(SidebarItem.screen(screen.id))
                    if model.selection == .screen(screen.id), let panel = screenPanels[screen.id] {
                        ScreenPanelGroup(id: screen.id, panel: panel, room: panelRoom) { frame in
                            panelFrame = frame
                            measurePanelRoom()
                        }
                        .padding(.leading, Self.accountInset)
                    }
                }
            }
        }
    }
}

extension AccountSidebar {
    /// Where the last account's row ends, for the panel's room.
    @ViewBuilder func lastRowWatch(_ group: SidebarViewModel.AccountGroup, _ groups: [SidebarViewModel.AccountGroup])
        -> some View
    {
        if group.id == groups.last?.id {
            Color.clear.onGeometryChange(for: CGFloat.self) {
                $0.frame(in: .global).maxY
            } action: {
                lastRowBottom = $0
                measurePanelRoom()
            }
        }
    }

    /// The panel's room: from its top to the list's end, less the rows under it. None of these
    /// depends on the panel's height, so a measure taken mid-change (folding) is put right by
    /// the next (worked out from the panel's height and the list's spare room, one wrong measure
    /// stuck). Set after the layout pass that measured it: set within it, the rows changed again
    /// in the same pass until AppKit gave up (a crash). Changes of a point or less are left alone.
    func measurePanelRoom() {
        DispatchQueue.main.async {
            // Folded: the room it had is kept for unfolding.
            guard panelFrame != .zero else { return }
            let below = max(lastRowBottom - panelFrame.maxY, 0)
            let room = max((listBottom - panelFrame.minY - below).rounded(), 0)
            if panelRoom.map({ abs($0 - room) > 1 }) ?? true { panelRoom = room }
        }
    }
}

/// A screen's sidebar panel as a disclosure group: a sidebar list animates rows only so (a row
/// growing or shrinking jumped), unfolded rows being inserted. Folded or not is remembered.
private struct ScreenPanelGroup: View {
    let id: String
    let panel: SidebarPanel
    let room: CGFloat?
    /// Where the panel's view is in the window, for its room.
    let moved: (CGRect) -> Void
    @AppStorage("foldedSidebarPanels") private var folded = ""

    var body: some View {
        DisclosureGroup(
            isExpanded: Binding(
                get: { !folded.split(separator: "\n").contains(Substring(id)) },
                set: { open in
                    var ids = Set(folded.split(separator: "\n").map(String.init))
                    if open { ids.remove(id) } else { ids.insert(id) }
                    withAnimation(.easeInOut(duration: 0.25)) { folded = ids.sorted().joined(separator: "\n") }
                })
        ) {
            panel.view
                .environment(\.sidebarPanelRoom, room)
                .onGeometryChange(for: CGRect.self) {
                    $0.frame(in: .global)
                } action: {
                    moved($0)
                }
                // Folded: no frame, so the room isn't worked out from where it was.
                .onDisappear { moved(.zero) }
                .selectionDisabled()
        } label: {
            Text(verbatim: panel.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .selectionDisabled()
    }
}

/// Where a scrolling list's rows can end, in the window: its bottom less its bottom inset.
private struct ListEnd: ViewModifier {
    let changed: (CGFloat) -> Void
    @State private var bottom: CGFloat = 0
    @State private var inset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) {
                $0.contentInsets.bottom
            } action: { _, value in
                inset = value
                changed(bottom - inset)
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.frame(in: .global).maxY
            } action: { value in
                bottom = value
                changed(bottom - inset)
            }
    }
}
