import XCTest
@testable import XTubeOpus

/// Manual Refresh has to fetch again even when the feed was loaded moments ago, and a failed refresh
/// has to leave the videos already on screen alone.
@MainActor
final class RefreshTests: XCTestCase {
    private typealias Reply = StubURLProtocol.Reply

    /// What the stubbed X serves right now. Tests change it between loads.
    private final class Server: @unchecked Sendable {
        private let lock = NSLock()
        private var posts: [Int] = []
        private var failing = false
        private var timelineRequests = 0
        private var delaySeconds: TimeInterval = 0

        /// Hours ago of each post X currently lists, newest first.
        var newestFirst: [Int] {
            get { lock.withLock { posts } }
            set { lock.withLock { posts = newValue } }
        }

        var isFailing: Bool {
            get { lock.withLock { failing } }
            set { lock.withLock { failing = newValue } }
        }

        var delay: TimeInterval {
            get { lock.withLock { delaySeconds } }
            set { lock.withLock { delaySeconds = newValue } }
        }

        var requests: Int { lock.withLock { timelineRequests } }

        func reply() -> Reply {
            let sleepDuration = lock.withLock { () -> TimeInterval in
                timelineRequests += 1
                return delaySeconds
            }
            if sleepDuration > 0 {
                Thread.sleep(forTimeInterval: sleepDuration)
            }
            return lock.withLock {
                guard !failing else { return Reply(status: 500) }
                let posts = self.posts.map { hoursAgo in
                    Fixtures.post(
                        id: Fixtures.postID(at: Fixtures.referenceDate.addingTimeInterval(-3600 * Double(hoursAgo))),
                        text: "Post \(hoursAgo)"
                    )
                }
                return Reply(body: Fixtures.userTweets(posts))
            }
        }
    }

    private let spaceX = XChannel(
        handle: "SpaceX", displayName: "SpaceX", userID: "34743251", avatarURL: URL(string: "https://pbs.twimg.com/a.jpg")
    )

