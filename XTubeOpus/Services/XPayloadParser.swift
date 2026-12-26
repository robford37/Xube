import Foundation

struct TimelinePage: Sendable {
    var videos: [XVideo]
    /// Cursor for older posts. `nil` once the timeline has run out.
    var bottomCursor: String?

    static let empty = TimelinePage(videos: [], bottomCursor: nil)
}

/// Turns X's response bodies into models. Pure functions only, so all of it is unit-tested.
enum XPayloadParser {
    // MARK: - Timelines

    /// Handles every timeline X returns: the Relay profile timelines, the Following feed, and `UserTweets`.
    static func timelinePage(_ data: Data) -> TimelinePage {
        let instructions = instructions(in: JSON(data: data)["data"])
        var posts: [JSON] = []
        var bottomCursor: String?

        for instruction in instructions {
            let entries = [instruction["entry"]].filter(\.exists) + instruction["entries"].array
            for content in entries.map({ $0["content"] }) {
                let cursorType = JSON.first(content["cursorType"], content["cursor_type"]).string
                if cursorType?.lowercased() == "bottom" { bottomCursor = content["value"].string }
                posts += post(in: content)
                posts += content["items"].array.flatMap { post(in: $0["item"]) }
            }
            // Later pages of the video grid arrive as additions to an existing module.
            posts += instruction["moduleItems"].array.flatMap { post(in: $0["item"]) }
        }

        // X keeps handing out cursors after the last post, so a page without posts is the end.
        let hasMore = !posts.isEmpty && bottomCursor?.isEmpty == false
        return TimelinePage(videos: posts.compactMap(video(fromPost:)), bottomCursor: hasMore ? bottomCursor : nil)
    }

    private static func instructions(in data: JSON) -> [JSON] {
        let home = data["home"]["home_timeline_urt"]["instructions"]
        if home.exists { return home.array }

        let user = data["user"]["result"]
        for timeline in [user["timeline_v2"], user["timeline"]] where timeline.exists {
            return JSON.first(timeline["timeline"]["instructions"], timeline["instructions"]).array
        }

        // Relay profile timelines differ only in the name of the field that holds them.
        let profile = data["user_result_by_screen_name"]["result"]
        return profile.object
            .filter { $0.key.hasPrefix("profile_") }
            .map { $0.value["timeline"]["instructions"] }
            .first(where: \.exists)?.array ?? []
    }

    private static func post(in item: JSON) -> [JSON] {
        let content = JSON.first(item["itemContent"], item["content"])
        let result = content["tweet_results"]["result"]
        return result.exists ? [result] : []
    }

    // MARK: - Posts

    static func video(fromPost raw: JSON) -> XVideo? {
        guard let outer = unwrap(raw) else { return nil }

        let repost = JSON.first(
            outer["legacy"]["retweeted_status_result"]["result"],
            outer["reposted_tweet_results"]["result"],
            outer["retweeted_status_result"]["result"]
        )
        if repost.exists {
            guard let original = unwrap(repost) else { return nil }
            return build(original, sharedBy: outer) ?? quotedVideo(in: original, sharedBy: outer)
        }
        return build(outer, sharedBy: nil) ?? quotedVideo(in: outer, sharedBy: outer)
    }

    private static func quotedVideo(in post: JSON, sharedBy sharer: JSON) -> XVideo? {
        let quoted = JSON.first(post["quoted_status_result"]["result"], post["quoted_tweet_results"]["result"])
        return unwrap(quoted).flatMap { build($0, sharedBy: sharer) }
    }

    private static func unwrap(_ post: JSON) -> JSON? {
        guard post.exists else { return nil }
        switch post["__typename"].string {
        case "TweetWithVisibilityResults": return post["tweet"].exists ? post["tweet"] : nil
        case "TweetTombstone", "TweetUnavailable": return nil
        default: return post
        }
    }

    private static func build(_ post: JSON, sharedBy sharer: JSON?) -> XVideo? {
        let legacy = post["legacy"]
        guard let postID = JSON.first(post["rest_id"], legacy["id_str"]).string,
              let author = channel(fromUser: post["core"]["user_results"]["result"]) else { return nil }

        let postedAt = date(ofPost: post)
        let sharedAt = sharer.flatMap(date(ofPost:))
        guard let createdAt = [postedAt, sharedAt].compactMap({ $0 }).max() else { return nil }

        var video = XVideo(
            postID: postID,
            author: author,
            caption: caption(ofPost: post),
            createdAt: createdAt,
            viewCount: post["views"]["count"].int,
            likeCount: JSON.first(post["counts"]["favorite_count"], legacy["favorite_count"]).int,
            repostedBy: sharer.flatMap { channel(fromUser: $0["core"]["user_results"]["result"])?.handle },
            clips: []
        )
        if video.repostedBy == author.handle { video.repostedBy = nil }

        if applyBroadcast(post["card"]["legacy"], to: &video) { return video }

        let media = JSON.first(post["media_entities2"], legacy["extended_entities"]["media"], legacy["entities"]["media"])
        return applyClips(media.array.compactMap(clip(fromMedia:)), to: &video) ? video : nil
    }

