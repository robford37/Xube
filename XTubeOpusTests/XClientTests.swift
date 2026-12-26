import XCTest
@testable import XTubeOpus

final class XClientTests: XCTestCase {
    private typealias Reply = StubURLProtocol.Reply

    private let spaceX = XChannel(
        handle: "SpaceX", displayName: "SpaceX", userID: "34743251", avatarURL: URL(string: "https://pbs.twimg.com/a.jpg")
    )
    private let account = XAccount(
        authToken: String(repeating: "a", count: 40), ct0: "old", userID: "1", handle: "rob", displayName: "Rob", isVerified: false, signedInAt: Date()
    )

    /// IDs that decode to one hour apart, newest first.
    private func postID(hoursAgo: Int) -> String {
        Fixtures.postID(at: Fixtures.referenceDate.addingTimeInterval(-3600 * Double(hoursAgo)))
    }

    private func client(_ route: @escaping (_ operation: String, _ variables: JSON, _ request: URLRequest) -> Reply) -> XClient {
        XClient(session: StubURLProtocol.session { request in
            let url = request.url!
            if url.path.hasSuffix("guest/activate.json") { return Reply(body: Data(#"{"guest_token":"123"}"#.utf8)) }
            let variables = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "variables" }?.value ?? ""
            return route(url.lastPathComponent, JSON(data: Data(variables.utf8)), request)
        })
    }

    private func operations() -> [String] { StubURLProtocol.requests.compactMap { $0.url?.lastPathComponent } }

    // MARK: - Guests

    func testGuestsGetNewestPostsAndHistoryInOrder() async throws {
        let client = client { operation, variables, _ in
            switch (operation, variables["cursor"].string) {
            case ("UserOriginalsTimeline", _):
                Reply(body: Fixtures.relayTimeline(
                    field: "profile_user_originals_timeline", entries: [Fixtures.item(Fixtures.post(id: self.postID(hoursAgo: 0), text: "Newest"))]
                ))
            case ("UserTweets", nil):
                Reply(body: Fixtures.userTweets([Fixtures.post(id: self.postID(hoursAgo: 5), text: "Older video")], cursor: "A"))
            case ("UserTweets", "A"):
                Reply(body: Fixtures.userTweets([Fixtures.post(id: self.postID(hoursAgo: 9), text: "Oldest video")], cursor: ""))
            default:
                Reply(status: 404)
            }
        }
        let page = try await client.firstPage(of: spaceX)
        XCTAssertEqual(page.videos.map(\.caption), ["Newest", "Older video", "Oldest video"])
        XCTAssertNil(page.next)
    }

    func testARepeatedCursorEndsPaginationInsteadOfLooping() async throws {
        let client = client { operation, _, _ in
            operation == "UserTweets"
                ? Reply(body: Fixtures.userTweets([Fixtures.post(id: self.postID(hoursAgo: 1))], cursor: "SAME"))
                : Reply(status: 404)
        }
        let page = try await client.firstPage(of: spaceX)
        XCTAssertEqual(page.videos.count, 1)
        XCTAssertNil(page.next)
        XCTAssertEqual(operations().filter { $0 == "UserTweets" }.count, 2)
    }

    func testNextPageSkipsPagesOfTextPosts() async throws {
        let client = client { _, variables, _ in
            switch variables["cursor"].string {
            case "A": Reply(body: Fixtures.userTweets([Fixtures.textPost(id: self.postID(hoursAgo: 1))], cursor: "B"))
            case "B": Reply(body: Fixtures.userTweets((2..<16).map { Fixtures.post(id: self.postID(hoursAgo: $0), text: "Flight number \($0)") }, cursor: "C"))
            default: Reply(status: 500)
            }
        }
        let page = try await client.nextPage(of: spaceX, after: ChannelCursor(source: .publicPosts, value: "A"))
        XCTAssertEqual(page.videos.count, 14)
        XCTAssertEqual(page.next, ChannelCursor(source: .publicPosts, value: "C"))
    }

    func testAFailureHalfwayKeepsTheVideosAndTheCursorToRetry() async throws {
        let client = client { _, variables, _ in
            variables["cursor"].string == "A"
                ? Reply(body: Fixtures.userTweets([Fixtures.post(id: self.postID(hoursAgo: 1))], cursor: "B"))
                : Reply(status: 500)
        }
        let page = try await client.nextPage(of: spaceX, after: ChannelCursor(source: .publicPosts, value: "A"))
        XCTAssertEqual(page.videos.count, 1)
        XCTAssertEqual(page.next?.value, "B")
    }

    func testTotalFailureIsReported() async {
        let client = client { _, _, _ in Reply(status: 500) }
        do {
            _ = try await client.firstPage(of: spaceX)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? XClientError, .unavailable("X returned HTTP 500."))
        }
    }

    // MARK: - Accounts

    func testAccountsUseTheVideoTimeline() async throws {
        let client = client { operation, _, request in
            guard request.value(forHTTPHeaderField: "x-csrf-token") == "old" else { return Reply(status: 404) }
            return operation == "UserVideoTimeline"
                ? Reply(body: Fixtures.relayTimeline(
                    field: "profile_user_video_timeline", entries: [Fixtures.module([Fixtures.post(id: self.postID(hoursAgo: 1))])], cursor: ""
                ))
                : Reply(status: 404)
        }
        await client.setAccount(account)
        let page = try await client.firstPage(of: spaceX)
        XCTAssertEqual(page.videos.count, 1)
        XCTAssertFalse(page.sessionExpired)
        XCTAssertFalse(operations().contains("UserTweets"))
    }

    func testARotatedCSRFTokenIsAdopted() async throws {
        let client = client { _, _, request in
            request.value(forHTTPHeaderField: "x-csrf-token") == "new"
                ? Reply(body: Fixtures.homeLatest([Fixtures.post(id: self.postID(hoursAgo: 1), handle: "Tesla")], cursor: "MORE"))
                : Reply(status: 403, headers: ["Set-Cookie": "ct0=new; Domain=.x.com; Path=/; Secure"])
        }
        await client.setAccount(account)
        let first = try await client.followingFeed(cursor: nil)
        XCTAssertEqual(first.videos.map(\.author.handle), ["Tesla"])
        _ = try await client.followingFeed(cursor: first.bottomCursor)
        XCTAssertEqual(operations(), Array(repeating: "HomeLatestTimelineQuery", count: 3))
    }

    func testAnExpiredSessionFallsBackToPublicVideos() async throws {
        let client = client { operation, _, request in
            if request.value(forHTTPHeaderField: "Cookie") != nil { return Reply(status: 401) }
            return operation == "UserTweets" ? Reply(body: Fixtures.userTweets([Fixtures.post(id: self.postID(hoursAgo: 1))])) : Reply(status: 404)
        }
        await client.setAccount(account)
        let page = try await client.firstPage(of: spaceX)
        XCTAssertEqual(page.videos.count, 1)
        XCTAssertTrue(page.sessionExpired)
    }

    func testFollowedAccountsUsesFollowingQueryAndFallsBackToFollowingList() async throws {
        let client = client { operation, variables, request in
            if operation == "followingQuery" {
                XCTAssertEqual(variables["screenName"].string, self.account.handle)
                return Reply(status: 404)
            }
            if request.url?.path.hasSuffix("/1.1/friends/following/list.json") == true {
                return Reply(body: Fixtures.data([
                    "users": [["screen_name": "SpaceX", "name": "SpaceX", "id_str": "34743251"]],
                    "next_cursor_str": "999"
                ]))
            }
            return Reply(status: 404)
        }
        await client.setAccount(account)
        let page = try await client.followedAccounts(cursor: nil)
        XCTAssertEqual(page.channels.map(\.handle), ["SpaceX"])
        XCTAssertEqual(page.nextCursor, "rest:999")
    }

    func testFollowingNeedsAnAccount() async {
        do {
            _ = try await client { _, _, _ in Reply() }.followingFeed(cursor: nil)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? XClientError, .notSignedIn)
        }
    }

