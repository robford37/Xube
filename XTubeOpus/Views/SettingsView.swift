import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmation = Confirmation.clearHistory
    @State private var isConfirming = false

    private enum Confirmation {
        case clearHistory, resetChannels

        var title: String {
            switch self {
            case .clearHistory: "Clear Watch History?"
            case .resetChannels: "Reset Channels?"
            }
        }

        var message: String {
            switch self {
            case .clearHistory: "This also clears where you left off in every video."
            case .resetChannels: "Your channel list goes back to SpaceX, Tesla, Elon Musk, and ElectricRob."
            }
        }

        var action: String {
            switch self {
            case .clearHistory: "Clear History"
            case .resetChannels: "Reset Channels"
            }
        }
    }

    var body: some View {
        @Bindable var preferences = model.preferences

        HStack(alignment: .top, spacing: 90) {
            about.frame(width: 520)

            ScrollView {
                VStack(alignment: .leading, spacing: 56) {
                    group("Playback") {
                        ForEach(VideoQuality.allCases) { quality in
                            SettingsRow(title: quality.title, detail: quality.detail) { preferences.quality = quality } accessory: {
                                if preferences.quality == quality {
                                    Image(systemName: "checkmark").fontWeight(.bold).accessibilityLabel("Selected")
                                }
                            }
                        }
                        SettingsRow(
                            title: "Auto-Play Next Video",
                            detail: "Counts down at the end of a video, then plays the next one in the list."
                        ) { preferences.autoPlayNext.toggle() } accessory: {
                            Text(preferences.autoPlayNext ? "On" : "Off").fontWeight(.semibold)
                        }
                    }
                    group("Library") {
                        SettingsRow(title: "Clear Watch History", detail: "\(model.library.history.count) videos") {
                            confirm(.clearHistory)
                        }
                        .disabled(model.library.history.isEmpty)
                        SettingsRow(title: "Reset Default Channels", detail: "\(model.feeds.subscriptions.count) channels") {
                            confirm(.resetChannels)
                        }
                    }
                }
                .padding(.vertical, 40)
            }
            .scrollClipDisabled()
            .scrollIndicators(.hidden)
        }
        .frame(maxHeight: .infinity)
        .cinemaBackground()
        .alert(confirmation.title, isPresented: $isConfirming) {
            Button(confirmation.action, role: .destructive) { perform(confirmation) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmation.message)
        }
    }

    private var about: some View {
        VStack(spacing: 22) {
            Image("XubeLogo")
                .resizable()
                .scaledToFill()
                .frame(width: 220, height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 48, style: .continuous))
                .padding(.bottom, 14)
                .accessibilityHidden(true)
            Text("Xube").font(.title2.weight(.bold))
            Text("Version \(version)").font(.callout).foregroundStyle(Theme.secondaryText)
            Text("Videos and broadcasts from X on the big screen. Not affiliated with X Corp.")
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 140)
        .accessibilityElement(children: .combine)
    }

    private func confirm(_ confirmation: Confirmation) {
        self.confirmation = confirmation
        isConfirming = true
    }

    private func perform(_ confirmation: Confirmation) {
        switch confirmation {
        case .clearHistory: model.library.clearHistory()
        case .resetChannels: model.feeds.resetSubscriptions()
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            SectionTitle(text: title).padding(.leading, 34)
            content()
        }
        .focusSection()
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}

private struct SettingsRow<Accessory: View>: View {
    let title: String
    let detail: String
    let action: () -> Void
    @ViewBuilder let accessory: Accessory

    var body: some View {
        Button(action: action) {
            HStack(spacing: 30) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.callout.weight(.semibold)).foregroundStyle(.white)
                    Text(detail).font(.caption).foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                accessory.font(.callout).foregroundStyle(Theme.accent)
            }
            .padding(.horizontal, 34)
            .padding(.vertical, 22)
        }
        .buttonStyle(CardButtonStyle())
    }
}

extension SettingsRow where Accessory == EmptyView {
    init(title: String, detail: String, action: @escaping () -> Void) {
        self.init(title: title, detail: detail, action: action) { EmptyView() }
    }
}
