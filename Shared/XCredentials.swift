import Foundation

/// The two cookies that make up a signed-in x.com browser session.
struct XCredentials: Codable, Hashable, Sendable {
    let authToken: String
    /// CSRF token. When missing, `XSessionVerifier` asks X for a fresh one.
    let ct0: String?

    init?(authToken: String, ct0: String? = nil) {
        guard let token = Self.cookieValue(authToken), token.count >= 20 else { return nil }
        self.authToken = token
        self.ct0 = ct0.flatMap(Self.cookieValue)
    }

    /// Finds the session in whatever was pasted: a `Cookie:` header, a "Copy as cURL" command,
    /// a JSON cookie export, or a bare `auth_token` value.
    init?(parsing input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let token = Self.value(named: "auth_token", in: text) {
            self.init(authToken: token, ct0: Self.value(named: "ct0", in: text))
        } else if text.range(of: "^[A-Fa-f0-9]{32,}$", options: .regularExpression) != nil {
            self.init(authToken: text)
        } else {
            return nil
        }
    }

    private static func cookieValue(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ;").union(.whitespacesAndNewlines))
        // Values end up in a Cookie header, so anything that could break out of one is rejected.
        guard trimmed.range(of: "^[A-Za-z0-9%._~+/=-]+$", options: .regularExpression) != nil else { return nil }
        return trimmed
    }

    private static func value(named name: String, in text: String) -> String? {
        let patterns = [
            #"(?<![A-Za-z0-9_])\#(name)["']?\s*[=:]\s*["']?([A-Za-z0-9%._~+/-]+)"#,
            #""name"\s*:\s*"\#(name)"[^{}]*?"value"\s*:\s*"([^"]+)""#,
            #""value"\s*:\s*"([^"]+)"[^{}]*?"name"\s*:\s*"\#(name)""#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { continue }
            return String(text[range])
        }
        return nil
    }
}
