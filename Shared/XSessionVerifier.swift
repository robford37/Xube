import Foundation

enum XSessionError: LocalizedError, Equatable {
    case rejected
    case missingCSRFToken
    case unreachable(String)

    var errorDescription: String? {
        switch self {
        case .rejected:
            "X didn’t accept that session. Sign in to X again and retry."
        case .missingCSRFToken:
            "X didn’t return a ct0 token. Paste ct0 along with auth_token, or use a full Cookie header."
        case .unreachable(let detail):
            "Couldn’t reach X to verify the account. \(detail)"
        }
    }
}

/// Confirms with X that a pair of cookies is a live session, and finds out whose it is.
struct XSessionVerifier: Sendable {
    private let session: URLSession

    init(session: URLSession = XWeb.makeSession()) {
        self.session = session
    }

    func verify(_ credentials: XCredentials) async throws -> XAccount {
        var ct0 = try await csrfToken(for: credentials)
        var lastReply = try await getWithRotation(.viewer, authToken: credentials.authToken, ct0: &ct0)

        if lastReply.status == 200,
           let account = Self.account(from: lastReply.data, authToken: credentials.authToken, ct0: ct0) {
            return account
        }
        if [401, 403].contains(lastReply.status) {
            throw XSessionError.rejected
        }

        // Fall back to X's live multi-account list endpoint if viewerQuery is unavailable or unrecognized.
        lastReply = try await getWithRotation(.multiList, authToken: credentials.authToken, ct0: &ct0)

        switch lastReply.status {
        case 200:
            guard let account = Self.account(from: lastReply.data, authToken: credentials.authToken, ct0: ct0) else {
                throw XSessionError.unreachable("The reply was not recognized.")
            }
            return account
        case 401, 403:
            throw XSessionError.rejected
        default:
            throw XSessionError.unreachable("X returned HTTP \(lastReply.status).")
        }
    }

    static func account(from data: Data, authToken: String, ct0: String, now: Date = Date()) -> XAccount? {
        let json = JSON(data: data)

        // 1. Relay viewerQuery GraphQL response: data.viewer.user_results.result
        let viewerNode = JSON.first(
            json["data"]["viewer"]["user_results"]["result"],
            json["data"]["viewer_v2"]["user_results"]["result"]
        )
        if let account = account(fromGraphQLUser: viewerNode, authToken: authToken, ct0: ct0, now: now) {
            return account
        }

        // 2. 1.1/account/multi/list.json response: { "users": [ { "user_id", "screen_name", "name", "avatar_image_url" } ] }
        if let firstUser = json["users"].array.first,
           let handle = firstUser["screen_name"].string, !handle.isEmpty {
            return XAccount(
                authToken: authToken,
                ct0: ct0,
                userID: JSON.first(firstUser["user_id"], firstUser["id_str"], firstUser["id"]).string ?? "",
                handle: handle,
                displayName: firstUser["name"].string ?? handle,
                avatarURL: XWeb.largeAvatarURL(
                    JSON.first(firstUser["avatar_image_url"], firstUser["profile_image_url_https"]).string
                ),
                isVerified: firstUser["verified"].bool ?? false,
                followingCount: firstUser["friends_count"].int,
                followerCount: firstUser["followers_count"].int,
                signedInAt: now
            )
        }

        // 3. Flat account object (legacy verify_credentials / settings shape)
        guard let handle = json["screen_name"].string, !handle.isEmpty else { return nil }
        return XAccount(
            authToken: authToken,
            ct0: ct0,
            userID: json["id_str"].string ?? json["id"].string ?? "",
            handle: handle,
            displayName: json["name"].string ?? handle,
            avatarURL: XWeb.largeAvatarURL(json["profile_image_url_https"].string),
            isVerified: json["verified"].bool ?? false,
            followingCount: json["friends_count"].int,
            followerCount: json["followers_count"].int,
            signedInAt: now
        )
    }

    private static func account(fromGraphQLUser user: JSON, authToken: String, ct0: String, now: Date) -> XAccount? {
        let core = user["core"], legacy = user["legacy"]
        guard let handle = JSON.first(core["screen_name"], legacy["screen_name"]).string, !handle.isEmpty else {
            return nil
        }
        return XAccount(
            authToken: authToken,
            ct0: ct0,
            userID: JSON.first(user["rest_id"], user["id_str"]).string ?? "",
            handle: handle,
            displayName: JSON.first(core["name"], legacy["name"]).string ?? handle,
            avatarURL: XWeb.largeAvatarURL(
                JSON.first(user["avatar"]["image_url"], legacy["profile_image_url_https"]).string
            ),
            isVerified: JSON.first(
                user["verification"]["is_blue_verified"], user["is_blue_verified"], legacy["verified"]
            ).bool ?? false,
            followingCount: JSON.first(user["relationship_counts"]["following"], legacy["friends_count"]).int,
            followerCount: JSON.first(user["relationship_counts"]["followers"], legacy["followers_count"]).int,
            signedInAt: now
        )
    }

    // MARK: - Requests

    private enum Endpoint: String {
        /// X's live Relay web client viewer query (verified December 2026).
        case viewer = "https://x.com/i/api/graphql/sUuqkmiut_Gy0VhiipdyZw/viewerQuery?variables=%7B%22__relay_internal__pv__xclientsfeaturesappviewerisloggedinrelayprovider%22%3Atrue%7D&features=%7B%7D"
        /// X's live multi-account list endpoint (verified December 2026).
        case multiList = "https://x.com/i/api/1.1/account/multi/list.json"
    }

    private struct Reply {
        let status: Int
        let data: Data
        let rotatedCT0: String?
    }

    private func getWithRotation(_ endpoint: Endpoint, authToken: String, ct0: inout String) async throws -> Reply {
        var reply = try await get(endpoint, authToken: authToken, ct0: ct0)
        // X rotates ct0; a rejected request carries the replacement in Set-Cookie.
        if [401, 403].contains(reply.status), let rotated = reply.rotatedCT0, rotated != ct0 {
            ct0 = rotated
            reply = try await get(endpoint, authToken: authToken, ct0: ct0)
        }
        return reply
    }

    private func get(_ endpoint: Endpoint, authToken: String, ct0: String) async throws -> Reply {
        try await send(XWeb.signedInRequest(url: URL(string: endpoint.rawValue)!, authToken: authToken, ct0: ct0))
    }

    private func csrfToken(for credentials: XCredentials) async throws -> String {
        if let ct0 = credentials.ct0 { return ct0 }

        for address in [Endpoint.multiList.rawValue, "https://x.com/home"] {
            var request = URLRequest(url: URL(string: address)!)
            request.setValue("Bearer \(XWeb.publicBearer)", forHTTPHeaderField: "Authorization")
            request.setValue("auth_token=\(credentials.authToken)", forHTTPHeaderField: "Cookie")
            request.setValue(XWeb.desktopUserAgent, forHTTPHeaderField: "User-Agent")
            if let issued = try await send(request).rotatedCT0 { return issued }
        }
        throw XSessionError.missingCSRFToken
    }

    private func send(_ request: URLRequest) async throws -> Reply {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw XSessionError.unreachable(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw XSessionError.unreachable("The reply was not recognized.")
        }
        return Reply(status: http.statusCode, data: data, rotatedCT0: XWeb.issuedCSRFToken(in: http))
    }
}
