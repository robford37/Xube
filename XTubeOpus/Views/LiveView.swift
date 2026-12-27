import SwiftUI

struct LiveView: View {
    @Environment(AppModel.self) private var model
    @State private var isRefreshingFollowing = false

    var body: some View {
        let live = model.feeds.liveNow
        let replays = model.feeds.replays

        ScrollView {
            VStack(alignment: .leading, spacing: 64) {
                FeedRefreshHeader(
                    isRefreshing: isRefreshing,
                    lastUpdated: lastUpdated,
                    identifier: "live.refresh"
                ) {
                    await refresh()
                }

                VStack(alignment: .leading, spacing: 30) {
                    SectionTitle(text: "Live Now")
                    if live.isEmpty {
                        NothingLive(isChecking: model.feeds.isRefreshing)
                    } else {
                        VideoGrid(videos: live)
                    }
                }
                VStack(alignment: .leading, spacing: 30) {
                    SectionTitle(text: "Recent Broadcasts")
                    if replays.isEmpty {
                        if model.feeds.isRefreshing {
                            PlaceholderGrid()
                        } else {
                            StatusMessage(
                                symbol: "dot.radiowaves.left.and.right", title: "No recent broadcasts",
                                detail: "Launches, keynotes, and streams from your channels are kept here after they end.",
                                actionTitle: "Check Again"
                            ) { Task { await model.feeds.refreshAll(force: true) } }
                        }
                    } else {
                        VideoGrid(videos: replays)
                    }
                }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.vertical, 40)
        }
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .horizontal)
        .task { await model.feeds.refreshAll() }
    }

    private var isRefreshing: Bool {
        model.feeds.isRefreshing || isRefreshingFollowing || model.feeds.following.status == .loading
    }

    private var lastUpdated: Date? {
        [model.feeds.lastUpdatedAt, model.feeds.following.loadedAt].compactMap { $0 }.max()
    }

    /// Live and replays come from the channel feeds and, when signed in, from Following, so both are fetched again.
    private func refresh() async {
        async let channels: Void = model.feeds.refreshAll(force: true)
        if model.account.isSignedIn {
            isRefreshingFollowing = true
            await model.feeds.loadFollowing(force: true)
            isRefreshingFollowing = false
        }
        await channels
    }
}

private struct NothingLive: View {
    let isChecking: Bool

    var body: some View {
        HStack(spacing: 24) {
            if isChecking {
                ProgressView()
            } else {
                Image(systemName: "antenna.radiowaves.left.and.right.slash")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(Theme.secondaryText)
            }
            Text(isChecking ? "Checking your channels" : "None of your channels are live right now.")
                .font(.body)
                .foregroundStyle(Theme.secondaryText)
            Spacer()
        }
        .padding(36)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }
}
