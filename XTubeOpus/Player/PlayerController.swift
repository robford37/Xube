import AVFoundation
import AVKit
import Combine
import Foundation
import Observation
import UIKit

/// A list of videos to play, starting at one of them.
struct PlaybackQueue: Identifiable, Sendable {
    let id = UUID()
    let videos: [XVideo]
    let startIndex: Int

    init(videos: [XVideo], startingAt video: XVideo) {
        if let index = videos.firstIndex(where: { $0.id == video.id }) {
            self.videos = videos
            startIndex = index
        } else {
            self.videos = [video]
            startIndex = 0
        }
    }
}

@MainActor
@Observable
final class PlayerController {
    enum Status: Equatable {
        case loading
        case playing
        case failed(String)
    }

    struct UpNext: Equatable {
        let video: XVideo
        var secondsRemaining: Int
    }

    private(set) var status = Status.loading
    private(set) var video: XVideo
    private(set) var clipIndex = 0
    private(set) var upNext: UpNext?

    let player = AVPlayer()

    @ObservationIgnored var onFinished: (() -> Void)?
    @ObservationIgnored private let queue: PlaybackQueue
    @ObservationIgnored private let client: XClient
    @ObservationIgnored private let library: LibraryStore
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private var index: Int
    @ObservationIgnored private var isPlayingLive = false
    @ObservationIgnored private var isUpNextDismissed = false
    @ObservationIgnored private var lastSavedPosition: TimeInterval = 0
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var itemObservers: Set<AnyCancellable> = []
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    private static let upNextLeadTime: TimeInterval = 10
    private static let saveInterval: TimeInterval = 5

    init(queue: PlaybackQueue, client: XClient, library: LibraryStore, preferences: Preferences) {
        self.queue = queue
        self.client = client
        self.library = library
        self.preferences = preferences
        index = queue.startIndex
        video = queue.videos[queue.startIndex]
    }

    var nextVideo: XVideo? {
        let next = index + 1
        return queue.videos.indices.contains(next) ? queue.videos[next] : nil
    }

    // MARK: - Lifecycle

