import Foundation
import Observation

/// Saved videos, watch history, and playback positions.
@MainActor
@Observable
final class LibraryStore {
    /// Limits keep the stored JSON far below the 1 MB at which tvOS kills an app.
    static let maximumHistory = 80
    static let maximumSaved = 150

    private(set) var saved: [XVideo]
    private(set) var history: [HistoryEntry]

    @ObservationIgnored private let storage: DefaultsStorage

    private enum Key {
        static let saved = "library.saved"
        static let history = "library.history"
    }

    init(storage: DefaultsStorage = DefaultsStorage()) {
        self.storage = storage
        saved = storage.load([XVideo].self, key: Key.saved) ?? []
        history = storage.load([HistoryEntry].self, key: Key.history) ?? []
    }

    var continueWatching: [HistoryEntry] {
        history.filter { $0.progress?.isResumable == true }
    }

    func isSaved(_ video: XVideo) -> Bool {
        saved.contains { $0.id == video.id }
    }

    func toggleSaved(_ video: XVideo) {
        if isSaved(video) {
            saved.removeAll { $0.id == video.id }
        } else {
            saved.insert(video.compact, at: 0)
            saved = Array(saved.prefix(Self.maximumSaved))
        }
        storage.save(saved, key: Key.saved)
    }

    func progress(for video: XVideo) -> PlaybackProgress? {
        history.first { $0.id == video.id }?.progress
    }

    /// Moves the video to the top of the history. An existing position is kept unless a new one is given.
    func recordWatch(_ video: XVideo, progress: PlaybackProgress? = nil, at date: Date = Date()) {
        let entry = HistoryEntry(video: video.compact, progress: progress ?? self.progress(for: video), watchedAt: date)
        history.removeAll { $0.id == video.id }
        history.insert(entry, at: 0)
        history = Array(history.prefix(Self.maximumHistory))
        storage.save(history, key: Key.history)
    }

    func removeFromHistory(_ video: XVideo) {
        history.removeAll { $0.id == video.id }
        storage.save(history, key: Key.history)
    }

    func clearHistory() {
        history = []
        storage.save(history, key: Key.history)
    }
}
