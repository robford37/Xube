import Foundation

struct XChannel: Codable, Hashable, Identifiable, Sendable {
    var handle: String
    var displayName: String
    var userID: String?
    var avatarURL: URL?
    var bio: String?
    var followerCount: Int?
    var isVerified = false

    var id: String { Self.key(handle) }
    var atHandle: String { "@\(handle)" }

    static func key(_ handle: String) -> String { handle.lowercased() }

    static let defaults: [XChannel] = [
        XChannel(handle: "SpaceX", displayName: "SpaceX", userID: "34743251", isVerified: true),
        XChannel(handle: "Tesla", displayName: "Tesla", userID: "13298072", isVerified: true),
        XChannel(handle: "elonmusk", displayName: "Elon Musk", userID: "44196397", isVerified: true),
        XChannel(handle: "ElectricRob", displayName: "ElectricRob", userID: "15225687", isVerified: true)
    ]

    /// Extracts a handle from `@name`, `name`, or a profile URL. Returns `nil` when it can't be one.
    static func parseHandle(_ input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = text.range(of: #"^(https?://)?(www\.|mobile\.)?(x|twitter)\.com/"#, options: [.regularExpression, .caseInsensitive]) {
            text = String(text[range.upperBound...].prefix { $0 != "/" && $0 != "?" })
        }
        if text.hasPrefix("@") { text.removeFirst() }
        guard text.range(of: "^[A-Za-z0-9_]{1,20}$", options: .regularExpression) != nil else { return nil }
        return text
    }
}
