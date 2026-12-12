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
            AccountSidebar(model: models.sidebar, tutorial: models.tutorial, focused: $sidebarFocused)
                .navigationSplitViewColumnWidth(min: 220, ideal: 270, max: 380)
        } detail: {
            detail
                .navigationTitle(model.title)
                .toolbar { toolbar }
        }
        // An empty sidebar only repeats the welcome screen's Add Account: fold it away until
        // there is an account, then bring it back.
        .onAppear { if !model.hasAccounts { columns = .detailOnly } }
        // ⌘1–9: the keyboard goes to the sidebar, on the folder shown (arrows walk the folders).
        .onChange(of: model.sidebarFocusRequests) {
            if columns == .detailOnly { withAnimation { columns = .all } }
            sidebarFocused = true
        }
        .onChange(of: model.hasAccounts) { _, hasAccounts in
            withAnimation { columns = hasAccounts ? .all : .detailOnly }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if !model.hasAccounts {
            WelcomeView { model.addAccount() }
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
            if let session {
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
    /// The keyboard is in the list (⌘1–9 puts it there).
    var focused: FocusState<Bool>.Binding
    /// The row the arrow keys are on, outlined; Return opens it. The arrows don't select (each
    /// folder would load as they pass), so this is kept apart from the selection; nil starts
    /// from the selected row.
    @State private var cursor: SidebarItem?
    @State private var newName = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Accounts drawn as a disclosure group (unfolded, or folding away), and those unfolded.
    /// The model's changes (a selection, Gmail's menu arriving) come outside any animation, and
    /// a sidebar List animates rows only through a disclosure group expanding inside
    /// `withAnimation`: rows inserted or removed in a flat list, or by a custom style, just jump.
    /// So the view keeps its own copy and moves it with an animation.
    @State private var grouped: Set<UUID> = []
    @State private var expanded: Set<UUID> = []
    /// Rows added to a group already unfolded don't animate either, and Gmail's menu reports
    /// its system folders first and the labels a moment later. So a group unfolds once its
    /// folders have held still for `settle` (at most `longestWait` after it was due).
    @State private var folderCounts: [UUID: Int] = [:]
    @State private var foldersChanged: [UUID: Date] = [:]
    @State private var dueSince: [UUID: Date] = [:]
    @State private var recheck: Task<Void, Never>?
    private static let settle: TimeInterval = 0.5
    private static let longestWait: TimeInterval = 2

    var body: some View {
        let groups = model.groups
        List(selection: selection) {
            Section {
                ForEach(groups) { group in
                    groupView(group)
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
        .tutorialTip(.accounts, tutorial, arrowEdge: .trailing)
        .focused(focused)
        .onKeyPress(keys: [.upArrow, .downArrow, .return]) { press in
            keyPressed(press.key, rows: rowsInOrder(groups))
        }
        .onKeyPress(keys: [.tab]) { press in
            // Tab: on to the page, the mail list's first conversation (⇧Tab is left alone).
            guard press.modifiers.isEmpty else { return .ignored }
            return model.focusPage() ? .handled : .ignored
        }
        .onChange(of: focused.wrappedValue) { if !focused.wrappedValue { cursor = nil } }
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
                if byUser { cursor = nil }
                model.select(item, byUser: byUser)
            })
    }

    /// The rows as drawn, top to bottom: each account, then its folders while unfolded.
    private func rowsInOrder(_ groups: [SidebarViewModel.AccountGroup]) -> [SidebarItem] {
        groups.flatMap { group in
            [SidebarItem.account(group.id)] + (expanded.contains(group.id) ? group.folders.map(\.item) : [])
        }
    }

    /// ↑ ↓ move the outline; Return opens the outlined row, as a click would.
    private func keyPressed(_ key: KeyEquivalent, rows: [SidebarItem]) -> KeyPress.Result {
        let current = cursor.flatMap(rows.firstIndex(of:)) ?? model.selection.flatMap(rows.firstIndex(of:))
        switch key {
        case .upArrow, .downArrow:
            guard !rows.isEmpty else { return .ignored }
            let step = key == .upArrow ? -1 : 1
            let next = current.map { min(max($0 + step, 0), rows.count - 1) } ?? 0
            cursor = rows[next]
            return .handled
        case .return:
            guard let cursor else { return .ignored }
            self.cursor = nil
            model.openFromKeyboard(cursor)
            return .handled
        default:
            return .ignored
        }
    }

    /// The keyboard's row, outlined while the list has the keyboard.
    private func outlined(_ item: SidebarItem) -> some View {
        RoundedRectangle(cornerRadius: 6)
            .strokeBorder(Color.accentColor, lineWidth: 2)
            .padding(.horizontal, -6)
            .padding(.vertical, -2)
            .opacity(focused.wrappedValue && cursor == item ? 1 : 0)
            .allowsHitTesting(false)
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
        recheck?.cancel()
        if wait > 0 {
            recheck = Task { @MainActor in
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                follow(model.groups, animated: !reduceMotion)
            }
        }
        grouped.formUnion(foldable)
        withAnimation {
            expanded = target
        } completion: {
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
                        .overlay { outlined(folder.item) }
                        .tutorialTip(
                            .folders, tutorial, arrowEdge: .trailing, when: folder.id == group.folders.first?.id
                        )
                        .tag(folder.item)
                        .moveDisabled(true)
                }
            } label: {
                accountRow(group.account)
                    .overlay { outlined(.account(group.id)) }
                    .tag(SidebarItem.account(group.id))
                    .contextMenu { menu(for: group.account) }
            }
        } else {
            // The selected account without Gmail's folders listed: the folders tip says why here.
            accountRow(group.account)
                .overlay { outlined(.account(group.id)) }
                .tutorialTip(.folders, tutorial, arrowEdge: .trailing, when: isSelected(group.id))
                .tag(SidebarItem.account(group.id))
                .contextMenu { menu(for: group.account) }
        }
    }

    private func isSelected(_ id: UUID) -> Bool {
        switch model.selection {
        case .account(let selected), .mailbox(let selected, _): selected == id
        case nil: false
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

    var body: some View {
        ZStack {
            Circle().fill(Self.palette[colorIndex % Self.palette.count])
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
