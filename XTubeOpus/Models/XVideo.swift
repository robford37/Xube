import Foundation

struct VideoVariant: Codable, Hashable, Sendable {
    let url: URL
    let contentType: String
    let bitrate: Int?

    var isHLS: Bool {
        contentType.lowercased().contains("mpegurl") || url.pathExtension.lowercased() == "m3u8"
    }

    var isPlayable: Bool { isHLS || contentType.lowercased() == "video/mp4" }

    /// X encodes the frame size in the path, e.g. `/vid/avc1/3840x2160/`.
    var pixelSize: PixelSize? {
        for component in url.pathComponents {
            let parts = component.split(separator: "x")
            if parts.count == 2, let width = Int(parts[0]), let height = Int(parts[1]) {
                return PixelSize(width: width, height: height)
            }
        }
        return nil
    }
}

struct PixelSize: Codable, Hashable, Sendable {
    let width: Int
    let height: Int

    var shortSide: Int { min(width, height) }
    var longSide: Int { max(width, height) }
    var area: Int { width * height }
}

/// One playable file. A post can carry several.
struct VideoClip: Codable, Hashable, Sendable {
    let mediaID: String?
    let thumbnailURL: URL?
    let duration: TimeInterval?
    let size: PixelSize?
    let isGIF: Bool
    let variants: [VideoVariant]
}

struct Broadcast: Codable, Hashable, Sendable {
    let broadcastID: String?
    let mediaKey: String?
    var isLive: Bool

    var identity: String? { broadcastID ?? mediaKey }
}

struct XVideo: Codable, Hashable, Identifiable, Sendable {
    let postID: String
    var author: XChannel
    var caption: String
    /// When the post reached the feed: for a repost, the time it was reposted.
    var createdAt: Date
    var thumbnailURL: URL?
    var size: PixelSize?
    var viewCount: Int?
    var likeCount: Int?
    var repostedBy: String?
    var clips: [VideoClip]
    var broadcast: Broadcast?

    var id: String { broadcast?.identity.map { "broadcast:\($0)" } ?? "post:\(postID)" }
    var isLive: Bool { broadcast?.isLive == true }
    var isReplay: Bool { broadcast.map { !$0.isLive } ?? false }
    var duration: TimeInterval? { clips.first?.duration }
    var postURL: URL? { URL(string: "https://x.com/\(author.handle)/status/\(postID)") }

    var title: String {
        if !caption.isEmpty { return caption }
        return isLive ? "\(author.displayName) is live" : "Video from \(author.displayName)"
    }

    var resolutionLabel: String? {
        guard let size else { return nil }
        switch size.longSide {
        case 3200...: return "4K"
        case 2500..<3200: return "1440p"
        case 1900..<2500: return "HD"
        default: return nil
        }
    }

    /// Drops renditions that playback never picks. tvOS terminates apps whose defaults grow past 1 MB,
    /// so anything persisted there has to stay small.
    var compact: XVideo {
        var copy = self
        copy.author.bio = nil
        copy.clips = clips.map { clip in
            let files = clip.variants.filter { !$0.isHLS && $0.isPlayable }.sorted { ($0.bitrate ?? 0) > ($1.bitrate ?? 0) }
            let kept = clip.variants.filter(\.isHLS).prefix(1) + files.prefix(1)
            return VideoClip(
                mediaID: clip.mediaID, thumbnailURL: clip.thumbnailURL, duration: clip.duration,
                size: clip.size, isGIF: clip.isGIF, variants: Array(kept)
            )
        }
        return copy
    }
}