    // MARK: - Broadcasts

    func testBroadcastResolvesToAStreamWithItsCurrentState() async throws {
        let client = client { operation, _, request in
            switch operation {
            case "show.json":
                XCTAssertEqual(request.url?.query, "ids=1abc")
                return Reply(body: Fixtures.data(["broadcasts": ["1abc": ["media_key": "28_9", "state": "ENDED"]]]))
            case "28_9":
                return Reply(body: Fixtures.data(["source": ["location": "https://prod-fastly.video.pscp.tv/master.m3u8"]]))
            default:
                return Reply(status: 404)
            }
        }
        let resolved = try await client.resolve(Broadcast(broadcastID: "1abc", mediaKey: nil, isLive: true))
        XCTAssertEqual(resolved.streamURL.lastPathComponent, "master.m3u8")
        XCTAssertFalse(resolved.isLive)
    }

    func testAMissingBroadcastIsReported() async {
        do {
            _ = try await client { _, _, _ in Reply(status: 404) }.resolve(Broadcast(broadcastID: "gone", mediaKey: nil, isLive: false))
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? XClientError, .broadcastUnavailable)
        }
    }

    // MARK: - Cursors

    func testCursorWalkerVisitsEachCursorOnce() {
        var walker = CursorWalker(start: "a")
        XCTAssertTrue(walker.advance(to: "b"))
        XCTAssertFalse(walker.advance(to: "a"))
        XCTAssertFalse(walker.hasMore)

        var ended = CursorWalker(start: nil)
        XCTAssertFalse(ended.advance(to: ""))
        XCTAssertFalse(ended.hasMore)
    }
}
