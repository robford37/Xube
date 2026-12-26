import Foundation

/// Read-only view over untyped JSON.
///
/// X's payloads are deeply nested and change shape without notice, so lookups never fail:
/// a missing key yields an empty node, and only the leaf accessors return optionals.
struct JSON {
    private let raw: Any?

    init(_ raw: Any?) {
        self.raw = raw is NSNull ? nil : raw
    }

    init(data: Data) {
        self.init(try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
    }

    subscript(key: String) -> JSON { JSON((raw as? [String: Any])?[key]) }

    var exists: Bool { raw != nil }
    var array: [JSON] { (raw as? [Any])?.map { JSON($0) } ?? [] }
    var object: [String: JSON] { (raw as? [String: Any])?.mapValues { JSON($0) } ?? [:] }

    /// Numbers are also returned as text, because X sends IDs and counts in both forms.
    var string: String? {
        if let text = raw as? String { return text }
        return (raw as? NSNumber)?.stringValue
    }

    var int: Int? {
        if let number = raw as? NSNumber { return number.intValue }
        return (raw as? String).flatMap { Int($0) }
    }

    var double: Double? {
        if let number = raw as? NSNumber { return number.doubleValue }
        return (raw as? String).flatMap { Double($0) }
    }

    var bool: Bool? { raw as? Bool }
    var url: URL? { (raw as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) } }

    /// First node that exists, for values that X has moved between releases.
    static func first(_ candidates: JSON...) -> JSON {
        candidates.first(where: \.exists) ?? JSON(nil)
    }
}
