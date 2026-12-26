import XCTest
@testable import XTubeOpus

final class XPayloadParserTests: XCTestCase {
    private let id = "2135872561263280290"

    // MARK: - Timelines

    func testUserVideoTimelineReadsTheGridModuleAndItsCursor() {
        let page = XPayloadParser.timelinePage(Fixtures.relayTimeline(
            field: "profile_user_video_timeline",
            entries: [Fixtures.module([Fixtures.post(id: id), Fixtures.post(id: "2135776521587409221")])],
            cursor: "NEXT"
        ))
        XCTAssertEqual(page.videos.map(\.postID), [id, "2135776521587409221"])
        XCTAssertEqual(page.bottomCursor, "NEXT")
    }

    func testLaterPagesArriveAsModuleItems() {
        let page = XPayloadParser.timelinePage(Fixtures.relayTimeline(
            field: "profile_user_video_timeline", entries: [], cursor: "NEXT", moduleItems: [Fixtures.post(id: id)]
        ))
        XCTAssertEqual(page.videos.map(\.postID), [id])
        XCTAssertEqual(page.bottomCursor, "NEXT")
    }

    func testUserOriginalsTimelineForGuestsHasNoCursor() {
        let page = XPayloadParser.timelinePage(Fixtures.relayTimeline(
            field: "profile_user_originals_timeline", entries: [Fixtures.item(Fixtures.post(id: id))]
        ))
        XCTAssertEqual(page.videos.count, 1)
        XCTAssertNil(page.bottomCursor)
    }

    func testHomeLatestTimeline() {
        let page = XPayloadParser.timelinePage(Fixtures.homeLatest(
            [Fixtures.post(id: id, handle: "Tesla"), Fixtures.textPost(id: "2135776521587409221")], cursor: "OLDER"
        ))
        XCTAssertEqual(page.videos.map(\.author.handle), ["Tesla"])
        XCTAssertEqual(page.bottomCursor, "OLDER")
    }

    func testUserTweetsIncludesThePinnedPost() {
        let page = XPayloadParser.timelinePage(Fixtures.userTweets(
            [Fixtures.post(id: id)], cursor: "OLDER", pinned: Fixtures.post(id: "2000000000000000000")
        ))
        XCTAssertEqual(page.videos.map(\.postID), ["2000000000000000000", id])
        XCTAssertEqual(page.bottomCursor, "OLDER")
    }

    func testEmptyCursorsAndEmptyPagesEndTheTimeline() {
        XCTAssertNil(XPayloadParser.timelinePage(Fixtures.userTweets([Fixtures.post(id: id)], cursor: "")).bottomCursor)
        XCTAssertNil(XPayloadParser.timelinePage(Fixtures.userTweets([], cursor: "AGAIN")).bottomCursor)
    }

    func testAPageOfTextPostsKeepsItsCursor() {
        let page = XPayloadParser.timelinePage(Fixtures.userTweets([Fixtures.textPost(id: id)], cursor: "OLDER"))
        XCTAssertTrue(page.videos.isEmpty)
        XCTAssertEqual(page.bottomCursor, "OLDER")
    }

    func testGarbageIsAnEmptyPage() {
        for body in ["", "<html>", "[]", #"{"errors":[{"code":88}]}"#, #"{"data":{"user":{}}}"#] {
            let page = XPayloadParser.timelinePage(Data(body.utf8))
            XCTAssertTrue(page.videos.isEmpty)
            XCTAssertNil(page.bottomCursor)
        }
    }

    // MARK: - Posts

    func testPostFields() throws {
        let video = try XCTUnwrap(XPayloadParser.video(fromPost: JSON(Fixtures.post(id: id, text: "Splashdown &amp; recovery https://t.co/abc123"))))
        XCTAssertEqual(video.caption, "Splashdown & recovery")
        XCTAssertEqual(video.viewCount, 1200)
        XCTAssertEqual(video.duration, 92.5)
        XCTAssertEqual(video.resolutionLabel, "4K")
        XCTAssertEqual(video.author.handle, "SpaceX")
        XCTAssertEqual(video.author.avatarURL?.absoluteString, "https://pbs.twimg.com/profile_images/1/SpaceX_400x400.jpg")
        XCTAssertEqual(video.thumbnailURL?.query, "format=jpg&name=large")
        XCTAssertEqual(video.clips.first?.variants.count, 3)
    }

    func testMultipleClipsStayTogether() {
        let post = Fixtures.post(id: id, media: [Fixtures.videoMedia(id: "1"), ["type": "photo"], Fixtures.videoMedia(id: "2")])
        XCTAssertEqual(XPayloadParser.video(fromPost: JSON(post))?.clips.map(\.mediaID), ["1", "2"])
    }

    func testRepostKeepsTheOriginalAuthorAndUsesTheRepostTime() throws {
        let post = Fixtures.repost(id: id, by: "elonmusk", of: Fixtures.post(id: "2100000000000000000", handle: "SpaceX"))
        let video = try XCTUnwrap(XPayloadParser.video(fromPost: JSON(post)))
        XCTAssertEqual(video.postID, "2100000000000000000")
        XCTAssertEqual(video.author.handle, "SpaceX")
        XCTAssertEqual(video.repostedBy, "elonmusk")
        XCTAssertEqual(video.createdAt, XPayloadParser.snowflakeDate(id))
    }

