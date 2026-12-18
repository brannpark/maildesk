import AppKit
import SwiftUI

/// What the window shows before any account is added: what MailDesk is, in a picture and three
/// lines, and the button to add the first account.
struct WelcomeView: View {
    let addAccount: () -> Void

    var body: some View {
        ZStack {
            WelcomeBackdrop()
            VStack(spacing: 26) {
                AccountsIllustration()
                    .frame(width: 360, height: 210)
                    .accessibilityHidden(true)
                VStack(spacing: 8) {
                    Text("Welcome to MailDesk")
                        .font(.system(size: 30, weight: .bold))
                    Text("All your Gmail accounts in one window, each with its own sign-in.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                VStack(alignment: .leading, spacing: 12) {
                    feature("person.2.fill", .blue, "Every account in the sidebar, with its unread count")
                    feature("lock.fill", .green, "Separate sign-ins: signing out of one never touches the others")
                    feature("bell.badge.fill", .orange, "New mail notifications for each account")
                }
                .padding(.vertical, 4)
                VStack(spacing: 10) {
                    Button(action: addAccount) {
                        Label("Add Account", systemImage: "plus")
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3)
                    }
                    .glassButtonStyle(prominent: true)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    Text(
                        "MailDesk talks only to Google (and GitHub, if you turn on update checks). Nothing is collected."
                    )
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                }
            }
            .padding(40)
            .frame(maxWidth: 560)
        }
    }

    private func feature(_ symbol: String, _ color: Color, _ text: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(text)
                .foregroundStyle(.primary)
        }
    }
}

/// Soft coloured light behind the content, quiet enough for light and dark windows.
private struct WelcomeBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let strength = scheme == .dark ? 0.22 : 0.16
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                blob(.blue, strength, diameter: size.width * 0.55)
                    .position(x: size.width * 0.28, y: size.height * 0.22)
                blob(.purple, strength * 0.8, diameter: size.width * 0.45)
                    .position(x: size.width * 0.78, y: size.height * 0.3)
                blob(.orange, strength * 0.7, diameter: size.width * 0.5)
                    .position(x: size.width * 0.62, y: size.height * 0.88)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func blob(_ color: Color, _ opacity: Double, diameter: CGFloat) -> some View {
        Circle()
            .fill(color.opacity(opacity))
            .frame(width: diameter, height: diameter)
            .blur(radius: diameter * 0.28)
    }
}

/// The app icon with three made-up account cards around it, floating gently.
private struct AccountsIllustration: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lifted = false

    var body: some View {
        ZStack {
            card(initial: "P", name: "Personal", color: .orange, count: 9)
                .rotationEffect(.degrees(-8))
                .offset(x: -112, y: lifted ? 26 : 34)
            card(initial: "S", name: "Side project", color: .green, count: 6)
                .rotationEffect(.degrees(7))
                .offset(x: 116, y: lifted ? 38 : 30)
            card(initial: "W", name: "Work", color: .blue, count: 12)
                .rotationEffect(.degrees(-2))
                .offset(x: 6, y: lifted ? 70 : 76)
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
                .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
                .offset(y: lifted ? -52 : -46)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true)) { lifted = true }
        }
    }

    private func card(initial: String, name: String, color: Color, count: Int) -> some View {
        HStack(spacing: 9) {
            Text(initial)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(color.gradient, in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                Capsule()
                    .fill(.secondary.opacity(0.35))
                    .frame(width: 62, height: 5)
            }
            Spacer(minLength: 6)
            Text("\(count)")
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(color.gradient, in: Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(width: 176)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(.primary.opacity(0.08))
        )
        .shadow(color: .black.opacity(0.12), radius: 10, y: 5)
    }
}
