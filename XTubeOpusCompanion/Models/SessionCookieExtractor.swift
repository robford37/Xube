import Foundation

/// Picks X's session out of a web view's cookie jar.
enum SessionCookieExtractor {
    /// Returns a session only when both cookies are present. `auth_token` arrives a moment before `ct0`.
    static func credentials(from cookies: [HTTPCookie], now: Date = Date()) -> XCredentials? {
        guard let authToken = value(of: "auth_token", in: cookies, now: now),
              let ct0 = value(of: "ct0", in: cookies, now: now) else { return nil }
        return XCredentials(authToken: authToken, ct0: ct0)
    }

    private static func value(of name: String, in cookies: [HTTPCookie], now: Date) -> String? {
        cookies
            .filter { $0.name == name && !$0.value.isEmpty && ($0.expiresDate ?? .distantFuture) > now }
            .compactMap { cookie in domainPriority(cookie.domain).map { (priority: $0, value: cookie.value) } }
            .max { $0.priority < $1.priority }?
            .value
    }

    /// X still sets some cookies on twitter.com, and those can be stale.
    private static func domainPriority(_ domain: String) -> Int? {
        let domain = domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if domain == "x.com" { return 3 }
        if domain.hasSuffix(".x.com") { return 2 }
        if domain == "twitter.com" || domain.hasSuffix(".twitter.com") { return 1 }
        return nil
    }
}
