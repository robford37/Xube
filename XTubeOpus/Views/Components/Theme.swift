import SwiftUI

enum Theme {
    /// Near-black so that OLED pixels stay almost off.
    static let background = Color(red: 5 / 255, green: 5 / 255, blue: 8 / 255)
    static let card = Color(red: 16 / 255, green: 17 / 255, blue: 22 / 255)
    static let raised = Color(red: 30 / 255, green: 32 / 255, blue: 41 / 255)
    static let accent = Color(red: 127 / 255, green: 227 / 255, blue: 255 / 255)
    static let live = Color(red: 255 / 255, green: 59 / 255, blue: 72 / 255)
    static let success = Color(red: 52 / 255, green: 211 / 255, blue: 153 / 255)
    static let warning = Color(red: 251 / 255, green: 191 / 255, blue: 36 / 255)
    static let secondaryText = Color(red: 163 / 255, green: 169 / 255, blue: 184 / 255)

    /// Distance from the screen edge, matching the tvOS title-safe area.
    static let margin: CGFloat = 80
    static let gridSpacing: CGFloat = 40
    static let cardRadius: CGFloat = 18
}

/// Lifts and outlines a card while it has focus.
struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        CardBody(configuration: configuration)
    }

    private struct CardBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var isFocused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
            configuration.label
                .background(isFocused ? Theme.raised : Theme.card, in: shape)
                .clipShape(shape)
                .overlay(shape.strokeBorder(isFocused ? Color.white : .white.opacity(0.06), lineWidth: isFocused ? 4 : 1))
                .shadow(color: isFocused ? Theme.accent.opacity(0.28) : .clear, radius: 34, y: 14)
                .scaleEffect(scale)
                .zIndex(isFocused ? 1 : 0)
                .animation(.spring(response: 0.3, dampingFraction: 0.75), value: isFocused)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }

        private var scale: CGFloat {
            guard !reduceMotion else { return 1 }
            if configuration.isPressed { return 1.01 }
            return isFocused ? 1.055 : 1
        }
    }
}

/// Rounded buttons for actions and filters. Turns white under focus.
struct PillButtonStyle: ButtonStyle {
    enum Kind { case standard, selected, destructive }

    var kind = Kind.standard

    func makeBody(configuration: Configuration) -> some View {
        PillBody(kind: kind, configuration: configuration)
    }

    private struct PillBody: View {
        let kind: Kind
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.callout.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 34)
                .frame(minHeight: 70)
                .foregroundStyle(foreground)
                .background(background, in: Capsule())
                .overlay(Capsule().strokeBorder(kind == .selected && !isFocused ? Theme.accent : .clear, lineWidth: 3))
                .scaleEffect(configuration.isPressed ? 1.0 : isFocused ? 1.07 : 1)
                .shadow(color: .black.opacity(isFocused ? 0.45 : 0), radius: 20, y: 10)
                .opacity(isEnabled ? 1 : 0.45)
                .animation(.spring(response: 0.28, dampingFraction: 0.75), value: isFocused)
        }

        private var foreground: Color {
            if isFocused { return kind == .destructive ? .white : .black }
            switch kind {
            case .standard: return .white
            case .selected: return Theme.accent
            case .destructive: return Theme.live
            }
        }

        private var background: Color {
            if isFocused { return kind == .destructive ? Theme.live : .white }
            return Theme.raised
        }
    }
}

extension View {
    /// Page background that reaches under the tab bar and the overscan margins.
    func cinemaBackground() -> some View {
        background(Theme.background.ignoresSafeArea())
    }
}
