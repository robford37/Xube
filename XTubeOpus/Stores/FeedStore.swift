import Foundation
import Observation

enum LoadStatus: Equatable, Sendable {
    case idle
    case loading
    case loaded
    case failed(String)
}

/// One scrollable list of videos and how far into it we are.
struct Feed<Cursor: Hashable & Sendable>: Sendable {
    var videos: [XVideo] = []
    var next: Cursor?
    var status = LoadStatus.idle
    var isLoadingMore = false
    var loadMoreError: String?
    var loadedAt: Date?

    /// Nothing to show yet, but an answer is on its way.
    var isLoadingFirstPage: Bool { videos.isEmpty && (status == .loading || status == .idle) }

    func isFresh(within interval: TimeInterval, now: Date = Date()) -> Bool {
        loadedAt.map { now.timeIntervalSince($0) < interval } ?? false
    }

    /// Folds a reload into what is already on screen, so that older pages the viewer loaded stay put.
    mutating func refresh(with newest: [XVideo], next: Cursor?) {
        let hadOlderPages = loadedAt != nil && videos.count > newest.count
        videos = VideoDeduplicator.merge(newest + videos)
        if !hadOlderPages { self.next = next }
        status = .loaded
        loadedAt = Date()
        loadMoreError = nil
    }

    mutating func append(_ older: [XVideo], next: Cursor?) {
        videos = VideoDeduplicator.merge(videos + older)
        self.next = next
        isLoadingMore = false
        loadMoreError = nil
    }
}

typealias ChannelFeed = Feed<ChannelCursor>
typealias FollowingFeed = Feed<String>

/// Owns every video list in the app: per channel, the combined Home feed, and Following.
@MainActor
@Observable
final class FeedStore {
    private static let freshness: TimeInterval = 5 * 60
    private static let maximumConcurrentLoads = 5

    private(set) var subscriptions: [XChannel]
    private(set) var channelFeeds: [String: ChannelFeed] = [:]
    private(set) var following = FollowingFeed()
    /// Every subscribed channel merged into one timeline.
    private(set) var allVideos: [XVideo] = []
    private(set) var isRefreshing = false
    private(set) var isLoadingMoreForAll = false

    @ObservationIgnored var onSessionExpired: (() -> Void)?
    @ObservationIgnored private let client: XClient
    @ObservationIgnored private let cache: FeedCache?
    @ObservationIgnored private let storage: DefaultsStorage
    @ObservationIgnored private var rebuildTask: Task<Void, Never>?
    @ObservationIgnored private var accountGeneration = 0

    private static let subscriptionsKey = "feed.subscriptions"

    init(client: XClient, storage: DefaultsStorage = DefaultsStorage(), cache: FeedCache? = FeedCache()) {
        self.client = client
        self.storage = storage
        self.cache = cache
        subscriptions = storage.load([XChannel].self, key: Self.subscriptionsKey) ?? XChannel.defaults
    }

    // MARK: - Subscriptions

    func isSubscribed(_ channel: XChannel) -> Bool {
        subscriptions.contains { $0.id == channel.id }
    }

    func subscribe(to channel: XChannel) {
        guard !isSubscribed(channel) else { return }
        subscriptions.append(channel)
        persistSubscriptions()
        Task { await load(channel) }
    }

    func unsubscribe(from channel: XChannel) {
        subscriptions.removeAll { $0.id == channel.id }
        persistSubscriptions()
    }

    func resetSubscriptions() {
        subscriptions = XChannel.defaults
        persistSubscriptions()
        Task { await refreshAll() }
    }

    private func persistSubscriptions() {
        storage.save(subscriptions, key: Self.subscriptionsKey)
        scheduleRebuild()
    }

    // MARK: - Channels

    func feed(for channel: XChannel) -> ChannelFeed {
        channelFeeds[channel.id] ?? ChannelFeed()
    }

    /// The most complete record of a channel, for a caller that only has what a post said about its author.
    func details(for channel: XChannel) -> XChannel {
        subscriptions.first { $0.id == channel.id } ?? channel
    }

