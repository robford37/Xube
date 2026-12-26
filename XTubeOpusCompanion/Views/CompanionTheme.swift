import SwiftUI

enum CompanionTheme {
    static let background = Color(red: 5 / 255, green: 5 / 255, blue: 8 / 255)
    static let card = Color(red: 16 / 255, green: 17 / 255, blue: 22 / 255)
    static let raised = Color(red: 32 / 255, green: 34 / 255, blue: 43 / 255)
    static let accent = Color(red: 127 / 255, green: 227 / 255, blue: 255 / 255)
    static let success = Color(red: 52 / 255, green: 211 / 255, blue: 153 / 255)
    static let warning = Color(red: 251 / 255, green: 191 / 255, blue: 36 / 255)
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(.black)
            .background(.white, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.35)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct CompanionCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 18) { content }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CompanionTheme.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.07)))
    }
}
