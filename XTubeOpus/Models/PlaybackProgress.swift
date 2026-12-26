import Foundation

struct PlaybackProgress: Codable, Hashable, Sendable {
    var clipIndex: Int
    var position: TimeInterval
    var duration: TimeInterval

    var fraction: Double {
        guard duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    /// Worth offering as "continue watching": past the opening seconds and not into the credits.
    var isResumable: Bool {
        duration >= 15 && position >= 5 && !isFinished
    }

    var isFinished: Bool {
        duration > 0 && (fraction >= 0.95 || duration - position <= 5)
    }
}

struct HistoryEntry: Codable, Hashable, Identifiable, Sendable {
    var video: XVideo
    var progress: PlaybackProgress?
    var watchedAt: Date

    var id: String { video.id }
}
