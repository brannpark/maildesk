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
        // The tip stays until Next or Return (`AppDelegate` takes Return): a click elsewhere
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
                Text(keys)
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityLabel("Keys: \(keys)")
            }
            HStack {
                if model.step != .finish {
                    // Secondary text, not a link: the accent colour reads weakly on the dark card,
                    // and skipping shouldn't stand out more than going on.
                    Button("Skip Tutorial") { model.skipTutorial() }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if model.waitsForKeys {
                    Button(model.nextTitle) { model.next() }
                } else {
                    Button(model.nextTitle) { model.next() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(.top, 4)
        }
    }
}