    private static func applyClips(_ clips: [VideoClip], to video: inout XVideo) -> Bool {
        guard let first = clips.first else { return false }
        video.clips = clips
        video.thumbnailURL = first.thumbnailURL
        video.size = first.size
        return true
    }

    private static func clip(fromMedia media: JSON) -> VideoClip? {
        guard let type = media["type"].string, type == "video" || type == "animated_gif" else { return nil }
        let info = media["video_info"]
        let variants = info["variants"].array.compactMap(variant)
        guard variants.contains(where: \.isPlayable) else { return nil }
        return VideoClip(
            mediaID: JSON.first(media["id_str"], media["media_key"]).string,
            thumbnailURL: media["media_url_https"].string.flatMap(largeImageURL),
            duration: info["duration_millis"].double.map { $0 / 1000 },
            size: size(media["original_info"]["width"], media["original_info"]["height"]),
            isGIF: type == "animated_gif",
            variants: variants
        )
    }

    private static func variant(_ json: JSON) -> VideoVariant? {
        guard let url = json["url"].url, let type = json["content_type"].string else { return nil }
        return VideoVariant(url: url, contentType: type, bitrate: json["bitrate"].int)
    }

    private static func applyBroadcast(_ card: JSON, to video: inout XVideo) -> Bool {
        let bindings = card["binding_values"].array.reduce(into: [String: JSON]()) { result, binding in
            if let key = binding["key"].string { result[key] = binding["value"] }
        }
        func text(_ key: String) -> String? { bindings[key]?["string_value"].string }

        let isBroadcast = card["name"].string?.lowercased().contains("broadcast") == true
            || bindings["broadcast_id"] != nil || bindings["broadcast_media_key"] != nil
        let broadcast = Broadcast(
            broadcastID: text("broadcast_id"),
            mediaKey: text("broadcast_media_key"),
            isLive: isLiveState(text("broadcast_state"))
        )
        // A scheduled broadcast has nothing to play yet.
        let isScheduled = ["NOT_STARTED", "PRE_PUBLISHED"].contains(text("broadcast_state")?.uppercased() ?? "")
        guard isBroadcast, !isScheduled, broadcast.identity != nil else { return false }

        video.broadcast = broadcast
        video.size = size(JSON(text("broadcast_width")), JSON(text("broadcast_height")))
        if let title = text("broadcast_title"), !title.isEmpty { video.caption = decodeEntities(title) }
        video.thumbnailURL = [
            "broadcast_pre_live_slate_x_large", "broadcast_pre_live_slate_large",
            "broadcast_thumbnail_x_large", "broadcast_thumbnail_large", "broadcast_thumbnail"
        ].lazy.compactMap { bindings[$0]?["image_value"]["url"].string }.first.flatMap(largeImageURL)
        return true
    }

    static func isLiveState(_ state: String?) -> Bool {
        ["RUNNING", "LIVE"].contains(state?.uppercased() ?? "")
    }

    // MARK: - Text

    private static func caption(ofPost post: JSON) -> String {
        let note = post["note_tweet"]["note_tweet_results"]["result"]["text"]
        let text = JSON.first(note, post["details"]["full_text"], post["legacy"]["full_text"]).string ?? ""
        return cleanCaption(text)
    }

