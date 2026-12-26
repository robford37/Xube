import Foundation
@testable import XTubeOpus

/// Builds response bodies with the same nesting as the ones X returned in December 2026.
enum Fixtures {
    typealias Object = [String: Any]

    static func data(_ object: Object) -> Data {
        try! JSONSerialization.data(withJSONObject: object)
    }

    // MARK: - Posts

    static func user(_ handle: String, name: String? = nil) -> Object {
        [
            "result": [
                "__typename": "User",
                "rest_id": "1",
                "core": ["screen_name": handle, "name": name ?? handle],
                "avatar": ["image_url": "https://pbs.twimg.com/profile_images/1/\(handle)_normal.jpg"],
                "is_blue_verified": true
            ] as Object
        ]
    }

    static func videoMedia(id: String, width: Int = 3840, height: Int = 2160) -> Object {
        [
            "type": "video",
            "id_str": id,
            "media_url_https": "https://pbs.twimg.com/amplify_video_thumb/\(id)/img/a.jpg",
            "original_info": ["width": width, "height": height],
            "video_info": [
                "duration_millis": 92_500,
                "variants": [
                    ["content_type": "application/x-mpegURL", "url": "https://video.twimg.com/amplify_video/\(id)/pl/a.m3u8"],
                    ["content_type": "video/mp4", "bitrate": 25_128_000, "url": "https://video.twimg.com/amplify_video/\(id)/vid/avc1/3840x2160/a.mp4"],
                    ["content_type": "video/mp4", "bitrate": 2_176_000, "url": "https://video.twimg.com/amplify_video/\(id)/vid/avc1/1280x720/a.mp4"]
                ] as [Object]
            ] as Object
        ]
    }

    static func post(id: String, handle: String = "SpaceX", text: String = "Liftoff!", media: [Object]? = nil) -> Object {
        [
            "__typename": "Tweet",
            "rest_id": id,
            "core": ["user_results": user(handle)],
            "views": ["count": "1200"],
            "legacy": [
                "full_text": text,
                "favorite_count": 40,
                "extended_entities": ["media": media ?? [videoMedia(id: "m\(id)")]]
            ] as Object
        ]
    }

    static func textPost(id: String) -> Object {
        post(id: id, text: "Words only", media: [])
    }

    static func repost(id: String, by handle: String, of original: Object) -> Object {
        var post = textPost(id: id)
        post["core"] = ["user_results": user(handle)]
        post["legacy"] = ["full_text": "RT", "retweeted_status_result": ["result": original]] as Object
        return post
    }

    static func broadcastPost(id: String, broadcastID: String, state: String, title: String = "Starlink Mission") -> Object {
        func text(_ key: String, _ value: String) -> Object { ["key": key, "value": ["type": "STRING", "string_value": value]] }
        var post = textPost(id: id)
        post["card"] = [
            "legacy": [
                "name": "745291183405076480:broadcast",
                "binding_values": [
                    text("broadcast_id", broadcastID),
                    text("broadcast_media_key", "28_\(id)"),
                    text("broadcast_state", state),
                    text("broadcast_title", title),
                    text("broadcast_width", "3840"),
                    text("broadcast_height", "2160"),
                    [
                        "key": "broadcast_thumbnail_large",
                        "value": ["type": "IMAGE", "image_value": ["url": "https://pbs.twimg.com/media/abc?format=jpg&name=medium"]]
                    ]
                ] as [Object]
            ] as Object
        ]
        return post
    }

    // MARK: - Timelines

    static func item(_ post: Object) -> Object {
        ["content": ["__typename": "TimelineTimelineItem", "itemContent": ["tweet_results": ["result": post]]] as Object]
    }

    static func module(_ posts: [Object]) -> Object {
        [
            "content": [
                "__typename": "TimelineTimelineModule",
                "items": posts.map { ["item": ["itemContent": ["tweet_results": ["result": $0]]]] }
            ] as Object
        ]
    }

    static func cursor(_ value: String, relay: Bool) -> Object {
        ["content": [relay ? "cursor_type" : "cursorType": "Bottom", "value": value] as Object]
    }

    /// `UserVideoTimeline`, `UserLiveTimeline`, and `UserOriginalsTimeline`.
    static func relayTimeline(field: String, entries: [Object], cursor value: String? = nil, moduleItems: [Object] = []) -> Data {
        var instructions: [Object] = [
            ["__typename": "TimelineClearCache"],
            ["__typename": "TimelineAddEntries", "entries": entries + (value.map { [cursor($0, relay: true)] } ?? [])]
        ]
        if !moduleItems.isEmpty {
            instructions.append([
                "__typename": "TimelineAddToModule",
                "moduleItems": moduleItems.map { ["item": ["itemContent": ["tweet_results": ["result": $0]]]] }
            ])
        }
        return data(["data": ["user_result_by_screen_name": ["result": [
            "__typename": "User", "id": "VXNlcjox", field: ["timeline": ["instructions": instructions]]
        ] as Object]]])
    }

    static func userTweets(_ posts: [Object], cursor value: String? = nil, pinned: Object? = nil) -> Data {
        var instructions: [Object] = [["type": "TimelineClearCache"]]
        if let pinned { instructions.append(["type": "TimelinePinEntry", "entry": item(pinned)]) }
        instructions.append([
            "type": "TimelineAddEntries", "entries": posts.map(item) + (value.map { [cursor($0, relay: false)] } ?? [])
        ])
        return data(["data": ["user": ["result": ["timeline_v2": ["timeline": ["instructions": instructions]]]]]])
    }

    static func homeLatest(_ posts: [Object], cursor value: String? = nil) -> Data {
        let entries = posts.map(item) + (value.map { [cursor($0, relay: true)] } ?? [])
        return data(["data": ["home": ["home_timeline_urt": [
            "instructions": [["__typename": "TimelineAddEntries", "entries": entries] as Object]
        ]]]])
    }

    // MARK: - Models

    static let referenceDate = Date(timeIntervalSince1970: 1_798_000_000)

    /// A post ID that encodes `date`, the way X's do.
    static func postID(at date: Date, sequence: UInt64 = 0) -> String {
        let milliseconds = UInt64((date.timeIntervalSince1970 * 1000).rounded()) - 1_288_834_974_657
        return String(milliseconds << 22 | sequence)
    }

    static func video(
        _ postID: String, hoursAgo: Double = 0, caption: String = "", handle: String = "SpaceX", mediaID: String? = nil,
        size: PixelSize? = nil, repostedBy: String? = nil, broadcast: Broadcast? = nil
    ) -> XVideo {
        XVideo(
            postID: postID,
            author: XChannel(handle: handle, displayName: handle),
            caption: caption,
            createdAt: referenceDate.addingTimeInterval(-hoursAgo * 3600),
            size: size,
            repostedBy: repostedBy,
            clips: broadcast != nil ? [] : [
                VideoClip(
                    mediaID: mediaID ?? "media-\(postID)", thumbnailURL: nil, duration: 60, size: size, isGIF: false,
                    variants: [VideoVariant(url: URL(string: "https://video.twimg.com/\(postID).m3u8")!, contentType: "application/x-mpegURL", bitrate: nil)]
                )
            ],
            broadcast: broadcast
        )
    }
}
