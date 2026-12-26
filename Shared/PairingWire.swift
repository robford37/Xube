import Foundation

enum PairingService {
    static let bonjourType = "_xtubeopus._tcp"
    static let appIdentifier = "XTubeOpus"
    static let pingPath = "api/ping"
    static let connectPath = "api/connect"
}

/// Body of `GET /api/ping`.
struct PairingPing: Codable, Equatable, Sendable {
    var ok = true
    var app = PairingService.appIdentifier
    var deviceName: String
    var requiresCode = true
}

/// Body of `POST /api/connect`. The web form uses `rawInput`; the iPhone app sends the cookies.
struct PairingRequest: Codable, Equatable, Sendable {
    var code: String
    var authToken: String?
    var ct0: String?
    var rawInput: String?

    init(code: String, authToken: String? = nil, ct0: String? = nil, rawInput: String? = nil) {
        self.code = code
        self.authToken = authToken
        self.ct0 = ct0
        self.rawInput = rawInput
    }

    /// Accepts `authToken` and `auth_token` spellings, from either JSON or form fields.
    init(fields: [String: String]) {
        func value(_ keys: String...) -> String? {
            keys.lazy.compactMap { fields[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
        }
        code = value("code", "pairingCode", "pairing_code") ?? ""
        authToken = value("authToken", "auth_token")
        ct0 = value("ct0", "csrfToken")
        rawInput = value("rawInput", "raw_input")
    }

    var credentials: XCredentials? {
        if let authToken, let parsed = XCredentials(authToken: authToken, ct0: ct0) { return parsed }
        return [rawInput, authToken].lazy.compactMap { $0 }.compactMap(XCredentials.init(parsing:)).first
    }
}

/// Reply to `POST /api/connect`.
struct PairingResponse: Codable, Equatable, Sendable {
    var ok: Bool
    var handle: String?
    var displayName: String?
    var avatarURL: URL?
    var message: String?

    static func success(_ account: XAccount) -> PairingResponse {
        PairingResponse(ok: true, handle: account.handle, displayName: account.displayName, avatarURL: account.avatarURL)
    }

    static func failure(_ message: String) -> PairingResponse {
        PairingResponse(ok: false, message: message)
    }
}
