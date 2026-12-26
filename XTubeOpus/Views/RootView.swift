import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        TabView(selection: $model.selectedTab) {
            ChannelStack(path: $model.paths.home) { HomeView() }
                .tabItem { Text("Home") }
                .tag(AppTab.home)
            ChannelStack(path: $model.paths.live) { LiveView() }
                .tabItem { Text("Live") }
                .tag(AppTab.live)
            ChannelStack(path: $model.paths.channels) { ChannelsView() }
                .tabItem { Text("Channels") }
                .tag(AppTab.channels)
            ChannelStack(path: $model.paths.search) { SearchView() }
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
                .tag(AppTab.search)
            ChannelStack(path: $model.paths.library) { LibraryView() }
                .tabItem { Text("Library") }
                .tag(AppTab.library)
            AccountView()
                .tabItem { Text(model.account.isSignedIn ? "Account" : "Sign In") }
                .tag(AppTab.account)
            SettingsView()
                .tabItem { Text("Settings") }
                .tag(AppTab.settings)
        }
        .tint(Theme.accent)
        .cinemaBackground()
        .overlay(alignment: .top) {
            if let toast = model.toast {
                ToastView(toast: toast)
                    .padding(.top, 130)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: model.toast)
        .fullScreenCover(item: $model.playback) { queue in
            CinemaPlayerView(queue: queue, model: model) { model.playback = nil }
        }
    }
}

/// A navigation stack that knows how to show a channel.
private struct ChannelStack<Root: View>: View {
    @Binding var path: [XChannel]
    @ViewBuilder let root: Root

    var body: some View {
        NavigationStack(path: $path) {
            root
                .cinemaBackground()
                .navigationDestination(for: XChannel.self) { channel in
                    ChannelDetailView(channel: channel).cinemaBackground()
                }
        }
    }
}

private struct ToastView: View {
    let toast: Toast

    var body: some View {
        HStack(spacing: 22) {
            if let avatarURL = toast.avatarURL {
                Avatar(url: avatarURL, name: toast.detail, diameter: 72)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(toast.title).font(.callout.weight(.bold))
                Text(toast.detail).font(.caption).foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(.vertical, 20)
        .padding(.leading, toast.avatarURL == nil ? 34 : 20)
        .padding(.trailing, 38)
        .background(.ultraThickMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.5), radius: 30, y: 12)
        .accessibilityElement(children: .combine)
    }
}
