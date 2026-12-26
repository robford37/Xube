import ImageIO
import UIKit

/// Downloads, downsizes, and caches artwork.
///
/// Scrolling a grid recreates its cells constantly. A decoded in-memory cache keeps thumbnails from
/// flashing, and decoding at display size keeps dozens of 2048-pixel images from exhausting memory.
actor ImageLoader {
    static let shared = ImageLoader()

    enum Size: Int, CaseIterable, Sendable {
        case avatar = 240
        case card = 1120
        case backdrop = 2048
    }

    private nonisolated let cache = ImageCache()
    private var downloads: [String: Task<UIImage?, Never>] = [:]
    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 16 << 20, diskCapacity: 400 << 20)
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.httpMaximumConnectionsPerHost = 8
        session = URLSession(configuration: configuration)
    }

    nonisolated func cachedImage(for url: URL, size: Size) -> UIImage? {
        cache[Self.key(url, size)]
    }

    /// Whichever rendition is in memory, largest first.
    nonisolated func cachedImage(for url: URL) -> UIImage? {
        [Size.backdrop, .card, .avatar].lazy.compactMap { self.cachedImage(for: url, size: $0) }.first
    }

    func image(for url: URL, size: Size) async -> UIImage? {
        let key = Self.key(url, size)
        if let cached = cache[key] { return cached }
        if let download = downloads[key] { return await download.value }

        let session = self.session
        let download = Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let (data, _) = try? await session.data(from: url) else { return nil }
            return Self.decode(data, maximumPixelSize: size.rawValue)
        }
        downloads[key] = download
        let image = await download.value
        downloads[key] = nil
        if let image { cache[key] = image }
        return image
    }

    private static func key(_ url: URL, _ size: Size) -> String {
        "\(size.rawValue)|\(url.absoluteString)"
    }

    private static func decode(_ data: Data, maximumPixelSize: Int) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// `NSCache` is documented as thread-safe but isn't marked `Sendable`.
private final class ImageCache: @unchecked Sendable {
    private let storage = NSCache<NSString, UIImage>()

    init() {
        storage.totalCostLimit = 256 << 20
    }

    subscript(key: String) -> UIImage? {
        get { storage.object(forKey: key as NSString) }
        set {
            guard let newValue else { return storage.removeObject(forKey: key as NSString) }
            let pixels = Int(newValue.size.width * newValue.scale * newValue.size.height * newValue.scale)
            storage.setObject(newValue, forKey: key as NSString, cost: pixels * 4)
        }
    }
}
