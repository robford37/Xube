import SwiftUI

struct VideoCard: View {
    @Environment(AppModel.self) private var model
    let video: XVideo
    /// What plays next, in order. Contains `video`.
    let queue: [XVideo]
    var progress: PlaybackProgress?
    var onRemove: (() -> Void)?

    var body: some View {
        Button { model.play(video, in: queue) } label: { label }
            .buttonStyle(CardButtonStyle())
            .contextMenu {
                Button(
                    model.library.isSaved(video) ? "Remove from Watch Later" : "Watch Later",
                    systemImage: model.library.isSaved(video) ? "bookmark.slash" : "bookmark"
                ) { model.library.toggleSaved(video) }
                Button("Open \(video.author.atHandle)", systemImage: "person.crop.circle") { model.open(video.author) }
                if let onRemove {
                    Button("Remove from History", systemImage: "trash", role: .destructive, action: onRemove)
                }
            }
            .accessibilityLabel(accessibilityText)
            .accessibilityIdentifier("video.card.\(video.id)")
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 0) {
            VideoThumbnail(video: video)
                .overlay(alignment: .topLeading) { VideoBadges(video: video).padding(16) }
                .overlay(alignment: .bottomTrailing) {
                    if let duration = video.duration {
                        Badge(text: DisplayFormat.duration(duration)).padding(16)
                    }
                }
                .overlay(alignment: .bottom) {
                    if let progress = progress ?? model.library.progress(for: video), progress.position > 0 {
                        WatchedBar(fraction: progress.fraction)
                    }
                }

            HStack(alignment: .top, spacing: 18) {
                Avatar(channel: video.author, diameter: 56)
                VStack(alignment: .leading, spacing: 6) {
                    Text(video.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2, reservesSpace: true)
                        .multilineTextAlignment(.leading)
                    Text(byline)
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(20)
        }
    }

    private var byline: String {
        [
            video.author.displayName,
            DisplayFormat.relative(video.createdAt),
            video.viewCount.map { "\(DisplayFormat.count($0)) views" }
        ].compactMap { $0 }.joined(separator: " · ")
    }

    private var accessibilityText: String {
        [
            video.isLive ? "Live" : nil, video.title, byline, video.resolutionLabel,
            video.duration.map { DisplayFormat.duration($0) }
        ].compactMap { $0 }.joined(separator: ", ")
    }
}

struct VideoBadges: View {
    let video: XVideo

    var body: some View {
        HStack(spacing: 8) {
            if video.isLive { Badge(text: "LIVE", fill: Theme.live) }
            if video.isReplay { Badge(text: "REPLAY") }
            if let resolution = video.resolutionLabel, resolution != "HD" { Badge(text: resolution) }
            if video.clips.count > 1 { Badge(text: "\(video.clips.count) clips") }
        }
    }
}

struct Badge: View {
    let text: String
    var fill = Color.black.opacity(0.78)

    var body: some View {
        Text(text)
            .font(.system(size: 21, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct WatchedBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle().fill(.white.opacity(0.3))
                Rectangle().fill(Theme.accent).frame(width: proxy.size.width * fraction)
            }
        }
        .frame(height: 7)
        .accessibilityHidden(true)
    }
}
