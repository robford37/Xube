import SwiftUI

struct HomeView: View {
    private enum Filter: Hashable {
        case all, following
        case channel(XChannel.ID)
    }

    private static let pageSize = 60

    @Environment(AppModel.self) private var model
    @State private var filter = Filter.all
    /// How much of the combined timeline is on screen. More of it is revealed before anything is downloaded.
    @State private var visibleCount = pageSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 56) {
                if let spotlight {
                    HeroBanner(video: spotlight, queue: videos)
                } else {
                    // Leaves room for the tab bar, which floats over the hero.
                    Color.clear.frame(height: 160)
                }

                filterBar

                if filter == .all, !model.library.continueWatching.isEmpty {
                    ContinueWatchingShelf(entries: model.library.continueWatching)
                }

                grid.padding(.horizontal, Theme.margin)
            }
            .padding(.bottom, 80)
        }
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
        .ignoresSafeArea()
        .task(id: filter) { await loadCurrentFilter() }
        .onChange(of: model.account.isSignedIn) { _, isSignedIn in
            filter = isSignedIn ? .following : .all
        }
        .onChange(of: model.feeds.subscriptions) { _, _ in
            if case .channel = filter, selectedChannel == nil { filter = .all }
        }
    }

    // MARK: - Content

    private var selectedChannel: XChannel? {
        guard case .channel(let id) = filter else { return nil }
        return model.feeds.subscriptions.first { $0.id == id }
    }

    private var videos: [XVideo] {
        switch filter {
        case .all: model.feeds.allVideos
        case .following: model.feeds.following.videos
        case .channel: selectedChannel.map { model.feeds.feed(for: $0).videos } ?? []
        }
    }

    /// Something on air right now wins; otherwise the newest 4K video or broadcast.
    private var spotlight: XVideo? {
        let recent = videos.prefix(30).filter { $0.thumbnailURL != nil }
        return recent.first(where: \.isLive)
            ?? recent.first { $0.resolutionLabel == "4K" || $0.broadcast != nil }
            ?? recent.first
    }

    @ViewBuilder
    private var grid: some View {
        switch filter {
        case .all:
            allChannelsGrid
        case .following:
            FeedGrid(
                feed: model.feeds.following,
                emptyMessage: "Nobody you follow has posted a video recently.",
                onRetry: { Task { await model.feeds.loadFollowing(force: true) } },
                onLoadMore: { Task { await model.feeds.loadMoreFollowing() } }
            )
        case .channel:
            if let channel = selectedChannel {
                FeedGrid(
                    feed: model.feeds.feed(for: channel),
                    emptyMessage: "\(channel.atHandle) hasn’t posted any videos recently.",
                    onRetry: { Task { await model.feeds.load(channel, force: true) } },
                    onLoadMore: { Task { await model.feeds.loadMore(channel) } }
                )
            }
        }
    }

    @ViewBuilder
    private var allChannelsGrid: some View {
        if model.feeds.allVideos.isEmpty {
            if model.feeds.subscriptions.isEmpty {
                StatusMessage(
                    symbol: "plus.rectangle.on.rectangle", title: "No channels yet",
                    detail: "Add an X account you like to watch.", actionTitle: "Go to Channels"
                ) { model.selectedTab = .channels }
            } else if let failure = firstFailure, !model.feeds.isRefreshing {
                StatusMessage(
                    symbol: "wifi.exclamationmark", title: "Couldn’t load videos", detail: failure, actionTitle: "Try Again"
                ) { Task { await model.feeds.refreshAll(force: true) } }
            } else {
                PlaceholderGrid()
            }
        } else {
            VStack(spacing: 48) {
                VideoGrid(videos: Array(model.feeds.allVideos.prefix(visibleCount)), onNearEnd: showMore)
                LoadMoreFooter(
                    hasMore: visibleCount < model.feeds.allVideos.count || model.feeds.canLoadMoreForAll,
                    isLoading: model.feeds.isLoadingMoreForAll,
                    action: showMore
                )
            }
        }
    }

    private var firstFailure: String? {
        model.feeds.subscriptions.lazy.compactMap { channel -> String? in
            if case .failed(let message) = model.feeds.feed(for: channel).status { return message }
            return nil
        }.first
    }

    private func showMore() {
        let total = model.feeds.allVideos.count
        visibleCount = min(visibleCount, total) + Self.pageSize
        if visibleCount > total {
            Task { await model.feeds.loadMoreForAll() }
        }
    }

    private func loadCurrentFilter() async {
        switch filter {
        case .all: break
        case .following: await model.feeds.loadFollowing()
        case .channel: if let selectedChannel { await model.feeds.load(selectedChannel) }
        }
    }

    /// Whether the feed on screen is being fetched, including the first load.
    private var isRefreshingCurrentFilter: Bool {
        switch filter {
        case .all: model.feeds.isRefreshing
        case .following: model.feeds.following.status == .loading
        case .channel: selectedChannel.map { model.feeds.feed(for: $0).status == .loading } ?? false
        }
    }

    /// Fetches the feed on screen again even when it was loaded moments ago. A failed fetch keeps what is already shown.
    private func refreshCurrentFilter() async {
        switch filter {
        case .all:
            await model.feeds.refreshAll(force: true)
        case .following:
            await model.feeds.loadFollowing(force: true)
        case .channel:
            if let selectedChannel { await model.feeds.load(selectedChannel, force: true) }
        }
    }

    // MARK: - Filters

    private var filterBar: some View {
        HStack(spacing: 28) {
            filterPills
            RefreshButton(isRefreshing: isRefreshingCurrentFilter) { await refreshCurrentFilter() }
        }
        .padding(.trailing, Theme.margin)
        .focusSection()
    }

    private var filterPills: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 22) {
                pill("All Channels", for: .all)
                if model.account.isSignedIn { pill("Following", for: .following) }
                ForEach(model.feeds.subscriptions) { channel in
                    Button { filter = .channel(channel.id) } label: {
                        HStack(spacing: 14) {
                            Avatar(channel: channel, diameter: 42)
                            Text(channel.displayName)
                        }
                    }
                    .buttonStyle(PillButtonStyle(kind: filter == .channel(channel.id) ? .selected : .standard))
                    .accessibilityAddTraits(filter == .channel(channel.id) ? .isSelected : [])
                }
            }
            .padding(.horizontal, Theme.margin)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func pill(_ title: String, for value: Filter) -> some View {
        Button(title) { filter = value }
            .buttonStyle(PillButtonStyle(kind: filter == value ? .selected : .standard))
            .accessibilityAddTraits(filter == value ? .isSelected : [])
    }
}

private struct ContinueWatchingShelf: View {
    @Environment(AppModel.self) private var model
    let entries: [HistoryEntry]

    var body: some View {
        VideoShelf(title: "Continue Watching") {
            ForEach(entries) { entry in
                VideoCard(
                    video: entry.video, queue: entries.map(\.video), progress: entry.progress,
                    onRemove: { model.library.removeFromHistory(entry.video) }
                )
                .frame(width: 480)
            }
        }
    }
}
