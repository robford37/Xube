import Foundation
import Observation

/// JSON values in `UserDefaults`, which is the only storage tvOS promises to keep.
struct DefaultsStorage {
    let defaults: UserDefaults

    init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load<Value: Decodable>(_ type: Value.Type, key: String) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    func save<Value: Encodable>(_ value: Value, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}

@MainActor
@Observable
final class Preferences {
    var quality: VideoQuality {
        didSet { storage.save(quality, key: Key.quality) }
    }

    var autoPlayNext: Bool {
        didSet { storage.save(autoPlayNext, key: Key.autoPlayNext) }
    }

    @ObservationIgnored private let storage: DefaultsStorage

    private enum Key {
        static let quality = "preferences.quality"
        static let autoPlayNext = "preferences.autoPlayNext"
    }

    init(storage: DefaultsStorage = DefaultsStorage()) {
        self.storage = storage
        quality = storage.load(VideoQuality.self, key: Key.quality) ?? .automatic
        autoPlayNext = storage.load(Bool.self, key: Key.autoPlayNext) ?? true
    }
}