    /// Removes the `t.co` links X appends for attached media, and decodes HTML entities.
    static func cleanCaption(_ text: String) -> String {
        decodeEntities(text.replacingOccurrences(of: #"(\s*https?://t\.co/\w+)+\s*$"#, with: "", options: .regularExpression))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeEntities(_ text: String) -> String {
        // `&amp;` goes last so that an escaped entity isn't decoded twice.
        [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")].reduce(text) {
            $0.replacingOccurrences(of: $1.0, with: $1.1)
        }
    }

    // MARK: - Dates

    private static let snowflakeEpochMilliseconds: UInt64 = 1_288_834_974_657

    /// Every X post ID encodes the millisecond it was created.
    static func snowflakeDate(_ postID: String?) -> Date? {
        guard let postID, let id = UInt64(postID), id > 1_000_000_000_000_000 else { return nil }
        return Date(timeIntervalSince1970: Double((id >> 22) + snowflakeEpochMilliseconds) / 1000)
    }

    /// Parses X's `Wed Dec 23 16:50:50 +0000 2026` format.
    static func legacyDate(_ text: String?) -> Date? {
        guard let text else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE MMM dd HH:mm:ss Z yyyy"
        return formatter.date(from: text)
    }

    private static func date(ofPost post: JSON) -> Date? {
        if let milliseconds = post["details"]["created_at_ms"].double, milliseconds > 0 {
            return Date(timeIntervalSince1970: milliseconds / 1000)
        }
        let legacy = post["legacy"]
        return snowflakeDate(JSON.first(post["rest_id"], legacy["id_str"]).string) ?? legacyDate(legacy["created_at"].string)
    }

    // MARK: - Accounts

    static func channel(fromUserResponse data: Data) -> XChannel? {
        channel(fromUser: JSON(data: data)["data"]["user"]["result"])
    }

    private static func channel(fromUser user: JSON) -> XChannel? {
        let legacy = user["legacy"], core = user["core"]
        guard let handle = JSON.first(core["screen_name"], legacy["screen_name"]).string, !handle.isEmpty else { return nil }
        return XChannel(
            handle: handle,
            displayName: JSON.first(core["name"], legacy["name"]).string ?? handle,
            userID: user["rest_id"].string,
            avatarURL: XWeb.largeAvatarURL(JSON.first(user["avatar"]["image_url"], legacy["profile_image_url_https"]).string),
            bio: JSON.first(user["profile_bio"]["description"], legacy["description"]).string.map(decodeEntities),
            followerCount: JSON.first(user["relationship_counts"]["followers"], legacy["followers_count"]).int,
            isVerified: JSON.first(
                user["is_blue_verified"], user["verification"]["is_blue_verified"], legacy["verified"]
            ).bool ?? false
        )
    }

    /// Parses a page of X's Relay `followingQuery` URT timeline.
    static func followingTimelinePage(_ data: Data) -> FollowingPage {
        let json = JSON(data: data)
        let instructions = JSON.first(
            json["data"]["user_result_by_screen_name"]["result"]["following_timeline"]["timeline"]["instructions"],
            json["data"]["user"]["result"]["timeline"]["timeline"]["instructions"]
        ).array

        var channels: [XChannel] = []
        var seen = Set<String>()
        var bottomCursor: String?

        for instruction in instructions {
            let entries = instruction["entries"].array + (instruction["entry"].exists ? [instruction["entry"]] : [])
            for entry in entries {
                let content = entry["content"]
                if content["cursorType"].string == "Bottom", let value = content["value"].string, !value.isEmpty {
                    bottomCursor = value
                    continue
                }
                if let channel = channel(fromUser: content["itemContent"]["user_results"]["result"]),
                   seen.insert(channel.id).inserted {
                    channels.append(channel)
                }
            }
        }
        let next = channels.isEmpty || bottomCursor?.hasPrefix("0|") == true ? nil : bottomCursor
        return FollowingPage(channels: channels, nextCursor: next)
    }

    /// Parses a page of `friends/following/list.json`.
    static func followingPage(_ data: Data) -> FollowingPage {
        let json = JSON(data: data)
        let channels = json["users"].array.compactMap { user -> XChannel? in
            guard let handle = user["screen_name"].string, !handle.isEmpty else { return nil }
            return XChannel(
                handle: handle,
                displayName: user["name"].string ?? handle,
                userID: JSON.first(user["id_str"], user["id"]).string,
                avatarURL: XWeb.largeAvatarURL(user["profile_image_url_https"].string),
                bio: user["description"].string.map(decodeEntities),
                followerCount: user["followers_count"].int,
                isVerified: user["verified"].bool ?? false
            )
        }
        let cursor = json["next_cursor_str"].string
        return FollowingPage(channels: channels, nextCursor: channels.isEmpty || cursor == "0" ? nil : cursor)
    }

    /// Everyone who appears in a timeline, in order of appearance.
    static func authors(inTimeline data: Data) -> [XChannel] {
        var seen = Set<String>()
        var channels: [XChannel] = []
        func visit(_ node: JSON) {
            let user = node["user_results"]["result"]
            if user.exists, let channel = channel(fromUser: user), seen.insert(channel.id).inserted {
                channels.append(channel)
            }
            node.object.sorted { $0.key < $1.key }.forEach { visit($0.value) }
            node.array.forEach(visit)
        }
        instructions(in: JSON(data: data)["data"]).forEach(visit)
        return channels
    }

    // MARK: - Public fallbacks

    /// Parses the embeddable profile page, which carries its timeline as JSON inside the HTML.
    static func syndicationVideos(html: String) -> [XVideo] {
        guard let start = html.range(of: #"<script id="__NEXT_DATA__" type="application/json">"#),
              let end = html.range(of: "</script>", range: start.upperBound..<html.endIndex) else { return [] }
        let root = JSON(data: Data(html[start.upperBound..<end.lowerBound].utf8))

        return root["props"]["pageProps"]["timeline"]["entries"].array.compactMap { entry in
            let outer = entry["content"]["tweet"]
            let post = JSON.first(outer["retweeted_status"], outer)
            let user = post["user"]
            guard let postID = post["id_str"].string, let handle = user["screen_name"].string,
                  let createdAt = snowflakeDate(outer["id_str"].string) ?? legacyDate(outer["created_at"].string) else { return nil }
            var video = XVideo(
                postID: postID,
                author: XChannel(
                    handle: handle,
                    displayName: user["name"].string ?? handle,
                    userID: user["id_str"].string,
                    avatarURL: XWeb.largeAvatarURL(user["profile_image_url_https"].string),
                    isVerified: JSON.first(user["is_blue_verified"], user["verified"]).bool ?? false
                ),
                caption: cleanCaption(JSON.first(post["full_text"], post["text"]).string ?? ""),
                createdAt: createdAt,
                likeCount: post["favorite_count"].int,
                repostedBy: outer["retweeted_status"].exists ? outer["user"]["screen_name"].string : nil,
                clips: []
            )
            let media = JSON.first(post["extended_entities"]["media"], post["entities"]["media"])
            return applyClips(media.array.compactMap(clip(fromMedia:)), to: &video) ? video : nil
        }
    }

    static func fxTwitterChannel(_ data: Data) -> XChannel? {
        let user = JSON(data: data)["user"]
        return user.exists ? fxTwitterChannel(user) : nil
    }

    static func fxTwitterVideo(_ data: Data) -> XVideo? {
        let post = JSON(data: data)["tweet"]
        guard let postID = post["id"].string, let author = fxTwitterChannel(post["author"]),
              let createdAt = snowflakeDate(postID) ?? legacyDate(post["created_at"].string) else { return nil }
        var video = XVideo(
            postID: postID,
            author: author,
            caption: cleanCaption(post["text"].string ?? ""),
            createdAt: createdAt,
            viewCount: post["views"].int,
            likeCount: post["likes"].int,
            clips: []
        )
        let clips = post["media"]["videos"].array.compactMap { media -> VideoClip? in
            var variants = media["variants"].array.compactMap(variant)
            if variants.isEmpty, let url = media["url"].url {
                variants = [VideoVariant(url: url, contentType: media["format"].string ?? "video/mp4", bitrate: nil)]
            }
            guard variants.contains(where: \.isPlayable) else { return nil }
            return VideoClip(
                mediaID: media["id"].string,
                thumbnailURL: media["thumbnail_url"].string.flatMap(largeImageURL),
                duration: media["duration"].double,
                size: size(media["width"], media["height"]),
                isGIF: media["type"].string == "gif",
                variants: variants
            )
        }
        return applyClips(clips, to: &video) ? video : nil
    }

    private static func fxTwitterChannel(_ user: JSON) -> XChannel? {
        guard let handle = user["screen_name"].string else { return nil }
        return XChannel(
            handle: handle,
            displayName: user["name"].string ?? handle,
            userID: user["id"].string,
            avatarURL: XWeb.largeAvatarURL(user["avatar_url"].string),
            bio: user["description"].string,
            followerCount: user["followers"].int,
            isVerified: user["verification"]["verified"].bool ?? false
        )
    }

    // MARK: - Helpers

    private static func size(_ width: JSON, _ height: JSON) -> PixelSize? {
        guard let width = width.int, let height = height.int, width > 0, height > 0 else { return nil }
        return PixelSize(width: width, height: height)
    }

    /// Asks X's image CDN for a rendition that stays sharp on a 4K screen (up to 2048 px wide).
    static func largeImageURL(_ raw: String) -> URL? {
        guard var components = URLComponents(string: raw), components.host == "pbs.twimg.com" else { return URL(string: raw) }
        var items = (components.queryItems ?? []).filter { $0.name != "name" }
        if !items.contains(where: { $0.name == "format" }) { items.append(URLQueryItem(name: "format", value: "jpg")) }
        items.append(URLQueryItem(name: "name", value: "large"))
        components.queryItems = items
        return components.url
    }
}