    func load(_ channel: XChannel, force: Bool = false) async {
        let current = feed(for: channel)
        guard current.status != .loading, force || !current.isFresh(within: Self.freshness) else { return }
        channelFeeds[channel.id, default: ChannelFeed()].status = .loading

        do {
            let page = try await client.firstPage(of: channel)
            channelFeeds[channel.id, default: ChannelFeed()].refresh(with: page.videos, next: page.next)
            update(page.channel)
            if page.sessionExpired { onSessionExpired?() }
        } catch {
            channelFeeds[channel.id, default: ChannelFeed()].status = .failed(error.localizedDescription)
        }
        scheduleRebuild()
    }

    func loadMore(_ channel: XChannel) async {
        let current = feed(for: channel)
        guard let cursor = current.next, !current.isLoadingMore else { return }
        channelFeeds[channel.id]?.isLoadingMore = true
        do {
            let page = try await client.nextPage(of: details(for: channel), after: cursor)
            channelFeeds[channel.id]?.append(page.videos, next: page.next)
        } catch {
            channelFeeds[channel.id]?.isLoadingMore = false
            channelFeeds[channel.id]?.loadMoreError = error.localizedDescription
            if error as? XClientError == .sessionExpired { onSessionExpired?() }
        }
        scheduleRebuild()
    }

    private func update(_ channel: XChannel) {
        guard let index = subscriptions.firstIndex(where: { $0.id == channel.id }), subscriptions[index] != channel else { return }
        subscriptions[index] = channel
        storage.save(subscriptions, key: Self.subscriptionsKey)
    }

    // MARK: - All channels

    func restoreCache() async {
        guard let snapshot = await cache?.load() else { return }
        for (id, videos) in snapshot.videosByChannel where channelFeeds[id] == nil {
            channelFeeds[id] = ChannelFeed(videos: videos)
        }
        scheduleRebuild()
    }

    /// Latest successful refresh timestamp across subscribed channels.
    var lastUpdatedAt: Date? {
        subscriptions.compactMap { channelFeeds[$0.id]?.loadedAt }.max()
    }

