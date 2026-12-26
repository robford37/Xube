import XCTest
@testable import XTubeOpus

final class SignInTests: XCTestCase {
    private let token = "0123456789abcdef0123456789abcdef01234567"
    private let ct0 = "fedcba9876543210"

    // MARK: - Credentials

    func testParsesACookieHeader() {
        for input in [
            "guest_id=1; auth_token=\(token); ct0=\(ct0); lang=en",
            "Cookie: ct0=\(ct0); auth_token=\(token)",
            "auth_token: \(token)\nct0: \(ct0)"
        ] {
            let credentials = XCredentials(parsing: input)
            XCTAssertEqual(credentials?.authToken, token, input)
            XCTAssertEqual(credentials?.ct0, ct0, input)
        }
    }

    func testParsesCURL() {
        let command = """
        curl 'https://x.com/i/api/1.1/account/settings.json' \\
          -H 'authorization: Bearer AAAA' \\
          -b 'kdt=1; auth_token=\(token); twid=u%3D1; ct0=\(ct0)' \\
          -H 'x-csrf-token: \(ct0)'
        """
        XCTAssertEqual(XCredentials(parsing: command), XCredentials(authToken: token, ct0: ct0))
    }

    func testParsesCookieExportsAndABareToken() {
        let export = #"[{"name":"auth_token","value":"\#(token)","domain":".x.com"},{"name":"ct0","value":"\#(ct0)"}]"#
        XCTAssertEqual(XCredentials(parsing: export), XCredentials(authToken: token, ct0: ct0))
        XCTAssertEqual(XCredentials(parsing: "  \(token)\n"), XCredentials(authToken: token))
    }

    func testRejectsWhatIsNotASession() {
        for input in ["", "hello", "ct0=\(ct0)", "auth_token=short", "https://x.com"] {
            XCTAssertNil(XCredentials(parsing: input), input)
        }
        XCTAssertNil(XCredentials(authToken: "\(token)\r\nX-Injected: 1"))
    }

    // MARK: - Verification

    func testVerifierFetchesAMissingCSRFTokenAndReadsTheProfile() async throws {
        let verifier = XSessionVerifier(session: StubURLProtocol.session { request in
            guard request.value(forHTTPHeaderField: "x-csrf-token") == "issued" else {
                return .init(status: 403, headers: ["Set-Cookie": "ct0=issued; Domain=.x.com; Path=/"])
            }
            return .init(body: Fixtures.data([
                "id_str": "15225687", "screen_name": "ElectricRob", "name": "Rob",
                "profile_image_url_https": "https://pbs.twimg.com/profile_images/1/a_normal.jpg", "friends_count": 512
            ]))
        })
        let account = try await verifier.verify(try XCTUnwrap(XCredentials(authToken: token)))
        XCTAssertEqual(account.handle, "ElectricRob")
        XCTAssertEqual(account.displayName, "Rob")
        XCTAssertEqual(account.ct0, "issued")
        XCTAssertEqual(account.followingCount, 512)
        XCTAssertEqual(account.avatarURL?.lastPathComponent, "a_400x400.jpg")
    }

    func testVerifierParsesViewerQueryGraphQL() async throws {
        let verifier = XSessionVerifier(session: StubURLProtocol.session { request in
            XCTAssertTrue(request.url?.path.contains("/viewerQuery") == true)
            return .init(body: Fixtures.data([
                "data": [
                    "viewer": [
                        "user_results": [
                            "result": [
                                "__typename": "User",
                                "rest_id": "15225687",
                                "core": ["screen_name": "ElectricRob", "name": "Rob Ford"],
                                "avatar": ["image_url": "https://pbs.twimg.com/profile_images/1/rob_normal.jpg"],
                                "verification": ["is_blue_verified": true],
                                "relationship_counts": ["following": 2072, "followers": 950]
                            ]
                        ]
                    ]
                ]
            ]))
        })
        let account = try await verifier.verify(try XCTUnwrap(XCredentials(authToken: token, ct0: ct0)))
        XCTAssertEqual(account.userID, "15225687")
        XCTAssertEqual(account.handle, "ElectricRob")
        XCTAssertEqual(account.displayName, "Rob Ford")
        XCTAssertTrue(account.isVerified)
        XCTAssertEqual(account.followingCount, 2072)
        XCTAssertEqual(account.followerCount, 950)
        XCTAssertEqual(account.avatarURL?.lastPathComponent, "rob_400x400.jpg")
    }

