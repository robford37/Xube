import Foundation

/// Request details shared by everything that talks to x.com.
enum XWeb {
    /// The public bearer token shipped in X's own web client. It identifies the client, not a person.
    static let publicBearer = "AAAAAAAAAAAAAAAAAAAAANRILgAAAAAAnNwIzUejRCOuH5E6I8xnZz4puTs%3D1Zv7ttfk8LF81IUq16cHjhLTvJu4FA33AGWWjCpTnA"
    static let desktopUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    static let mobileUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    static func signedInRequest(url: URL, authToken: String, ct0: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(publicBearer)", forHTTPHeaderField: "Authorization")
        request.setValue(ct0, forHTTPHeaderField: "x-csrf-token")
        request.setValue("OAuth2Session", forHTTPHeaderField: "x-twitter-auth-type")
        request.setValue("yes", forHTTPHeaderField: "x-twitter-active-user")
        request.setValue("auth_token=\(authToken); ct0=\(ct0)", forHTTPHeaderField: "Cookie")
        request.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://x.com", forHTTPHeaderField: "Origin")
        request.setValue("https://x.com/", forHTTPHeaderField: "Referer")
        return request
    }

    static func guestRequest(url: URL, guestToken: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(publicBearer)", forHTTPHeaderField: "Authorization")
        request.setValue(guestToken, forHTTPHeaderField: "x-guest-token")
        request.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Cookies are set per request, so the shared jar must never add or remember any.
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }

    /// The `ct0` cookie X set in this response, if any.
    static func issuedCSRFToken(in response: HTTPURLResponse) -> String? {
        guard let url = response.url else { return nil }
        let headers = response.allHeaderFields.reduce(into: [String: String]()) { result, field in
            if let key = field.key as? String, let value = field.value as? String { result[key] = value }
        }
        return HTTPCookie.cookies(withResponseHeaderFields: headers, for: url)
            .first { $0.name == "ct0" && !$0.value.isEmpty }?.value
    }

    /// X serves avatars at 48pt unless a larger rendition is requested.
    static func largeAvatarURL(_ raw: String?) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        return URL(string: raw.replacingOccurrences(of: "_normal.", with: "_400x400."))
    }
}