    func refreshAll(force: Bool = false) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        await withTaskGroup(of: Void.self) { group in
            var waiting = subscriptions.makeIterator()
            for _ in 0..<Self.maximumConcurrentLoads {
                guard let channel = waiting.next() else { break }
                group.addTask { await self.load(channel, force: force) }
            }
            while await group.next() != nil {
                if let channel = waiting.next() {
                    group.addTask { await self.load(channel, force: force) }
                }
            }
        }
        await confirmLiveBroadcasts()
        await saveCache()
    }

    var canLoadMoreForAll: Bool { subscriptions.contains { feed(for: $0).next != nil } }

    /// Extends the channels whose loaded history is shortest, which is where the combined timeline has gaps.
    func loadMoreForAll() async {
        guard !isLoadingMoreForAll else { return }
        isLoadingMoreForAll = true
        defer { isLoadingMoreForAll = false }

        let shallowest = subscriptions
            .filter { feed(for: $0).next != nil }
            .sorted { oldestDate(in: $0) > oldestDate(in: $1) }
            .prefix(3)
        await withTaskGroup(of: Void.self) { group in
            for channel in shallowest {
                group.addTask { await self.loadMore(channel) }
            }
        }
    }

    private func oldestDate(in channel: XChannel) -> Date {
        feed(for: channel).videos.last?.createdAt ?? .distantPast
    }

    /// Merging thousands of captions is too slow for the main thread, and several channels usually
    /// finish loading together, so rebuilds are batched and run in the background.
    private func scheduleRebuild() {
        rebuildTask?.cancel()
        let videos = subscriptions.flatMap { feed(for: $0).videos }
        rebuildTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let merged = await Task.detached(priority: .userInitiated) { VideoDeduplicator.merge(videos) }.value
            guard !Task.isCancelled else { return }
            allVideos = merged
        }
    }

    private func saveCache() async {
        guard let cache else { return }
        let videos = subscriptions.reduce(into: [String: [XVideo]]()) { result, channel in
            result[channel.id] = Array(feed(for: channel).videos.prefix(40))
        }
        await cache.save(FeedCache.Snapshot(videosByChannel: videos))
    }

    // MARK: - Live

    var liveNow: [XVideo] {
        VideoDeduplicator.merge((allVideos + following.videos).filter(\.isLive))
    }

    var replays: [XVideo] {
        VideoDeduplicator.merge((allVideos + following.videos).filter(\.isReplay))
    }

    /// A post keeps saying "live" for as long as it is cached, so X is asked before anything claims to be on air.
    private func confirmLiveBroadcasts() async {
        let candidates = channelFeeds.values.flatMap(\.videos) + following.videos
        for id in Set(candidates.filter(\.isLive).compactMap { $0.broadcast?.broadcastID }) {
            if let isLive = try? await client.isLive(broadcastID: id), !isLive { markEnded(id) }
        }
    }

    func markEnded(_ broadcastID: String) {
        func end(_ videos: inout [XVideo]) {
            for index in videos.indices where videos[index].broadcast?.broadcastID == broadcastID {
                videos[index].broadcast?.isLive = false
            }
        }
        for key in channelFeeds.keys { end(&channelFeeds[key]!.videos) }
        end(&following.videos)
        scheduleRebuild()
    }

    // MARK: - Following

    func loadFollowing(force: Bool = false) async {
        guard following.status != .loading, force || !following.isFresh(within: Self.freshness) else { return }
        let generation = accountGeneration
        following.status = .loading
        do {
            let page = try await client.followingFeed(cursor: nil)
            guard generation == accountGeneration else { return }
            following.refresh(with: page.videos, next: page.bottomCursor)
        } catch {
            guard generation == accountGeneration else { return }
            following.status = .failed(error.localizedDescription)
            if error as? XClientError == .sessionExpired { onSessionExpired?() }
        }
    }

    func loadMoreFollowing() async {
        guard let cursor = following.next, !following.isLoadingMore else { return }
        let generation = accountGeneration
        following.isLoadingMore = true
        do {
            // Following is mostly text, so read ahead until there is something new to watch.
            var walker = CursorWalker(start: cursor)
            var videos: [XVideo] = []
            for _ in 0..<4 {
                let page = try await client.followingFeed(cursor: walker.current)
                videos += page.videos
                guard walker.advance(to: page.bottomCursor), videos.count < 12 else { break }
            }
            guard generation == accountGeneration else { return }
            following.append(videos, next: walker.hasMore ? walker.current : nil)
        } catch {
            guard generation == accountGeneration else { return }
            following.isLoadingMore = false
            following.loadMoreError = error.localizedDescription
            if error as? XClientError == .sessionExpired { onSessionExpired?() }
        }
    }

    /// Call after signing in or out: feeds differ by account, and cursors aren't transferable.
    func accountChanged(isSignedIn: Bool) async {
        accountGeneration += 1
        following = FollowingFeed()
        for key in channelFeeds.keys {
            channelFeeds[key]?.next = nil
            channelFeeds[key]?.status = .idle
            channelFeeds[key]?.loadedAt = nil
            channelFeeds[key]?.isLoadingMore = false
        }
        async let channels: Void = refreshAll(force: true)
        if isSignedIn { await loadFollowing(force: true) }
        await channels
    }

    // MARK: - Search

    func search(_ query: String) -> [XVideo] {
        let terms = query.lowercased().split(separator: " ")
        guard !terms.isEmpty else { return [] }
        let videos = channelFeeds.values.flatMap(\.videos) + following.videos
        return VideoDeduplicator.merge(videos.filter { video in
            let text = "\(video.caption) \(video.author.handle) \(video.author.displayName)".lowercased()
            return terms.allSatisfy { text.contains($0) }
        })
    }
}
