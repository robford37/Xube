import Foundation

/// Keeps the last feed on disk so that Home has something to show the moment the app opens.
/// tvOS may purge this at any time, so nothing here is the only copy.
actor FeedCache {
    struct Snapshot: Codable, Sendable {
        var videosByChannel: [String: [XVideo]]
    }

    private let url: URL

    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]) {
        url = directory.appendingPathComponent("feed-v1.json")
    }

    func load() -> Snapshot? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) }
    }

    func save(_ snapshot: Snapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
