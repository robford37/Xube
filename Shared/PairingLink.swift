import Foundation

/// Everything needed to reach one Apple TV: where it is, and the code shown on its screen.
///
/// The same link travels in two forms: the `http://` URL in the TV's QR code, and the
/// `xtubeopus://pair` deep link that the TV's web page uses to open the iPhone app.
struct PairingLink: Hashable, Sendable {
    static let deepLinkScheme = "xtubeopus"
    static let deepLinkHost = "pair"

    /// Scheme, host, and port only.
    let baseURL: URL
    let code: PairingCode

    init?(baseURL: URL, code: PairingCode) {
        guard let cleaned = Self.trustedBaseURL(baseURL) else { return nil }
        self.baseURL = cleaned
        self.code = code
    }

    init?(string: String) {
        guard let url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        self.init(url: url)
    }

    init?(url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased() else { return nil }
        let query = Self.query(components)

        switch scheme {
        case Self.deepLinkScheme:
            guard components.host?.lowercased() == Self.deepLinkHost,
                  let target = query["url"].flatMap(URL.init(string:)) else { return nil }
            let targetQuery = URLComponents(url: target, resolvingAgainstBaseURL: false).map(Self.query) ?? [:]
            guard let code = (query["code"] ?? targetQuery["code"]).flatMap(PairingCode.init) else { return nil }
            self.init(baseURL: target, code: code)
        case "http":
            guard let code = query["code"].flatMap(PairingCode.init) else { return nil }
            self.init(baseURL: url, code: code)
        default:
            return nil
        }
    }

    /// What the TV puts in its QR code. Opens in the Camera app as well as in the companion.
    var webURL: URL {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        components.path = "/"
        components.queryItems = [URLQueryItem(name: "code", value: code.display)]
        return components.url!
    }

    var deepLinkURL: URL {
        var unreserved = CharacterSet.alphanumerics
        unreserved.insert(charactersIn: "-._~")
        let target = baseURL.absoluteString.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
        return URL(string: "\(Self.deepLinkScheme)://\(Self.deepLinkHost)?url=\(target)&code=\(code.display)")!
    }

    func endpoint(_ path: String) -> URL {
        baseURL.appendingPathComponent(path)
    }

    private static func query(_ components: URLComponents) -> [String: String] {
        (components.queryItems ?? []).reduce(into: [:]) { result, item in
            result[item.name.lowercased()] = item.value
        }
    }

    /// X session cookies are only ever sent to the local network. Any app or web page can open a deep
    /// link, so a link naming a public host must never be able to receive someone's session.
    private static func trustedBaseURL(_ url: URL) -> URL? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "http",
              components.user == nil, components.password == nil,
              let host = components.host, isLocalHost(host) else { return nil }
        var cleaned = URLComponents()
        cleaned.scheme = "http"
        cleaned.host = host
        cleaned.port = components.port
        return cleaned.url
    }

    static func isLocalHost(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".local") { return true }
        if host.contains(":") {
            return host == "::1" || host.hasPrefix("fe80:") || host.hasPrefix("fc") || host.hasPrefix("fd")
        }

        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let octets = parts.compactMap { UInt8($0) }
        guard parts.count == 4, octets.count == 4 else { return false }
        switch (octets[0], octets[1]) {
        case (10, _), (127, _), (192, 168), (169, 254): return true
        case (172, 16...31): return true
        default: return false
        }
    }
}
