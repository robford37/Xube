import Foundation

enum VideoQuality: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case maximum
    case fullHD
    case dataSaver

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "Automatic (up to 4K)"
        case .maximum: "Always Highest"
        case .fullHD: "1080p"
        case .dataSaver: "720p Data Saver"
        }
    }

    var detail: String {
        switch self {
        case .automatic: "Adapts to your connection. Best for most homes."
        case .maximum: "Plays the original file from the first frame. Needs fast, steady Wi-Fi."
        case .fullHD: "Adaptive streaming capped at 1080p."
        case .dataSaver: "Adaptive streaming capped at 720p."
        }
    }

    var maximumResolution: PixelSize? {
        switch self {
        case .automatic, .maximum: nil
        case .fullHD: PixelSize(width: 1920, height: 1080)
        case .dataSaver: PixelSize(width: 1280, height: 720)
        }
    }

    /// Adaptive streams are preferred except when the original file was asked for.
    func preferredVariant(in variants: [VideoVariant]) -> VideoVariant? {
        let playable = variants.filter(\.isPlayable)
        let stream = playable.first(where: \.isHLS)
        let files = playable.filter { !$0.isHLS }.sorted { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) }

        switch self {
        case .automatic:
            return stream ?? files.last
        case .maximum:
            return files.last ?? stream
        case .fullHD, .dataSaver:
            if let stream { return stream }
            let limit = maximumResolution?.shortSide ?? .max
            return files.last { ($0.pixelSize?.shortSide ?? 0) <= limit } ?? files.first
        }
    }
}
