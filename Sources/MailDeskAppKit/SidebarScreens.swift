import MailDeskDomain
import MailDeskPresentation
import SwiftUI

/// A row the sidebar's arrow keys can be on: one of the model's, or a box of a screen's panel
/// (not selectable: Return or Space flips it).
enum SidebarCursor: Hashable {
    case item(SidebarItem)
    case panelRow(screen: String, id: String)
}

// Plugins' screens above the accounts: apart from the view's body for length only.
extension AccountSidebar {
    @ViewBuilder var screensSection: some View {
        if !model.screens.isEmpty {
            Section {
                ForEach(model.screens) { screen in
                    if screensGrouped.contains(screen.id), let panel = screenPanels[screen.id] {
                        DisclosureGroup(
                            isExpanded: Binding(
                                get: { screensExpanded.contains(screen.id) },
                                set: { setPanel(screen.id, open: $0) })
                        ) {
                            SidebarPanelRows(panel: panel, screen: screen.id) { AnyView(cursorFill($0)) }
                        } label: {
                            screenRow(screen)
                        }
                    } else {
                        screenRow(screen)
                    }
                }
            }
        }
    }

    private func screenRow(_ screen: Screen) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(screen.title)
                screenDetails[screen.id]
            }
        } icon: {
            if let icon = screenIcons[screen.id] { icon } else { Image(systemName: screen.systemImage) }
        }
        .padding(.leading, Self.accountInset)
        .listRowBackground(cursorFill(.screen(screen.id)))
        .tag(SidebarItem.screen(screen.id))
    }

    /// The screen shown, with a panel, is a group, unfolded unless the user folded it; the
    /// others are plain rows, as only the selected account shows its folders. Unfolding comes a
    /// moment after the group appears, in an animation of its own (inserted together, the rows
    /// jumped); leaving, it folds at once, as switching accounts does.
    func followScreens(animated: Bool) {
        let shown: String? =
            if case .screen(let id) = model.selection, screenPanels[id] != nil { id } else { nil }
        let target: Set<String> = shown.map { foldedPanelIDs.contains($0) ? [] : [$0] } ?? []
        screensFollow?.cancel()
        guard animated, let shown, !target.isEmpty, !screensExpanded.contains(shown) else {
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                screensGrouped = shown.map { [$0] } ?? []
                screensExpanded = target
            }
            return
        }
        screensGrouped = [shown]
        screensFollow = Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.switchPause))
            guard !Task.isCancelled else { return }
            withAnimation(Self.fold) { screensExpanded = target }
        }
    }

    private var foldedPanelIDs: Set<String> { Set(foldedPanels.split(separator: "\n").map(String.init)) }

    /// The disclosure triangle: folded or not is remembered.
    /// Only for the screen shown: a group going away (another row chosen) may be told it folds,
    /// which isn't the user's choice.
    private func setPanel(_ id: String, open: Bool) {
        guard model.selection == .screen(id), screensExpanded.contains(id) != open else { return }
        var ids = foldedPanelIDs
        if open { ids.remove(id) } else { ids.insert(id) }
        foldedPanels = ids.sorted().joined(separator: "\n")
        withAnimation(Self.fold) {
            if open { screensExpanded.insert(id) } else { screensExpanded.remove(id) }
        }
    }
}

/// A panel's rows, lined up with an account's folders; boxes flip on a click.
private struct SidebarPanelRows: View {
    @ObservedObject var panel: SidebarPanel
    let screen: String
    /// The keyboard's highlight, as the sidebar draws it.
    let fill: (SidebarCursor) -> AnyView

    var body: some View {
        ForEach(panel.rows) { row in
            Group {
                switch row.kind {
                case .heading:
                    Text(verbatim: row.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                case .box(let isOn, let tint):
                    box(row, isOn: isOn, tint: tint)
                }
            }
            .padding(.leading, AccountSidebar.accountInset + 22)
            .listRowBackground(fill(.panelRow(screen: screen, id: row.id)))
            .selectionDisabled()
        }
    }

    private func box(_ row: SidebarPanelRow, isOn: Bool, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: isOn ? "checkmark.square.fill" : "square")
                .foregroundStyle(isOn ? tint : .secondary)
            Text(verbatim: row.title)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { panel.toggle(row.id) }
        .help(row.title)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}
