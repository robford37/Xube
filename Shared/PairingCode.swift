import Foundation

/// The six-character code that proves someone can see the TV screen.
///
/// Always displayed as `XXX-XXX`; compared without regard to case, dashes, or whitespace.
struct PairingCode: Hashable, Sendable, CustomStringConvertible {
    static let length = 6

    /// Omits characters that are easy to confuse across a living room (0/O, 1/I/L).
    static let alphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")

    /// Six uppercase alphanumerics with no separator.
    let rawValue: String

    init?(_ input: String) {
        let normalized = Self.normalize(input)
        guard normalized.count == Self.length else { return nil }
        rawValue = normalized
    }

    private init(generated: String) {
        rawValue = generated
    }

    static func random() -> PairingCode {
        var generator = SystemRandomNumberGenerator()
        return random(using: &generator)
    }

    static func random<G: RandomNumberGenerator>(using generator: inout G) -> PairingCode {
        PairingCode(generated: String((0..<length).map { _ in alphabet.randomElement(using: &generator)! }))
    }

    static func normalize(_ input: String) -> String {
        String(input.uppercased().unicodeScalars.filter { scalar in
            ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar)
        }.map(Character.init))
    }

    /// Formats partial input for display while someone is still typing.
    static func format(_ input: String) -> String {
        let characters = Array(normalize(input).prefix(length))
        guard characters.count > 3 else { return String(characters) }
        return String(characters[0..<3]) + "-" + String(characters[3...])
    }

    var display: String { Self.format(rawValue) }
    var description: String { display }

    func matches(_ input: String) -> Bool {
        Self.normalize(input) == rawValue
    }
}