    func testVerifierFallsBackToMultiListWhenViewerQueryFails() async throws {
        let verifier = XSessionVerifier(session: StubURLProtocol.session { request in
            if request.url?.path.contains("/viewerQuery") == true {
                return .init(status: 404)
            }
            XCTAssertTrue(request.url?.path.hasSuffix("/1.1/account/multi/list.json") == true)
            return .init(body: Fixtures.data([
                "users": [[
                    "user_id": "15225687",
                    "screen_name": "ElectricRob",
                    "name": "Rob Ford",
                    "avatar_image_url": "https://pbs.twimg.com/profile_images/1/rob_normal.jpg"
                ]]
            ]))
        })
        let account = try await verifier.verify(try XCTUnwrap(XCredentials(authToken: token, ct0: ct0)))
        XCTAssertEqual(account.userID, "15225687")
        XCTAssertEqual(account.handle, "ElectricRob")
        XCTAssertEqual(account.displayName, "Rob Ford")
        XCTAssertEqual(account.avatarURL?.lastPathComponent, "rob_400x400.jpg")
    }

    func testVerifierTellsRejectedFromUnreachable() async throws {
        let credentials = try XCTUnwrap(XCredentials(authToken: token, ct0: ct0))
        for (status, expected) in [(401, XSessionError.rejected), (503, .unreachable("X returned HTTP 503."))] {
            do {
                _ = try await XSessionVerifier(session: StubURLProtocol.session { _ in .init(status: status) }).verify(credentials)
                XCTFail("Expected an error")
            } catch {
                XCTAssertEqual(error as? XSessionError, expected)
            }
        }
    }

    // MARK: - Pairing requests

    private func router() throws -> PairingRouter {
        PairingRouter(
            link: try XCTUnwrap(PairingLink(string: "http://192.168.1.20:51234/?code=ABC-234")), deviceName: "Rob’s <TV>"
        )
    }

    private func request(_ text: String) throws -> HTTPMessage {
        guard case .complete(let message) = HTTPMessage.parse(Data(text.utf8)) else {
            throw XCTSkip("Incomplete request in test")
        }
        return message
    }

    private func connect(_ json: String, contentType: String = "application/json") throws -> PairingRouter.Decision {
        try router().decide(try request("POST /api/connect HTTP/1.1\r\nContent-Type: \(contentType)\r\nContent-Length: \(json.utf8.count)\r\n\r\n\(json)"))
    }

    func testPing() throws {
        guard case .reply(let reply) = try router().decide(try request("GET /api/ping HTTP/1.1\r\nHost: tv\r\n\r\n")) else { return XCTFail("Expected a reply") }
        let json = JSON(data: reply.body)
        XCTAssertEqual(json["ok"].bool, true)
        XCTAssertEqual(json["app"].string, "XTubeOpus")
        XCTAssertEqual(json["deviceName"].string, "Rob’s <TV>")
        XCTAssertEqual(json["requiresCode"].bool, true)
    }