    func testVisibilityWrapperIsOpenedAndTombstonesAreSkipped() {
        let wrapped: Fixtures.Object = ["__typename": "TweetWithVisibilityResults", "tweet": Fixtures.post(id: id)]
        XCTAssertEqual(XPayloadParser.video(fromPost: JSON(wrapped))?.postID, id)
        XCTAssertNil(XPayloadParser.video(fromPost: JSON(["__typename": "TweetTombstone"])))
        XCTAssertNil(XPayloadParser.video(fromPost: JSON(Fixtures.textPost(id: id))))
    }

    // MARK: - Broadcasts

    func testBroadcastCard() throws {
        let post = Fixtures.broadcastPost(id: id, broadcastID: "2dKrPqEaKJeVlP", state: "RUNNING")
        let video = try XCTUnwrap(XPayloadParser.video(fromPost: JSON(post)))
        XCTAssertEqual(video.id, "broadcast:2dKrPqEaKJeVlP")
        XCTAssertTrue(video.isLive)
        XCTAssertEqual(video.title, "Starlink Mission")
        XCTAssertEqual(video.broadcast?.mediaKey, "28_\(id)")
        XCTAssertEqual(video.resolutionLabel, "4K")
        XCTAssertEqual(video.thumbnailURL?.absoluteString, "https://pbs.twimg.com/media/abc?format=jpg&name=large")
    }

    func testEndedBroadcastIsAReplayAndAScheduledOneIsSkipped() {
        let ended = XPayloadParser.video(fromPost: JSON(Fixtures.broadcastPost(id: id, broadcastID: "a", state: "ENDED")))
        XCTAssertEqual(ended?.isReplay, true)
        XCTAssertNil(XPayloadParser.video(fromPost: JSON(Fixtures.broadcastPost(id: id, broadcastID: "a", state: "NOT_STARTED"))))
    }

    // MARK: - Dates

    /// Post IDs and creation times taken from the same live reply.
    func testSnowflakeDateMatchesWhatXReports() throws {
        for (postID, reported) in [
            ("2135872561263280290", "Wed Dec 23 22:57:55 +0000 2026"),
            ("2135109818964717922", "Mon Dec 21 20:27:03 +0000 2026"),
            ("2082992721304641861", "Fri Jul 31 00:52:19 +0000 2026")
        ] {
            let decoded = try XCTUnwrap(XPayloadParser.snowflakeDate(postID))
            let expected = try XCTUnwrap(XPayloadParser.legacyDate(reported))
            XCTAssertEqual(decoded.timeIntervalSince(expected), 0.5, accuracy: 0.5)
        }
    }

    func testSnowflakeDateRejectsWhatIsNotAPostID() {
        for invalid in [nil, "", "abc", "20"] { XCTAssertNil(XPayloadParser.snowflakeDate(invalid)) }
    }

    func testLegacyDate() {
        XCTAssertEqual(XPayloadParser.legacyDate("Wed Dec 23 16:50:50 +0000 2026")?.timeIntervalSince1970, 1_798_044_650)
        XCTAssertNil(XPayloadParser.legacyDate("yesterday"))
    }

    // MARK: - Following

    func testFollowingTimelinePageParsesRelayUsersAndBottomCursor() {
        func page(cursor: String) -> FollowingPage {
            XPayloadParser.followingTimelinePage(Fixtures.data([
                "data": [
                    "user_result_by_screen_name": [
                        "result": [
                            "following_timeline": [
                                "timeline": [
                                    "instructions": [[
                                        "type": "TimelineAddEntries",
                                        "entries": [
                                            [
                                                "entryId": "user-1",
                                                "content": [
                                                    "itemContent": [
                                                        "user_results": [
                                                            "result": [
                                                                "rest_id": "11348282",
                                                                "core": ["screen_name": "NASA", "name": "NASA"],
                                                                "avatar": ["image_url": "https://pbs.twimg.com/profile_images/1/nasa_normal.jpg"],
                                                                "verification": ["is_blue_verified": true],
                                                                "relationship_counts": ["followers": 80000000]
                                                            ]
                                                        ]
                                                    ]
                                                ]
                                            ],
                                            [
                                                "entryId": "cursor-bottom-1",
                                                "content": ["cursorType": "Bottom", "value": cursor]
                                            ]
                                        ]
                                    ]]
                                ]
                            ]
                        ]
                    ]
                ]
            ]))
        }

        let first = page(cursor: "17923456|17923456")
        XCTAssertEqual(first.channels.map(\.handle), ["NASA"])
        XCTAssertEqual(first.channels.first?.userID, "11348282")
        XCTAssertEqual(first.channels.first?.isVerified, true)
        XCTAssertEqual(first.nextCursor, "17923456|17923456")

        XCTAssertNil(page(cursor: "0|17923456").nextCursor)
    }

    func testFollowingPageStopsAtCursorZero() {
        func page(cursor: String) -> FollowingPage {
            XPayloadParser.followingPage(Fixtures.data(["users": [["screen_name": "nasa", "name": "NASA", "id_str": "11348282"]], "next_cursor_str": cursor]))
        }
        XCTAssertEqual(page(cursor: "17").nextCursor, "17")
        XCTAssertEqual(page(cursor: "17").channels.map(\.handle), ["nasa"])
        XCTAssertNil(page(cursor: "0").nextCursor)
    }
}
