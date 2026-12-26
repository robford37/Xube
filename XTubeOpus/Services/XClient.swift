import Foundation

enum XClientError: LocalizedError, Equatable {
    case notSignedIn
    case sessionExpired
    case userNotFound(String)
    case broadcastUnavailable
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn: "Sign in to X first."
        case .sessionExpired: "Your X session has expired. Sign in again from the Account tab."
        case .userNotFound(let handle): "There’s no public X account named @\(handle)."
        case .broadcastUnavailable: "This broadcast is no longer available on X."
        case .unavailable(let detail): detail
        }
    }
}

/// Where to continue in a channel's history, and which timeline the cursor belongs to.
struct ChannelCursor: Hashable, Sendable {
    enum Source: Sendable {
        /// The video-only timeline. Needs an account.
        case accountVideos
        case accountPosts
        case publicPosts
    }

    let source: Source
    let value: String
}

struct ChannelPage: Sendable {
    var channel: XChannel
    var videos: [XVideo]
    var next: ChannelCursor?
    var sessionExpired = false
}

struct FollowingPage: Sendable {
    var channels: [XChannel]
    var nextCursor: String?
}

struct ResolvedBroadcast: Sendable {
    let streamURL: URL
    let isLive: Bool
}

/// Talks to X. Works without an account; signing in unlocks the Following feed and the
/// video-only timelines.
actor XClient {
    private let session: URLSession
    private var account: XAccount?
    private var guestToken: (value: String, issuedAt: Date)?
    private var guestTokenRequest: Task<String, Error>?

    init(session: URLSession = XWeb.makeSession()) {
        self.session = session
    }

    func setAccount(_ account: XAccount?) {
        self.account = account
    }

    // MARK: - Channels

    func channel(handle: String) async throws -> XChannel {
        for queryID in Operation.userByScreenName {
            let query = try? await graphQL(
                queryID, "UserByScreenName",
                variables: ["screen_name": handle, "withSafetyModeUserFields": true],
                features: XFeatures.user,
                fieldToggles: ["withAuxiliaryUserLabels": false],
                as: .guest
            )
            if let query, let channel = XPayloadParser.channel(fromUserResponse: query) { return channel }
        }
        if let data = try? await publicData("https://api.fxtwitter.com/\(handle)"),
           let channel = XPayloadParser.fxTwitterChannel(data) {
            return channel
        }
        throw XClientError.userNotFound(handle)
    }

    /// Loads a channel's newest videos along with a cursor for everything older.
    func firstPage(of channel: XChannel) async throws -> ChannelPage {
        var channel = channel
        if channel.userID == nil || channel.avatarURL == nil,
           let resolved = try? await self.channel(handle: channel.handle) {
            channel = resolved
        }

        guard account != nil else { return try await postsFirstPage(of: channel, source: .publicPosts) }
        do {
            if let page = try? await videosFirstPage(of: channel), !page.videos.isEmpty { return page }
            // X retires private endpoints without notice. The general timeline has the same videos.
            let page = try await postsFirstPage(of: channel, source: .accountPosts)
            if !page.videos.isEmpty { return page }
        } catch {}

        var page = try await postsFirstPage(of: channel, source: .publicPosts)
        page.sessionExpired = account == nil
        return page
    }

    /// Loads older videos. Skips over stretches of text-only posts so that each call adds something to watch.
    func nextPage(of channel: XChannel, after cursor: ChannelCursor) async throws -> ChannelPage {
        try await collect(of: channel, from: cursor.source, startingAt: cursor.value, maxPages: 5, targetVideos: 12)
    }

    private func videosFirstPage(of channel: XChannel) async throws -> ChannelPage {
        async let live = try? relayTimeline(.live, handle: channel.handle, count: 20, cursor: nil, as: .account)
        async let newest = try? relayTimeline(.originals, handle: channel.handle, count: 40, cursor: nil, as: .account)
        var page = try await collect(of: channel, from: .accountVideos, startingAt: nil, maxPages: 4, targetVideos: 60)
        page.videos = VideoDeduplicator.merge(page.videos + (await live?.videos ?? []) + (await newest?.videos ?? []))
        return page
    }

    /// `UserOriginalsTimeline` always holds the newest posts, but gives guests no history.
    /// `UserTweets` has the history but can lag behind, so the two are combined.
    private func postsFirstPage(of channel: XChannel, source: ChannelCursor.Source) async throws -> ChannelPage {
        let identity = source.identity
        async let newest = try? relayTimeline(.originals, handle: channel.handle, count: 40, cursor: nil, as: identity)

        var page = ChannelPage(channel: channel, videos: [], next: nil)
        var failure: Error?
        do {
            page = try await collect(of: channel, from: source, startingAt: nil, maxPages: 4, targetVideos: 45)
        } catch {
            failure = error
        }
        page.videos = VideoDeduplicator.merge(page.videos + (await newest?.videos ?? []))
        guard page.videos.isEmpty else { return page }

        if let data = try? await publicData("https://syndication.twitter.com/srv/timeline-profile/screen-name/\(channel.handle)?dnt=true") {
            page.videos = VideoDeduplicator.merge(XPayloadParser.syndicationVideos(html: String(decoding: data, as: UTF8.self)))
        }
        if page.videos.isEmpty, let failure { throw failure }
        return page
    }

    private func collect(
        of channel: XChannel, from source: ChannelCursor.Source, startingAt start: String?, maxPages: Int, targetVideos: Int
    ) async throws -> ChannelPage {
        var walker = CursorWalker(start: start)
        var videos: [XVideo] = []

        for pageNumber in 0..<maxPages {
            let page: TimelinePage
            do {
                page = try await timeline(source, of: channel, cursor: walker.current)
            } catch where pageNumber > 0 {
                // Keep what already loaded; the cursor still points at the page that failed.
                break
            }
            videos += page.videos
            guard walker.advance(to: page.bottomCursor), videos.count < targetVideos else { break }
        }

        return ChannelPage(
            channel: channel,
            videos: VideoDeduplicator.merge(videos),
            next: walker.hasMore ? walker.current.map { ChannelCursor(source: source, value: $0) } : nil
        )
    }

    private func timeline(_ source: ChannelCursor.Source, of channel: XChannel, cursor: String?) async throws -> TimelinePage {
        switch source {
        case .accountVideos:
            try await relayTimeline(.videos, handle: channel.handle, count: 40, cursor: cursor, as: .account)
        case .accountPosts, .publicPosts:
            try await posts(of: channel, cursor: cursor, as: source.identity)
        }
    }

    private func relayTimeline(
        _ timeline: RelayTimeline, handle: String, count: Int, cursor: String?, as identity: Identity
    ) async throws -> TimelinePage {
        var variables: [String: Any] = ["screenName": handle, "count": count]
        if timeline == .originals { variables["sortByMostLiked"] = false }
        if let cursor { variables["cursor"] = cursor }
        addRelayFlags(to: &variables, as: identity)
        let data = try await graphQL(timeline.rawValue, timeline.operationName, variables: variables, features: [:], as: identity)
        return XPayloadParser.timelinePage(data)
    }

    private func posts(of channel: XChannel, cursor: String?, as identity: Identity) async throws -> TimelinePage {
        guard let userID = channel.userID else { throw XClientError.userNotFound(channel.handle) }
        var variables: [String: Any] = [
            "userId": userID,
            "count": 100,
            "includePromotedContent": false,
            "withQuickPromoteEligibilityTweetFields": true,
            "withVoice": true,
            "withV2Timeline": true
        ]
        if let cursor { variables["cursor"] = cursor }

        var failure: Error = XClientError.unavailable("Couldn’t load videos for \(channel.atHandle).")
        for queryID in Operation.userTweets {
            do {
                let data = try await graphQL(queryID, "UserTweets", variables: variables, features: XFeatures.timeline, as: identity)
                return XPayloadParser.timelinePage(data)
            } catch XClientError.sessionExpired {
                throw XClientError.sessionExpired
            } catch {
                failure = error
            }
        }
        throw failure
    }

    // MARK: - Signed-in feeds

    func followingFeed(cursor: String?) async throws -> TimelinePage {
        XPayloadParser.timelinePage(try await followingTimelineData(cursor: cursor))
    }

    /// Accounts the signed-in user follows. Uses X's live Relay `followingQuery` first, then
    /// `1.1/friends/following/list.json`, and finally whoever has recently posted in the Following feed.
    func followedAccounts(cursor: String?) async throws -> FollowingPage {
        guard let account else { throw XClientError.notSignedIn }

        let restPrefix = "rest:"
        let useRestOnly = cursor?.hasPrefix(restPrefix) == true

        if !useRestOnly, !account.handle.isEmpty {
            var variables: [String: Any] = ["screenName": account.handle, "count": 100]
            if let cursor { variables["cursor"] = cursor }
            addRelayFlags(to: &variables, as: .account)
            do {
                let data = try await graphQL(
                    Operation.following, "followingQuery",
                    variables: variables, features: [:], as: .account
                )
                let page = XPayloadParser.followingTimelinePage(data)
                if !page.channels.isEmpty || cursor != nil { return page }
            } catch let error where cursor != nil || error as? XClientError == .sessionExpired {
                throw error
            } catch {}
        }

        let restCursor = useRestOnly ? String(cursor!.dropFirst(restPrefix.count)) : nil
        var components = URLComponents(string: "https://x.com/i/api/1.1/friends/following/list.json")!
        components.queryItems = [
            URLQueryItem(name: "count", value: "200"),
            URLQueryItem(name: "cursor", value: restCursor ?? "-1"),
            URLQueryItem(name: "skip_status", value: "true"),
            URLQueryItem(name: "include_user_entities", value: "false")
        ]
        do {
            var page = XPayloadParser.followingPage(try await accountData(from: components.url!))
            if let next = page.nextCursor { page.nextCursor = restPrefix + next }
            if !page.channels.isEmpty || useRestOnly { return page }
        } catch let error where useRestOnly || error as? XClientError == .sessionExpired {
            throw error
        } catch {}

        let timeline = try await followingTimelineData(cursor: nil)
        return FollowingPage(channels: XPayloadParser.authors(inTimeline: timeline), nextCursor: nil)
    }

    private func followingTimelineData(cursor: String?) async throws -> Data {
        var variables: [String: Any] = [
            "count": 40, "enableRanking": false, "requestContext": "launch", "seenTweetIds": [String]()
        ]
        if let cursor { variables["cursor"] = cursor }
        addRelayFlags(to: &variables, as: .account)
        return try await graphQL(Operation.homeLatest, "HomeLatestTimelineQuery", variables: variables, features: [:], as: .account)
    }

    // MARK: - Broadcasts and single posts

    /// Cards say whether a broadcast was live when the post was loaded; this asks for its state right now.
    func isLive(broadcastID: String) async throws -> Bool {
        let broadcast = try await broadcastDetails(broadcastID)
        return XPayloadParser.isLiveState(broadcast["state"].string)
    }

    func resolve(_ broadcast: Broadcast) async throws -> ResolvedBroadcast {
        var mediaKey = broadcast.mediaKey
        var isLive = broadcast.isLive
        if let id = broadcast.broadcastID, let details = try? await broadcastDetails(id) {
            mediaKey = details["media_key"].string ?? mediaKey
            isLive = XPayloadParser.isLiveState(details["state"].string)
        }

        guard let mediaKey,
              let path = mediaKey.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "_-"))),
              let data = try? await guestData(from: URL(string: "https://api.x.com/1.1/live_video_stream/status/\(path)")!) else {
            throw XClientError.broadcastUnavailable
        }
        let source = JSON(data: data)["source"]
        guard let url = source["noRedirectPlaybackUrl"].url ?? source["location"].url else {
            throw XClientError.broadcastUnavailable
        }
        return ResolvedBroadcast(streamURL: url, isLive: isLive)
    }

    func video(postID: String) async throws -> XVideo? {
        guard let data = try? await publicData("https://api.fxtwitter.com/status/\(postID)") else {
            throw XClientError.unavailable("Couldn’t load that post.")
        }
        return XPayloadParser.fxTwitterVideo(data)
    }

    private func broadcastDetails(_ id: String) async throws -> JSON {
        var components = URLComponents(string: "https://api.x.com/1.1/broadcasts/show.json")!
        components.queryItems = [URLQueryItem(name: "ids", value: id)]
        let broadcast = JSON(data: try await guestData(from: components.url!))["broadcasts"][id]
        guard broadcast["media_key"].exists else { throw XClientError.broadcastUnavailable }
        return broadcast
    }

    // MARK: - Transport

    private func graphQL(
        _ queryID: String, _ name: String, variables: [String: Any], features: [String: Bool],
        fieldToggles: [String: Bool]? = nil, as identity: Identity
    ) async throws -> Data {
        let host = identity == .guest ? "https://api.x.com/graphql" : "https://x.com/i/api/graphql"
        var components = URLComponents(string: "\(host)/\(queryID)/\(name)")!
        components.queryItems = [
            URLQueryItem(name: "variables", value: Self.encode(variables)),
            URLQueryItem(name: "features", value: Self.encode(features))
        ]
        if let fieldToggles {
            components.queryItems?.append(URLQueryItem(name: "fieldToggles", value: Self.encode(fieldToggles)))
        }
        switch identity {
        case .guest: return try await guestData(from: components.url!)
        case .account: return try await accountData(from: components.url!)
        }
    }

    private func addRelayFlags(to variables: inout [String: Any], as identity: Identity) {
        for key in XFeatures.relayProvidedVariables {
            variables[key] = identity == .account && key == XFeatures.isLoggedInVariable
        }
    }

    private func accountData(from url: URL) async throws -> Data {
        guard let account else { throw XClientError.notSignedIn }
        var (data, response) = try await send(XWeb.signedInRequest(url: url, authToken: account.authToken, ct0: account.ct0))

        // X rotates the CSRF token from time to time and sends the replacement with the rejection.
        if response.statusCode == 403, let rotated = XWeb.issuedCSRFToken(in: response), rotated != account.ct0 {
            self.account?.ct0 = rotated
            (data, response) = try await send(XWeb.signedInRequest(url: url, authToken: account.authToken, ct0: rotated))
        }
        switch response.statusCode {
        case 200:
            return data
        case 401:
            if self.account?.authToken == account.authToken { self.account = nil }
            throw XClientError.sessionExpired
        default:
            throw XClientError.unavailable("X returned HTTP \(response.statusCode).")
        }
    }

    private func guestData(from url: URL) async throws -> Data {
        var (data, response) = try await send(XWeb.guestRequest(url: url, guestToken: try await currentGuestToken()))
        if [401, 403, 429].contains(response.statusCode) {
            guestToken = nil
            (data, response) = try await send(XWeb.guestRequest(url: url, guestToken: try await currentGuestToken()))
        }
        guard response.statusCode == 200 else { throw XClientError.unavailable("X returned HTTP \(response.statusCode).") }
        return data
    }

    private func publicData(_ address: String) async throws -> Data {
        guard let url = URL(string: address) else { throw XClientError.unavailable("That address isn’t valid.") }
        var request = URLRequest(url: url)
        request.setValue(XWeb.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await send(request)
        guard response.statusCode == 200 else { throw XClientError.unavailable("The server returned HTTP \(response.statusCode).") }
        return data
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw XClientError.unavailable("X sent an unexpected reply.") }
        return (data, http)
    }

    /// Several channels load at once on launch. They share one request for the guest token.
    private func currentGuestToken() async throws -> String {
        if let guestToken, Date().timeIntervalSince(guestToken.issuedAt) < 40 * 60 { return guestToken.value }
        if let guestTokenRequest { return try await guestTokenRequest.value }

        let session = self.session
        let request = Task<String, Error> {
            var request = URLRequest(url: URL(string: "https://api.x.com/1.1/guest/activate.json")!)
            request.httpMethod = "POST"
            request.setValue("Bearer \(XWeb.publicBearer)", forHTTPHeaderField: "Authorization")
            request.setValue(XWeb.desktopUserAgent, forHTTPHeaderField: "User-Agent")
            let (data, _) = try await session.data(for: request)
            guard let token = JSON(data: data)["guest_token"].string else {
                throw XClientError.unavailable("X isn’t accepting guest connections right now. Try again shortly.")
            }
            return token
        }
        guestTokenRequest = request
        defer { guestTokenRequest = nil }
        let token = try await request.value
        guestToken = (token, Date())
        return token
    }

    private static func encode(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Follows timeline cursors and stops on repeats. X sometimes returns a cursor that it already gave
/// out, which would otherwise loop forever.
struct CursorWalker {
    private(set) var current: String?
    private(set) var hasMore = true
    private var visited: Set<String>

    init(start: String?) {
        current = start
        visited = start.map { [$0] } ?? []
    }

    mutating func advance(to next: String?) -> Bool {
        guard let next, !next.isEmpty, visited.insert(next).inserted else {
            hasMore = false
            return false
        }
        current = next
        return true
    }
}

private enum Identity {
    case account, guest
}

private extension ChannelCursor.Source {
    var identity: Identity { self == .publicPosts ? .guest : .account }
}

/// Query IDs from X's web client, verified against live X in December 2026.
private enum Operation {
    static let homeLatest = "npRVtzkWXZcJd8ynGJ61-A"
    static let following = "qs4p_4eLnlgJityTYV4u3w"
    static let userByScreenName = ["qW5u-DAuXpMEG0zA1F7UGQ", "sLVLhk0bGj3MVFEKTdax1w", "G3KGOASz96M-Qu0nwmGXNg"]
    static let userTweets = ["V7H0Ap3_Hh2FyS75OCDO3Q", "QWF3SzpHmykQHsQMixG0cg", "H8OOoI-5ZE4NxgRr8lfyWg"]
}

private enum RelayTimeline: String {
    case videos = "lY-ZPVeACOA3-6jxhfq17w"
    case live = "lBO5sQnAzu3nssQMRlqCMw"
    case originals = "JPHh5YxR8-2_Y5zRE0FHrQ"

    var operationName: String {
        switch self {
        case .videos: "UserVideoTimeline"
        case .live: "UserLiveTimeline"
        case .originals: "UserOriginalsTimeline"
        }
    }
}
