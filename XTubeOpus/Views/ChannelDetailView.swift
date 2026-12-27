import SwiftUI

struct ChannelDetailView: View {
    @Environment(AppModel.self) private var model
    let channel: XChannel

    /// The full profile, for a channel opened from a post that carried only a name and picture.
    @State private var profile: XChannel?

    var body: some View {
        let feed = model.feeds.feed(for: channel)

        ScrollView {
            VStack(alignment: .leading, spacing: 56) {
                header(feed: feed)
                FeedGrid(
                    feed: feed,
                    emptyMessage: "\(channel.atHandle) hasn’t posted any videos recently.",
                    onRetry: { Task { await model.feeds.load(details, force: true) } },
                    onLoadMore: { Task { await model.feeds.loadMore(details) } }
                )
            }
            .padding(.horizontal, Theme.margin)
            .padding(.vertical, 60)
        }
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .horizontal)
        .task {
            async let videos: Void = model.feeds.load(channel)
            if channel.followerCount == nil || channel.bio == nil {
                profile = try? await model.client.channel(handle: channel.handle)
            }
            await videos
        }
    }

    private var details: XChannel { profile ?? model.feeds.details(for: channel) }

    private func header(feed: ChannelFeed) -> some View {
        let details = self.details
        let isSubscribed = model.feeds.isSubscribed(channel)

        return HStack(spacing: 48) {
            Avatar(channel: details, diameter: 220)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 18) {
                    Text(details.displayName).font(.title2.weight(.bold)).lineLimit(1)
                    if details.isVerified {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.title3)
                            .foregroundStyle(Theme.accent)
                            .accessibilityLabel("Verified")
                    }
                }
                Text(facts(details, feed: feed)).font(.callout).foregroundStyle(Theme.secondaryText)
                if let bio = details.bio, !bio.isEmpty {
                    Text(bio).font(.body).foregroundStyle(.white.opacity(0.85)).lineLimit(2).frame(maxWidth: 1100, alignment: .leading)
                }
                HStack(spacing: 26) {
                    if let newest = feed.videos.first {
                        Button { model.play(newest, in: feed.videos) } label: { Label("Play Latest", systemImage: "play.fill") }
                            .buttonStyle(PillButtonStyle())
                    }
                    Button {
                        if isSubscribed {
                            model.feeds.unsubscribe(from: channel)
                        } else {
                            model.feeds.subscribe(to: details)
                        }
                    } label: {
                        Label(isSubscribed ? "Subscribed" : "Subscribe", systemImage: isSubscribed ? "checkmark" : "plus")
                    }
                    .buttonStyle(PillButtonStyle(kind: isSubscribed ? .selected : .standard))
                    RefreshButton(isRefreshing: feed.status == .loading, identifier: "channel.refresh") {
                        await model.feeds.load(details, force: true)
                    }
                }
                .padding(.top, 14)
            }
            Spacer(minLength: 0)
        }
        .focusSection()
    }

    private func facts(_ channel: XChannel, feed: ChannelFeed) -> String {
        var facts = [channel.atHandle]
        if let followers = channel.followerCount { facts.append("\(DisplayFormat.count(followers)) followers") }
        if !feed.videos.isEmpty { facts.append("\(feed.videos.count)\(feed.next == nil ? "" : "+") videos") }
        return facts.joined(separator: "  ·  ")
    }
}
