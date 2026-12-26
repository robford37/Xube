import XCTest
@testable import XTubeOpus

final class VideoDeduplicatorTests: XCTestCase {
    private let caption = "Falcon 9 lands on the droneship"

    func testCollapsesTheSamePostBroadcastAndMedia() {
        let live = Broadcast(broadcastID: "1abc", mediaKey: "28_1", isLive: false)
        let merged = VideoDeduplicator.merge([
            Fixtures.video("100", hoursAgo: 1),
            Fixtures.video("100", hoursAgo: 1),
            Fixtures.video("200", hoursAgo: 2, mediaID: "shared"),
            Fixtures.video("300", hoursAgo: 3, handle: "Tesla", mediaID: "shared"),
            Fixtures.video("400", hoursAgo: 4, broadcast: live),
            Fixtures.video("500", hoursAgo: 5, broadcast: live)
        ])
        XCTAssertEqual(merged.map(\.postID), ["100", "200", "400"])
    }

    func testCollapsesARepeatedCaptionWithin48Hours() {
        let merged = VideoDeduplicator.merge([
            Fixtures.video("200", hoursAgo: 0, caption: caption),
            Fixtures.video("100", hoursAgo: 47.9, caption: "FALCON 9 lands, on the droneship! https://t.co/abc")
        ])
        XCTAssertEqual(merged.map(\.postID), ["200"])
    }

    func testKeepsARepeatedCaptionAfter48Hours() {
        let merged = VideoDeduplicator.merge([
            Fixtures.video("200", hoursAgo: 0, caption: caption),
            Fixtures.video("100", hoursAgo: 48, caption: caption)
        ])
        XCTAssertEqual(merged.map(\.postID), ["200", "100"])
    }

    func testDailySeriesWithOneCaptionIsThinnedOutInsteadOfCollapsing() {
        let merged = VideoDeduplicator.merge((0..<7).map { day in
            Fixtures.video("\(900 - day)", hoursAgo: Double(day) * 24, caption: caption)
        })
        XCTAssertEqual(merged.map(\.postID), ["900", "898", "896", "894"])
    }

    func testDifferentAuthorsMayShareACaption() {
        let merged = VideoDeduplicator.merge([
            Fixtures.video("200", caption: caption, handle: "SpaceX"),
            Fixtures.video("100", caption: caption, handle: "Tesla")
        ])
        XCTAssertEqual(merged.count, 2)
    }

    func testShortOrMissingCaptionsNeverMatch() {
        let merged = VideoDeduplicator.merge([
            Fixtures.video("400", caption: "Wow"), Fixtures.video("300", caption: "Wow"),
            Fixtures.video("200", caption: "🚀🚀🚀"), Fixtures.video("100", caption: "")
        ])
        XCTAssertEqual(merged.count, 4)
    }

    func testBroadcastsMayShareATitle() {
        let merged = VideoDeduplicator.merge(["a", "b"].enumerated().map { index, id in
            Fixtures.video(
                "\(index)", hoursAgo: Double(index) * 20, caption: "Starlink Mission",
                broadcast: Broadcast(broadcastID: id, mediaKey: nil, isLive: false)
            )
        })
        XCTAssertEqual(merged.count, 2)
    }

    func testKeepsTheBetterCopy() {
        let small = Fixtures.video("200", caption: caption, size: PixelSize(width: 1280, height: 720))
        let large = Fixtures.video("100", hoursAgo: 1, caption: caption, size: PixelSize(width: 3840, height: 2160))
        XCTAssertEqual(VideoDeduplicator.merge([small, large]).first?.postID, "100")

        let shared = Fixtures.video("300", caption: caption, mediaID: "m", repostedBy: "Tesla")
        let original = Fixtures.video("300", hoursAgo: 1, caption: caption, mediaID: "m")
        XCTAssertNil(VideoDeduplicator.merge([shared, original]).first?.repostedBy)
    }

    func testOrderIsStrictlyNewestFirst() {
        let shuffled = (0..<200).map { Fixtures.video("\(1000 + $0)", hoursAgo: Double(($0 * 73) % 200) * 1.5) }
        let merged = VideoDeduplicator.merge(shuffled)
        XCTAssertEqual(merged.count, 200)
        for (newer, older) in zip(merged, merged.dropFirst()) {
            XCTAssertGreaterThan(newer.createdAt, older.createdAt)
        }
    }

    func testTiesAreBrokenByPostIDSoOrderIsStable() {
        let videos = ["99", "100", "101"].map { Fixtures.video($0) }
        XCTAssertEqual(VideoDeduplicator.merge(videos).map(\.postID), ["101", "100", "99"])
        XCTAssertEqual(VideoDeduplicator.merge(videos.reversed()).map(\.postID), ["101", "100", "99"])
    }

    func testMergingAMergedFeedChangesNothing() {
        let merged = VideoDeduplicator.merge((0..<40).map {
            Fixtures.video("\(500 - $0)", hoursAgo: Double($0) * 11, caption: $0.isMultiple(of: 3) ? caption : "Clip number \($0)")
        })
        XCTAssertEqual(VideoDeduplicator.merge(merged), merged)
    }
}
