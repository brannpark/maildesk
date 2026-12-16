import MailDeskDomain
import MailDeskPresentation
import SwiftUI

extension View {
    /// The tutorial's tip for this control, beside it while its step is shown.
    /// `when` false: not this view (of several that could carry it).
    @ViewBuilder
    func tutorialTip(
        _ step: TutorialStep, _ model: TutorialViewModel, arrowEdge: Edge = .bottom,
        when: Bool = true
    ) -> some View {
        if when { modifier(TutorialTip(step: step, model: model, arrowEdge: arrowEdge)) } else { self }
    }
}

private struct TutorialTip: ViewModifier {
    let step: TutorialStep
    @ObservedObject var model: TutorialViewModel
    let arrowEdge: Edge

    func body(content: Content) -> some View {
        // The tip stays until Next or Return (`MailDeskAppDelegate` takes Return): a click elsewhere
        // doesn't close it.
        content.popover(isPresented: Binding(get: { model.shows(step) }, set: { _ in }), arrowEdge: arrowEdge) {
            TutorialPanel(model: model)
                .padding(18)
                .frame(width: 320)
                .interactiveDismissDisabled()
        }
    }
}

/// The welcome, the shortcuts to try and the end, over the bottom of the page. It takes no
/// keys: the shortcuts it asks for reach the window.
struct TutorialCard: View {
    @ObservedObject var model: TutorialViewModel

    var body: some View {
        if model.showsCard {
            TutorialPanel(model: model)
                .padding(20)
                .frame(maxWidth: 440)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.separator))
                .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
                .padding(24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// A step: what it is, the keys to press, how far along, Skip Tutorial and Next.
struct TutorialPanel: View {
    @ObservedObject var model: TutorialViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(model.title).font(.headline)
                Spacer()
                Text(model.progress).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Text(model.message)
                .fixedSize(horizontal: false, vertical: true)
            if let keys = model.keys {
                // One chip a key, ticked off as it is pressed: what is still to do shows.
                HStack(spacing: 6) {
                    ForEach(model.keyChips) { chip in
                        KeyChipView(chip: chip)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Keys: \(keys)")
            }
            HStack {
                if !model.isLast {
                    // Plain text, not a link: the accent colour reads weakly on the dark card, and
                    // skipping shouldn't stand out more than going on. Primary, not secondary: the
                    // secondary grey was hard to read on the card's dark material.
                    Button("Skip Tutorial") { model.skipTutorial() }
                        .buttonStyle(.plain)
                        .foregroundStyle(.primary)
                }
                Spacer()
                if model.offersShortcuts {
                    Button("Try the Shortcuts") { model.tryShortcuts() }
                }
                if model.waitsForKeys {
                    // Skip Step: the step's own action is pressing its keys, so not the blue
                    // button. Filled grey, not the default push button (which `.bordered` is on
                    // macOS too): that one is near black on the dark card.
                    Button(model.nextTitle) { model.next() }
                        .buttonStyle(.borderedProminent)
                        .tint(.gray)
                } else {
                    // Return does it too (`MailDeskAppDelegate`): the ⏎ says so.
                    Button {
                        model.next()
                    } label: {
                        HStack(spacing: 4) {
                            Text(model.nextTitle)
                            Image(systemName: "return").font(.caption.weight(.semibold)).opacity(0.8)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel(model.nextTitle)
                }
            }
            .padding(.top, 4)
        }
    }
}

/// A key to press; green with a tick once pressed.
private struct KeyChipView: View {
    let chip: TutorialViewModel.KeyChip

    var body: some View {
        let pressed = chip.pressed
        HStack(spacing: 4) {
            if pressed { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
            Text(chip.label)
        }
        .font(.system(.title3, design: .rounded).weight(.semibold))
        .foregroundStyle(pressed ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(
            pressed ? AnyShapeStyle(Color.green) : AnyShapeStyle(.quaternary), in: RoundedRectangle(cornerRadius: 6)
        )
        .animation(.easeOut(duration: 0.15), value: pressed)
    }
}
