import XCTest
@testable import XTubeOpus

@MainActor
final class StoreTests: XCTestCase {
    /// Each test gets its own defaults, so nothing leaks into the app or into another test.
    private func makeStorage(_ name: String = #function) -> DefaultsStorage {
        let suite = "XTubeOpusTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return DefaultsStorage(defaults)
    }

    // MARK: - Playback progress

    func testProgressSurvivesARelaunch() {
        let storage = makeStorage()
        let video = Fixtures.video("100", caption: "Static fire")
        let progress = PlaybackProgress(clipIndex: 1, position: 42, duration: 300)
        LibraryStore(storage: storage).recordWatch(video, progress: progress)

        let relaunched = LibraryStore(storage: storage)
        XCTAssertEqual(relaunched.progress(for: video), progress)
        XCTAssertEqual(relaunched.continueWatching.map(\.id), [video.id])
    }

    func testOpeningAVideoAgainKeepsItsPosition() {
        let library = LibraryStore(storage: makeStorage())
        let first = Fixtures.video("100"), second = Fixtures.video("200")
        library.recordWatch(first, progress: PlaybackProgress(clipIndex: 0, position: 42, duration: 300))
        library.recordWatch(second)
        library.recordWatch(first)
        XCTAssertEqual(library.history.map(\.video.postID), ["100", "200"])
        XCTAssertEqual(library.progress(for: first)?.position, 42)
    }

    func testOnlyUnfinishedVideosAreResumable() {
        func isResumable(_ position: Double, of duration: Double) -> Bool {
            PlaybackProgress(clipIndex: 0, position: position, duration: duration).isResumable
        }
        XCTAssertTrue(isResumable(60, of: 300))
        XCTAssertFalse(isResumable(2, of: 300), "barely started")
        XCTAssertFalse(isResumable(290, of: 300), "in the credits")
        XCTAssertFalse(isResumable(6, of: 10), "too short to matter")
        XCTAssertFalse(isResumable(10, of: 0), "unknown length")
        XCTAssertEqual(PlaybackProgress(clipIndex: 0, position: 400, duration: 300).fraction, 1)
    }

    func testHistoryIsCappedAndCanBeCleared() {
        let storage = makeStorage()
        let library = LibraryStore(storage: storage)
        for index in 0..<(LibraryStore.maximumHistory + 10) { library.recordWatch(Fixtures.video("\(index)")) }
        XCTAssertEqual(library.history.count, LibraryStore.maximumHistory)
        library.clearHistory()
        XCTAssertTrue(LibraryStore(storage: storage).history.isEmpty)
    }

    func testWatchLater() {
        let storage = makeStorage()
        let library = LibraryStore(storage: storage)
        let video = Fixtures.video("100")
        library.toggleSaved(video)
        XCTAssertTrue(LibraryStore(storage: storage).isSaved(video))
        library.toggleSaved(video)
        XCTAssertFalse(LibraryStore(storage: storage).isSaved(video))
    }

    // MARK: - Preferences

    func testPreferencesPersist() {
        let storage = makeStorage()
        let preferences = Preferences(storage: storage)
        XCTAssertEqual(preferences.quality, .automatic)
        XCTAssertTrue(preferences.autoPlayNext)
        preferences.quality = .maximum
        preferences.autoPlayNext = false
        XCTAssertEqual(Preferences(storage: storage).quality, .maximum)
        XCTAssertFalse(Preferences(storage: storage).autoPlayNext)
    }

    func testQualityPicksARendition() {
        func variant(_ name: String, bitrate: Int? = nil) -> VideoVariant {
            VideoVariant(
                url: URL(string: "https://video.twimg.com/\(name)")!, contentType: bitrate == nil ? "application/x-mpegURL" : "video/mp4", bitrate: bitrate
            )
        }
        let stream = variant("a.m3u8")
        let hd = variant("vid/avc1/1280x720/a.mp4", bitrate: 2), full = variant("vid/avc1/1920x1080/a.mp4", bitrate: 10)
        let ultra = variant("vid/avc1/3840x2160/a.mp4", bitrate: 25)

        XCTAssertEqual(VideoQuality.automatic.preferredVariant(in: [hd, ultra, stream]), stream)
        XCTAssertEqual(VideoQuality.maximum.preferredVariant(in: [hd, stream, ultra, full]), ultra)
        XCTAssertEqual(VideoQuality.fullHD.preferredVariant(in: [ultra, full, hd]), full)
        XCTAssertEqual(VideoQuality.dataSaver.preferredVariant(in: [ultra, full, hd]), hd)
        XCTAssertNil(VideoQuality.automatic.preferredVariant(in: []))
    }

    // MARK: - Feeds

    func testRefreshKeepsOlderPagesAndTheirCursor() {
        var feed = Feed<String>()
        feed.refresh(with: [Fixtures.video("300", hoursAgo: 1)], next: "A")
        feed.append([Fixtures.video("200", hoursAgo: 2), Fixtures.video("100", hoursAgo: 3)], next: "B")
        feed.refresh(with: [Fixtures.video("400"), Fixtures.video("300", hoursAgo: 1)], next: "A2")
        XCTAssertEqual(feed.videos.map(\.postID), ["400", "300", "200", "100"])
        XCTAssertEqual(feed.next, "B")
    }

    func testSubscriptionsStartWithTheDefaultsAndPersist() {
        let storage = makeStorage()
        let client = XClient(session: StubURLProtocol.session { _ in StubURLProtocol.Reply(status: 500) })
        let feeds = FeedStore(client: client, storage: storage, cache: nil)
        XCTAssertEqual(feeds.subscriptions.map(\.handle), ["SpaceX", "Tesla", "elonmusk", "ElectricRob"])
        feeds.unsubscribe(from: feeds.subscriptions[1])
        XCTAssertEqual(
            FeedStore(client: client, storage: storage, cache: nil).subscriptions.map(\.handle), ["SpaceX", "elonmusk", "ElectricRob"]
        )
    }

    // MARK: - Search

    func testSearchTargets() {
        XCTAssertEqual(SearchTarget("https://x.com/SpaceX/status/2135872561263280290?s=20"), .post(id: "2135872561263280290"))
        XCTAssertEqual(SearchTarget("@SpaceX"), .handle("SpaceX", isExplicit: true))
        XCTAssertEqual(SearchTarget("https://twitter.com/Tesla/media"), .handle("Tesla", isExplicit: true))
        XCTAssertEqual(SearchTarget("starship"), .handle("starship", isExplicit: false))
        XCTAssertEqual(SearchTarget("starship landing"), .text)
        XCTAssertEqual(SearchTarget(""), .text)
    }

    func testDisplayFormats() {
        XCTAssertEqual(DisplayFormat.duration(65), "1:05")
        XCTAssertEqual(DisplayFormat.duration(3_725), "1:02:05")
        XCTAssertEqual(DisplayFormat.count(999), "999")
        XCTAssertEqual(DisplayFormat.count(1_250), "1.2K")
        XCTAssertEqual(DisplayFormat.count(38_400_000), "38.4M")
        XCTAssertEqual(DisplayFormat.relative(Fixtures.referenceDate, now: Fixtures.referenceDate.addingTimeInterval(7_300)), "2h ago")
    }
}
