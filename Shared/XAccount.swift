import Foundation

/// A verified X account together with the session that proves it.
struct XAccount: Codable, Hashable, Sendable {
    var authToken: String
    var ct0: String
    var userID: String
    var handle: String
    var displayName: String
    var avatarURL: URL?
    var isVerified: Bool
    var followingCount: Int?
    var followerCount: Int?
    var signedInAt: Date

    /// `nil` only when the stored token is unusable, which also means the account is not signed in.
    var credentials: XCredentials? { XCredentials(authToken: authToken, ct0: ct0) }
}