    func start() {
        guard timeObserver == nil else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 2), queue: .main
        ) { [weak self] time in
            let position = time.seconds
            MainActor.assumeIsolated { self?.tick(position) }
        }
        let progress = library.progress(for: video)
        load(clip: progress?.isResumable == true ? progress?.clipIndex ?? 0 : 0, resuming: progress)
    }

    func stop() {
        saveProgress()
        loadTask?.cancel()
        itemObservers.removeAll()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Actions

    func retry() {
        load(clip: clipIndex, resuming: library.progress(for: video))
    }

    func selectClip(_ clip: Int) {
        guard clip != clipIndex, video.clips.indices.contains(clip) else { return }
        load(clip: clip, resuming: nil)
    }

    func playNext() {
        guard let next = nextVideo else { return }
        saveProgress()
        index += 1
        video = next
        let progress = library.progress(for: next)
        load(clip: progress?.isResumable == true ? progress?.clipIndex ?? 0 : 0, resuming: progress)
    }

    func dismissUpNext() {
        isUpNextDismissed = true
        upNext = nil
    }

    // MARK: - Loading

    private func load(clip: Int, resuming progress: PlaybackProgress?) {
        loadTask?.cancel()
        itemObservers.removeAll()
        player.replaceCurrentItem(with: nil)
        status = .loading
        upNext = nil
        isUpNextDismissed = false
        isPlayingLive = false
        lastSavedPosition = 0
        clipIndex = video.clips.indices.contains(clip) ? clip : 0

        let resumePosition = progress.flatMap { $0.isResumable && $0.clipIndex == clipIndex ? $0.position : nil }
        let video = self.video
        loadTask = Task {
            do {
                let url = try await streamURL(for: video)
                guard !Task.isCancelled else { return }
                play(url, resumingAt: isPlayingLive ? nil : resumePosition)
            } catch {
                guard !Task.isCancelled else { return }
                status = .failed(error.localizedDescription)
            }
        }
        library.recordWatch(video)
    }

    private func streamURL(for video: XVideo) async throws -> URL {
        if let broadcast = video.broadcast {
            let stream = try await client.resolve(broadcast)
            if !Task.isCancelled { isPlayingLive = stream.isLive }
            return stream.streamURL
        }
        guard video.clips.indices.contains(clipIndex),
              let variant = preferences.quality.preferredVariant(in: video.clips[clipIndex].variants) else {
            throw XClientError.unavailable("This post doesn’t have a video that Apple TV can play.")
        }
        return variant.url
    }

    private func play(_ url: URL, resumingAt position: TimeInterval?) {
        let item = AVPlayerItem(url: url)
        if let limit = preferences.quality.maximumResolution {
            item.preferredMaximumResolution = CGSize(width: limit.width, height: limit.height)
        }
        item.externalMetadata = metadata()

        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak item] status in
                guard let self, let item, item === self.player.currentItem else { return }
                self.itemStatusChanged(status, of: item, resumingAt: position)
            }
            .store(in: &itemObservers)

        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.clipEnded() }
            .store(in: &itemObservers)

        player.replaceCurrentItem(with: item)
    }

    private func itemStatusChanged(_ itemStatus: AVPlayerItem.Status, of item: AVPlayerItem, resumingAt position: TimeInterval?) {
        switch itemStatus {
        case .readyToPlay:
            guard status == .loading else { return }
            if let position {
                player.seek(to: CMTime(seconds: position, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            }
            status = .playing
            player.play()
        case .failed:
            saveProgress()
            status = .failed(item.error?.localizedDescription ?? "This video couldn’t be played.")
        default:
            break
        }
    }

    // MARK: - Progress

    /// The length of what is playing, or `nil` for live streams, which have none.
    private var knownDuration: TimeInterval? {
        guard !isPlayingLive, let seconds = player.currentItem?.duration.seconds, seconds.isFinite, seconds > 0 else { return nil }
        return seconds
    }

    private func tick(_ position: TimeInterval) {
        guard status == .playing, position.isFinite, let duration = knownDuration else { return }
        if abs(position - lastSavedPosition) >= Self.saveInterval { saveProgress() }
        updateUpNext(remaining: duration - position, duration: duration)
    }

    private func updateUpNext(remaining: TimeInterval, duration: TimeInterval) {
        let isLastClip = clipIndex >= video.clips.count - 1
        // A countdown over most of a short clip would be in the way.
        let leadTime = min(Self.upNextLeadTime, duration * 0.3)
        guard preferences.autoPlayNext, !isUpNextDismissed, isLastClip, remaining <= leadTime, let next = nextVideo else {
            if upNext != nil { upNext = nil }
            return
        }
        let updated = UpNext(video: next, secondsRemaining: max(Int(remaining.rounded(.up)), 0))
        if updated != upNext { upNext = updated }
    }

    private func saveProgress() {
        guard status == .playing, let duration = knownDuration else { return }
        let position = player.currentTime().seconds
        guard position.isFinite else { return }
        lastSavedPosition = position
        library.recordWatch(video, progress: PlaybackProgress(clipIndex: clipIndex, position: position, duration: duration))
    }

    private func clipEnded() {
        guard status == .playing else { return }
        saveProgress()
        if clipIndex + 1 < video.clips.count {
            load(clip: clipIndex + 1, resuming: nil)
        } else if preferences.autoPlayNext, !isUpNextDismissed, nextVideo != nil {
            playNext()
        } else {
            onFinished?()
        }
    }

    // MARK: - Metadata

    /// Fills the title and artwork in the native transport bar and info panel.
    private func metadata() -> [AVMetadataItem] {
        var items = [
            metadataItem(.commonIdentifierTitle, video.title as NSString),
            metadataItem(.iTunesMetadataTrackSubTitle, "\(video.author.displayName) · \(video.author.atHandle)" as NSString),
            metadataItem(.commonIdentifierDescription, video.caption as NSString)
        ]
        let artworkURL = video.clips.indices.contains(clipIndex) ? video.clips[clipIndex].thumbnailURL : video.thumbnailURL
        if let artworkURL, let artwork = ImageLoader.shared.cachedImage(for: artworkURL), let data = artwork.jpegData(compressionQuality: 0.9) {
            items.append(metadataItem(.commonIdentifierArtwork, data as NSData))
        }
        return items
    }

    private func metadataItem(_ identifier: AVMetadataIdentifier, _ value: NSCopying & NSObjectProtocol) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = value
        item.extendedLanguageTag = "und"
        return item
    }
}