    private func makeStore(_ server: Server, name: String = #function) -> FeedStore {
        let suite = "XTubeOpusTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let storage = DefaultsStorage(defaults)
        storage.save([spaceX], key: "feed.subscriptions")

        let client = XClient(session: StubURLProtocol.session { request in
            if request.url!.path.hasSuffix("guest/activate.json") { return Reply(body: Data(#"{"guest_token":"123"}"#.utf8)) }
            return server.reply()
        })
        let store = FeedStore(client: client, storage: storage, cache: nil)
        XCTAssertEqual(store.subscriptions.map(\.handle), ["SpaceX"])
        return store
    }

    private func captions(_ store: FeedStore) -> [String] {
        store.feed(for: spaceX).videos.map(\.caption)
    }

    func testForcedChannelLoadFetchesAgainWhileAFreshFeedIsLeftAlone() async {
        let server = Server()
        server.newestFirst = [1]
        let store = makeStore(server)

        await store.load(spaceX)
        XCTAssertEqual(captions(store), ["Post 1"])
        let afterFirstLoad = server.requests

        server.newestFirst = [0, 1]
        await store.load(spaceX)
        XCTAssertEqual(server.requests, afterFirstLoad, "an automatic load within five minutes uses what is already loaded")
        XCTAssertEqual(captions(store), ["Post 1"])

        await store.load(spaceX, force: true)
        XCTAssertGreaterThan(server.requests, afterFirstLoad)
        XCTAssertEqual(captions(store), ["Post 0", "Post 1"])
    }

    func testFailedForcedChannelLoadKeepsTheVideosOnScreen() async {
        let server = Server()
        server.newestFirst = [1, 2]
        let store = makeStore(server)
        await store.load(spaceX)
        XCTAssertEqual(captions(store), ["Post 1", "Post 2"])

        server.isFailing = true
        await store.load(spaceX, force: true)
        XCTAssertEqual(captions(store), ["Post 1", "Post 2"])
        guard case .failed = store.feed(for: spaceX).status else {
            return XCTFail("the failure should be recorded, got \(store.feed(for: spaceX).status)")
        }

        server.isFailing = false
        server.newestFirst = [0, 1, 2]
        await store.load(spaceX, force: true)
        XCTAssertEqual(captions(store), ["Post 0", "Post 1", "Post 2"])
    }

    func testForcedRefreshAllFetchesEveryChannelAgain() async {
        let server = Server()
        server.newestFirst = [1]
        let store = makeStore(server)

        await store.refreshAll()
        XCTAssertEqual(captions(store), ["Post 1"])
        let afterFirstRefresh = server.requests

        server.newestFirst = [0, 1]
        await store.refreshAll()
        XCTAssertEqual(server.requests, afterFirstRefresh)

        await store.refreshAll(force: true)
        XCTAssertGreaterThan(server.requests, afterFirstRefresh)
        XCTAssertEqual(captions(store), ["Post 0", "Post 1"])
        XCTAssertFalse(store.isRefreshing)
    }

    func testFailedForcedRefreshAllKeepsTheVideosOnScreen() async {
        let server = Server()
        server.newestFirst = [1]
        let store = makeStore(server)
        await store.refreshAll(force: true)
        XCTAssertEqual(captions(store), ["Post 1"])

        server.isFailing = true
        await store.refreshAll(force: true)
        XCTAssertEqual(captions(store), ["Post 1"])
    }

    func testConcurrentForcedRefreshAllDoesNotDuplicateFetchOrClearIsRefreshingEarly() async {
        let baselineServer = Server()
        baselineServer.newestFirst = [1]
        let baselineStore = makeStore(baselineServer, name: #function + ".baseline")
        await baselineStore.refreshAll(force: true)
        let requestsPerRefresh = baselineServer.requests
        XCTAssertGreaterThan(requestsPerRefresh, 0)

        let server = Server()
        server.newestFirst = [1]
        server.delay = 0.25
        let store = makeStore(server)

        let first = Task { await store.refreshAll(force: true) }
        try? await Task.sleep(for: .milliseconds(40))
        XCTAssertTrue(store.isRefreshing, "first refresh should still be in flight")

        let second = Task { await store.refreshAll(force: true) }
        await second.value
        XCTAssertTrue(store.isRefreshing, "second overlapping call must not prematurely clear isRefreshing")

        await first.value
        XCTAssertFalse(store.isRefreshing)
        XCTAssertEqual(server.requests, requestsPerRefresh, "overlapping refreshAll must not trigger a duplicate network request")
    }

    func testRepeatedForcedRefreshAllFetchesEachTimeAndUpdatesTimestamp() async {
        let server = Server()
        server.newestFirst = [2]
        let store = makeStore(server)

        await store.refreshAll(force: true)
        let firstCount = server.requests
        let firstTimestamp = store.lastUpdatedAt
        XCTAssertNotNil(firstTimestamp)

        try? await Task.sleep(for: .milliseconds(20))
        server.newestFirst = [1, 2]
        await store.refreshAll(force: true)
        let secondCount = server.requests
        let secondTimestamp = store.lastUpdatedAt
        XCTAssertGreaterThan(secondCount, firstCount)
        XCTAssertNotNil(secondTimestamp)
        XCTAssertGreaterThanOrEqual(secondTimestamp!, firstTimestamp!)

        server.newestFirst = [0, 1, 2]
        await store.refreshAll(force: true)
        XCTAssertGreaterThan(server.requests, secondCount)
        XCTAssertEqual(captions(store), ["Post 0", "Post 1", "Post 2"])
    }

    func testEmptyFeedRefreshSucceedsAndRecoversWhenVideosArrive() async {
        let server = Server()
        server.newestFirst = []
        let store = makeStore(server)

        await store.refreshAll(force: true)
        XCTAssertTrue(store.allVideos.isEmpty)
        XCTAssertFalse(store.isRefreshing)
        XCTAssertNotNil(store.lastUpdatedAt)

        server.newestFirst = [0]
        await store.refreshAll(force: true)
        XCTAssertEqual(captions(store), ["Post 0"])
        XCTAssertFalse(store.isRefreshing)
    }

    func testDisplayFormatUpdatedLabel() {
        let now = Fixtures.referenceDate
        XCTAssertEqual(DisplayFormat.updated(now.addingTimeInterval(-10), now: now), "Updated just now")
        XCTAssertEqual(DisplayFormat.updated(now.addingTimeInterval(-300), now: now), "Updated 5m ago")
        XCTAssertEqual(DisplayFormat.updated(now.addingTimeInterval(-7200), now: now), "Updated 2h ago")
    }
}
