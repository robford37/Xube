import SwiftUI

/// Full-width spotlight at the top of Home. The artwork stays sharp on the right and dissolves
/// into a blurred copy of itself behind the text.
struct HeroBanner: View {
    @Environment(AppModel.self) private var model
    let video: XVideo
    let queue: [XVideo]

    private static let height: CGFloat = 860

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Spacer()
            HStack(spacing: 14) {
                VideoBadges(video: video)
                Text(facts)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.8))
            }
            Text(video.title)
                .font(.system(size: 62, weight: .bold))
                .tracking(-1)
                .lineLimit(3)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: 1040, alignment: .leading)
                .shadow(color: .black.opacity(0.5), radius: 14)
            HStack(spacing: 16) {
                Avatar(channel: video.author, diameter: 52)
                Text(video.author.displayName).font(.callout.weight(.semibold))
                if video.author.isVerified {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.accent)
                        .accessibilityLabel("Verified")
                }
                Text(video.author.atHandle).font(.callout).foregroundStyle(Theme.secondaryText)
            }
            buttons.padding(.top, 14)
        }
        .padding(.horizontal, Theme.margin)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.height)
        .background(alignment: .top) { backdrop }
        .id(video.id)
        .transition(.opacity)
        .animation(.easeInOut(duration: 0.4), value: video.id)
    }

    private var buttons: some View {
        HStack(spacing: 26) {
            Button { model.play(video, in: queue) } label: {
                Label(isResumable ? "Resume" : "Watch Now", systemImage: "play.fill")
            }
            .accessibilityIdentifier("home.hero.watch")
            Button { model.library.toggleSaved(video) } label: {
                Label(isSaved ? "Saved" : "Save", systemImage: isSaved ? "bookmark.fill" : "bookmark")
            }
            .accessibilityIdentifier("home.hero.save")
            Button { model.open(video.author) } label: {
                Label("Open Channel", systemImage: "person.crop.circle")
            }
            .accessibilityIdentifier("home.hero.channel")
        }
        .buttonStyle(PillButtonStyle())
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
    }

    private var isSaved: Bool { model.library.isSaved(video) }
    private var isResumable: Bool { model.library.progress(for: video)?.isResumable == true }

    private var facts: String {
        [
            video.duration.map { DisplayFormat.duration($0) },
            DisplayFormat.relative(video.createdAt),
            video.viewCount.map { "\(DisplayFormat.count($0)) views" }
        ].compactMap { $0 }.joined(separator: "  ·  ")
    }

    private var backdrop: some View {
        Color.clear
            .overlay {
                RemoteImage(url: video.thumbnailURL, size: .card)
                    .blur(radius: 60)
                    .opacity(0.55)
            }
            .clipped()
            .overlay(alignment: .topTrailing) {
                Color.clear
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay { RemoteImage(url: video.thumbnailURL, size: .backdrop) }
                    .clipped()
                    .mask {
                        LinearGradient(
                            stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.75), location: 0.35), .init(color: .black, location: 0.6)],
                            startPoint: .leading, endPoint: .trailing
                        )
                    }
            }
            .overlay {
                LinearGradient(colors: [Theme.background.opacity(0.85), .clear], startPoint: .leading, endPoint: .center)
            }
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: Theme.background.opacity(0.6), location: 0),
                        .init(color: .clear, location: 0.2),
                        .init(color: .clear, location: 0.45),
                        .init(color: Theme.background, location: 1)
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .accessibilityHidden(true)
    }
}
