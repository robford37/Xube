import Foundation

/// Collapses repeats of the same video and puts a feed in strict newest-first order.
///
/// Two posts are the same video when they share a post, broadcast, or media ID, or when one author
/// posts the same caption twice within 48 hours. The window is measured from the post that is kept,
/// so a daily series with a fixed caption is thinned out but never collapses into a single entry.
enum VideoDeduplicator {
    static let captionWindow: TimeInterval = 48 * 60 * 60

    /// Captions shorter than this ("Wow", "🚀") say nothing about whether two videos match.
    static let minimumCaptionLength = 8

    static func merge(_ videos: [XVideo]) -> [XVideo] {
        var kept: [XVideo] = []
        var indexByIdentity: [String: Int] = [:]
        var anchorsByCaption: [String: [(index: Int, date: Date)]] = [:]

        for video in videos.sorted(by: isNewer) {
            let identities = identities(of: video)
            let caption = captionKey(for: video)

            let match = identities.lazy.compactMap { indexByIdentity[$0] }.first
                ?? caption.flatMap { key in
                    anchorsByCaption[key]?.first { abs($0.date.timeIntervalSince(video.createdAt)) < captionWindow }?.index
                }

            if let match {
                kept[match] = preferred(kept[match], video)
                for identity in identities where indexByIdentity[identity] == nil {
                    indexByIdentity[identity] = match
                }
            } else {
                let index = kept.count
                kept.append(video)
                for identity in identities { indexByIdentity[identity] = index }
                if let caption { anchorsByCaption[caption, default: []].append((index, video.createdAt)) }
            }
        }
        // Keeping the better copy can swap in one with an earlier date.
        return kept.sorted(by: isNewer)
    }

    static func isNewer(_ lhs: XVideo, _ rhs: XVideo) -> Bool {
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
        // Post IDs grow over time, so a longer or larger ID is the later post.
        if lhs.postID.count != rhs.postID.count { return lhs.postID.count > rhs.postID.count }
        return lhs.postID > rhs.postID
    }

    static func normalizedCaption(_ caption: String) -> String {
        caption
            .replacingOccurrences(of: #"https?://\S+"#, with: " ", options: .regularExpression)
            .lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .joined(separator: " ")
    }

    private static func identities(of video: XVideo) -> [String] {
        var keys = ["post:\(video.postID)"]
        if let broadcast = video.broadcast?.identity { keys.append("broadcast:\(broadcast)") }
        keys += video.clips.compactMap { $0.mediaID.map { "media:\($0)" } }
        return keys
    }

    /// Broadcasts are exempt: SpaceX streams several launches a week that are all titled "Starlink Mission".
    private static func captionKey(for video: XVideo) -> String? {
        guard video.broadcast == nil else { return nil }
        let caption = normalizedCaption(video.caption)
        guard caption.count >= minimumCaptionLength else { return nil }
        return "\(video.author.id)|\(caption)"
    }

    private static func preferred(_ current: XVideo, _ candidate: XVideo) -> XVideo {
        rank(current).lexicographicallyPrecedes(rank(candidate)) ? candidate : current
    }

    private static func rank(_ video: XVideo) -> [Int] {
        [video.isLive ? 1 : 0, video.repostedBy == nil ? 1 : 0, video.clips.count, video.size?.area ?? 0]
    }
}
