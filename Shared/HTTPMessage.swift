import Foundation

/// The small part of HTTP/1.1 that pairing needs: one request, one reply, then close.
struct HTTPMessage: Equatable, Sendable {
    static let maximumHeaderSize = 16 * 1024
    static let maximumBodySize = 64 * 1024

    enum ParseResult: Equatable, Sendable {
        case incomplete
        case complete(HTTPMessage)
        case invalid
    }

    /// `GET /path HTTP/1.1` for requests, `HTTP/1.1 200 OK` for replies.
    let startLine: String
    /// Keys are lowercased.
    let headers: [String: String]
    let body: Data

    /// - Parameter atEndOfStream: The peer has closed, so a reply without `Content-Length` is whole.
    static func parse(_ data: Data, atEndOfStream: Bool = false) -> ParseResult {
        guard let separator = data.range(of: Data("\r\n\r\n".utf8)) else {
            return data.count > maximumHeaderSize || atEndOfStream ? .invalid : .incomplete
        }
        var lines = String(decoding: data[data.startIndex..<separator.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let startLine = lines.removeFirst()
        guard startLine.split(separator: " ").count >= 2 else { return .invalid }

        let headers = lines.reduce(into: [String: String]()) { result, line in
            guard let colon = line.firstIndex(of: ":") else { return }
            result[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }

        let body = data[separator.upperBound...]
        if let declared = headers["content-length"] {
            guard let length = Int(declared), (0...maximumBodySize).contains(length) else { return .invalid }
            guard body.count >= length else { return atEndOfStream ? .invalid : .incomplete }
            return .complete(HTTPMessage(startLine: startLine, headers: headers, body: Data(body.prefix(length))))
        }
        if startLine.hasPrefix("HTTP/") && !atEndOfStream {
            return body.count > maximumBodySize ? .invalid : .incomplete
        }
        return .complete(HTTPMessage(startLine: startLine, headers: headers, body: Data(body)))
    }

    // MARK: - Requests

    var method: String { startLine.split(separator: " ").first.map { $0.uppercased() } ?? "" }

    private var target: URLComponents? {
        let parts = startLine.split(separator: " ")
        return parts.count >= 2 ? URLComponents(string: String(parts[1])) : nil
    }

    var path: String { target?.path ?? "/" }

    var query: [String: String] {
        (target?.queryItems ?? []).reduce(into: [:]) { $0[$1.name] = $1.value }
    }

    /// Fields from a JSON object or an HTML form.
    var fields: [String: String] {
        if headers["content-type"]?.contains("application/x-www-form-urlencoded") == true {
            var components = URLComponents()
            components.percentEncodedQuery = String(decoding: body, as: UTF8.self).replacingOccurrences(of: "+", with: "%20")
            return (components.queryItems ?? []).reduce(into: [:]) { $0[$1.name] = $1.value }
        }
        return JSON(data: body).object.compactMapValues(\.string)
    }

    static func postRequest(path: String, host: String, json: Data) -> Data {
        var data = Data("""
        POST /\(path) HTTP/1.1\r
        Host: \(host)\r
        Content-Type: application/json\r
        Content-Length: \(json.count)\r
        Connection: close\r
        \r

        """.utf8)
        data.append(json)
        return data
    }

    // MARK: - Replies

    var status: Int? {
        let parts = startLine.split(separator: " ")
        return startLine.hasPrefix("HTTP/") && parts.count >= 2 ? Int(parts[1]) : nil
    }
}

struct HTTPReply: Equatable, Sendable {
    var status = 200
    var contentType: String
    var body: Data

    static func json<Value: Encodable>(_ value: Value, status: Int = 200) -> HTTPReply {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return HTTPReply(status: status, contentType: "application/json; charset=utf-8", body: (try? encoder.encode(value)) ?? Data())
    }

    static func html(_ page: String) -> HTTPReply {
        HTTPReply(contentType: "text/html; charset=utf-8", body: Data(page.utf8))
    }

    var serialized: Data {
        let reason = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 502: "Bad Gateway"][status] ?? "Error"
        var data = Data("""
        HTTP/1.1 \(status) \(reason)\r
        Content-Type: \(contentType)\r
        Content-Length: \(body.count)\r
        Cache-Control: no-store\r
        X-Content-Type-Options: nosniff\r
        X-Frame-Options: DENY\r
        Referrer-Policy: no-referrer\r
        Connection: close\r
        \r

        """.utf8)
        data.append(body)
        return data
    }
}
