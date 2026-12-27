import SwiftUI

struct VideoGrid: View {
    let videos: [XVideo]
    /// Called as focus nears the end of the grid.
    var onNearEnd: (() -> Void)?

    static let columns = Array(repeating: GridItem(.flexible(), spacing: Theme.gridSpacing, alignment: .top), count: 3)
    private static let prefetchDistance = 6

    var body: some View {
        LazyVGrid(columns: Self.columns, spacing: Theme.gridSpacing) {
            ForEach(videos) { video in
                VideoCard(video: video, queue: videos)
                    .onAppear {
                        if videos.suffix(Self.prefetchDistance).contains(where: { $0.id == video.id }) { onNearEnd?() }
                    }
            }
        }
        .focusSection()
    }
}

/// A grid that follows a feed through loading, errors, and older pages.
struct FeedGrid<Cursor: Hashable & Sendable>: View {
    let feed: Feed<Cursor>
    let emptyMessage: String
    let onRetry: () -> Void
    let onLoadMore: () -> Void

    var body: some View {
        if feed.videos.isEmpty {
            if case .failed(let message) = feed.status {
                StatusMessage(symbol: "wifi.exclamationmark", title: "Couldn’t load videos", detail: message, actionTitle: "Try Again", action: onRetry)
            } else if feed.isLoadingFirstPage {
                PlaceholderGrid()
            } else {
                StatusMessage(symbol: "film", title: "No videos yet", detail: emptyMessage)
            }
        } else {
            VStack(spacing: 48) {
                VideoGrid(videos: feed.videos) {
                    // After an error, only the button retries, so that a dead connection isn't hammered.
                    if feed.next != nil, feed.loadMoreError == nil { onLoadMore() }
                }
                LoadMoreFooter(
                    hasMore: feed.next != nil, isLoading: feed.isLoadingMore, error: feed.loadMoreError, action: onLoadMore
                )
            }
        }
    }
}

struct LoadMoreFooter: View {
    let hasMore: Bool
    let isLoading: Bool
    var error: String?
    let action: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            if let error {
                Text(error).font(.caption).foregroundStyle(Theme.warning)
            }
            if hasMore {
                Button(action: action) {
                    HStack(spacing: 16) {
                        if isLoading { ProgressView() }
                        Text(isLoading ? "Loading Older Videos" : "Load More Videos")
                    }
                }
                .buttonStyle(PillButtonStyle())
            } else {
                Text("You’ve reached the end").font(.caption).foregroundStyle(Theme.secondaryText)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .focusSection()
    }
}

struct PlaceholderGrid: View {
    @State private var isDimmed = false

    var body: some View {
        LazyVGrid(columns: VideoGrid.columns, spacing: Theme.gridSpacing) {
            ForEach(0..<6, id: \.self) { _ in
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .fill(Theme.card)
                    .aspectRatio(1.28, contentMode: .fit)
            }
        }
        .opacity(isDimmed ? 0.45 : 1)
        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: isDimmed)
        .onAppear { isDimmed = true }
        .accessibilityLabel("Loading videos")
    }
}

struct StatusMessage: View {
    let symbol: String
    let title: String
    let detail: String
    var actionTitle: String?
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: symbol)
                .font(.system(size: 68, weight: .light))
                .foregroundStyle(Theme.accent)
                .padding(.bottom, 8)
            Text(title).font(.headline)
            Text(detail)
                .font(.body)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 900)
            if let actionTitle {
                Button(actionTitle, action: action)
                    .buttonStyle(PillButtonStyle())
                    .padding(.top, 20)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 90)
    }
}

struct SectionTitle: View {
    let text: String
    var detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 20) {
            Text(text).font(.headline.weight(.bold))
            if let detail {
                Text(detail).font(.caption).foregroundStyle(Theme.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

struct VideoShelf<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            SectionTitle(text: title).padding(.horizontal, Theme.margin)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Theme.gridSpacing) { content }
                    .padding(.horizontal, Theme.margin)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
        .focusSection()
    }
}

/// Reloads the screen's feed on demand. It stays focusable while it works, so focus doesn't jump away mid-refresh.
struct RefreshButton: View {
    let isRefreshing: Bool
    var identifier: String = "refresh"
    let action: () async -> Void

    var body: some View {
        Button {
            guard !isRefreshing else { return }
            Task { await action() }
        } label: {
            HStack(spacing: 14) {
                if isRefreshing {
                    ProgressView()
                } else {
                    Image(systemName: "arrow.clockwise")
                }
                Text(isRefreshing ? "Refreshing…" : "Refresh")
            }
        }
        .buttonStyle(PillButtonStyle())
        .accessibilityLabel(isRefreshing ? "Refreshing" : "Refresh")
        .accessibilityValue(isRefreshing ? "refreshing" : "idle")
        .accessibilityIdentifier(identifier)
    }
}

/// Standalone top-right refresh header in its own focus section so it never sits inside a horizontal filter row.
struct FeedRefreshHeader: View {
    let isRefreshing: Bool
    let lastUpdated: Date?
    var identifier: String = "refresh"
    let action: () async -> Void

    var body: some View {
        HStack(spacing: 24) {
            Spacer()
            if isRefreshing {
                Text("Updating feed…")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.secondaryText)
            } else if let lastUpdated {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(DisplayFormat.updated(lastUpdated, now: context.date))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            RefreshButton(isRefreshing: isRefreshing, identifier: identifier, action: action)
        }
        .frame(maxWidth: .infinity)
        .focusSection()
    }
}
