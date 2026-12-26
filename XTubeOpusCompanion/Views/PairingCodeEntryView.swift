import SwiftUI

/// Asks for the code on the TV's screen after picking that TV from the nearby list.
struct PairingCodeEntryView: View {
    let tv: DiscoveredTV
    let onSubmit: (PairingCode) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Text("Enter the code shown on \(tv.name).")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                TextField("ABC-123", text: $input)
                    .font(.system(size: 40, weight: .bold, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .focused($isFocused)
                    .submitLabel(.go)
                    .onSubmit(submit)
                    .onChange(of: input) { _, newValue in
                        let formatted = PairingCode.format(newValue)
                        if formatted != newValue { input = formatted }
                    }
                    .padding(.vertical, 18)
                    .background(CompanionTheme.raised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .accessibilityLabel("Pairing code")
                Button("Connect", action: submit)
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(PairingCode(input) == nil)
                Spacer(minLength: 0)
            }
            .padding(24)
            .navigationTitle("Pair Apple TV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .background(CompanionTheme.background.ignoresSafeArea())
        }
        .onAppear { isFocused = true }
    }

    private func submit() {
        guard let code = PairingCode(input) else { return }
        onSubmit(code)
    }
}
