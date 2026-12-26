import SwiftUI
import UIKit

/// Fills whatever frame it is given. Shows the cached image at once when there is one.
struct RemoteImage: View {
    let url: URL?
    let size: ImageLoader.Size

    @State private var loaded: (url: URL, image: UIImage)?

    var body: some View {
        ZStack {
            if let image = current {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: loaded?.url)
        .task(id: url) {
            guard let url, current == nil else { return }
            if let image = await ImageLoader.shared.image(for: url, size: size), !Task.isCancelled {
                loaded = (url, image)
            }
        }
    }

    private var current: UIImage? {
        guard let url else { return nil }
        if let loaded, loaded.url == url { return loaded.image }
        return ImageLoader.shared.cachedImage(for: url, size: size)
    }
}

/// A strict 16:9 frame. Portrait and square videos are cropped to fill it, never stretched.
struct VideoThumbnail: View {
    let video: XVideo

    var body: some View {
        Rectangle()
            .fill(LinearGradient(colors: [Theme.raised, Theme.card], startPoint: .topLeading, endPoint: .bottomTrailing))
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if video.thumbnailURL == nil {
                    Image(systemName: "play.rectangle")
                        .font(.system(size: 60, weight: .light))
                        .foregroundStyle(Theme.secondaryText)
                }
                RemoteImage(url: video.thumbnailURL, size: .card)
            }
            .clipped()
    }
}

struct Avatar: View {
    let url: URL?
    let name: String
    let diameter: CGFloat

    init(channel: XChannel, diameter: CGFloat) {
        self.init(url: channel.avatarURL, name: channel.displayName, diameter: diameter)
    }

    init(url: URL?, name: String, diameter: CGFloat) {
        self.url = url
        self.name = name
        self.diameter = diameter
    }

    var body: some View {
        ZStack {
            Circle().fill(Theme.raised)
            Text(name.prefix(1).uppercased())
                .font(.system(size: diameter * 0.42, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
            RemoteImage(url: url, size: .avatar)
        }
        .frame(width: diameter, height: diameter)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}