    func testConnectAcceptsEverySpellingOfTheCodeAndToken() throws {
        let expected = PairingRouter.Decision.verify(try XCTUnwrap(XCredentials(authToken: token, ct0: ct0)))
        for body in [
            #"{"code":"ABC-234","authToken":"\#(token)","ct0":"\#(ct0)"}"#,
            #"{"code":"abc234","auth_token":"\#(token)","ct0":"\#(ct0)"}"#,
            #"{"code":" aBc 234 ","rawInput":"auth_token=\#(token); ct0=\#(ct0)"}"#
        ] {
            XCTAssertEqual(try connect(body), expected, body)
        }
        XCTAssertEqual(
            try connect("code=abc-234&rawInput=auth_token%3D\(token)%3B+ct0%3D\(ct0)", contentType: "application/x-www-form-urlencoded"), expected
        )
        XCTAssertEqual(
            try connect(#"{"code":"ABC234","authToken":"\#(token)"}"#), .verify(try XCTUnwrap(XCredentials(authToken: token)))
        )
    }

    func testConnectRefusesAWrongCodeBeforeLookingAtTheSession() throws {
        XCTAssertEqual(try connect(#"{"code":"ZZZ-999","authToken":"\#(token)"}"#), .wrongCode)
        XCTAssertEqual(try connect(#"{"authToken":"\#(token)"}"#), .wrongCode)
        guard case .reply(let reply) = try connect(#"{"code":"ABC-234"}"#) else { return XCTFail("Expected a reply") }
        XCTAssertEqual(reply.status, 400)
    }

    func testWebPageOffersTheAppAndEscapesNames() throws {
        guard case .reply(let reply) = try router().decide(try request("GET /?code=abc-234 HTTP/1.1\r\n\r\n")) else { return XCTFail("Expected a reply") }
        let page = String(decoding: reply.body, as: UTF8.self)
        XCTAssertTrue(page.contains("xtubeopus://pair?url=http%3A%2F%2F192.168.1.20%3A51234&amp;code=ABC-234"))
        XCTAssertTrue(page.contains("Rob’s &lt;TV&gt;"))
        XCTAssertFalse(page.contains("<TV>"))
    }

    func testWebPageNeverRevealsTheCode() throws {
        for query in ["", "?code=ZZZ-999", "?code=%3Cscript%3E"] {
            guard case .reply(let reply) = try router().decide(try request("GET /\(query) HTTP/1.1\r\n\r\n")) else { return XCTFail("Expected a reply") }
            let page = String(decoding: reply.body, as: UTF8.self)
            XCTAssertFalse(page.contains("ABC-234"), query)
            XCTAssertFalse(page.contains("%3Cscript"), query)
        }
    }

    func testPairingCodesAreWellFormed() {
        let codes = (0..<500).map { _ in PairingCode.random() }
        for code in codes {
            XCTAssertNotNil(code.display.range(of: "^[A-Z2-9]{3}-[A-Z2-9]{3}$", options: .regularExpression))
        }
        XCTAssertGreaterThan(Set(codes).count, 490)
    }

    // MARK: - HTTP

    func testHTTPMessagesMayArriveInPieces() {
        let whole = Data("POST /api/connect HTTP/1.1\r\nContent-Length: 5\r\n\r\nhello".utf8)
        for count in 0..<whole.count { XCTAssertEqual(HTTPMessage.parse(whole.prefix(count)), .incomplete) }
        guard case .complete(let message) = HTTPMessage.parse(whole) else { return XCTFail("Expected a message") }
        XCTAssertEqual(message.method, "POST")
        XCTAssertEqual(message.path, "/api/connect")
        XCTAssertEqual(message.body, Data("hello".utf8))
    }

    func testOversizedAndMalformedMessagesAreRefused() {
        XCTAssertEqual(HTTPMessage.parse(Data("POST / HTTP/1.1\r\nContent-Length: 99999999\r\n\r\n".utf8)), .invalid)
        XCTAssertEqual(HTTPMessage.parse(Data("POST / HTTP/1.1\r\nContent-Length: -1\r\n\r\n".utf8)), .invalid)
        XCTAssertEqual(HTTPMessage.parse(Data(repeating: 65, count: HTTPMessage.maximumHeaderSize + 1)), .invalid)
        XCTAssertEqual(HTTPMessage.parse(Data("GET /".utf8), atEndOfStream: true), .invalid)
    }
}
