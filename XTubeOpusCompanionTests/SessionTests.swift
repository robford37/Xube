import XCTest
@testable import XTubeOpusCompanion

final class SessionTests: XCTestCase {
    private let token = "0123456789abcdef0123456789abcdef01234567"
    private let now = Date(timeIntervalSince1970: 1_798_000_000)

    private func cookie(_ name: String, _ value: String, domain: String = ".x.com", expiresIn: TimeInterval? = 3600) -> HTTPCookie {
        var properties: [HTTPCookiePropertyKey: Any] = [.name: name, .value: value, .domain: domain, .path: "/"]
        if let expiresIn { properties[.expires] = now.addingTimeInterval(expiresIn) }
        return HTTPCookie(properties: properties)!
    }

    // MARK: - Cookies

    func testFindsTheSessionAmongOtherCookies() {
        let credentials = SessionCookieExtractor.credentials(from: [
            cookie("guest_id", "v1"), cookie("auth_token", token), cookie("lang", "en"), cookie("ct0", "csrf")
        ], now: now)
        XCTAssertEqual(credentials, XCredentials(authToken: token, ct0: "csrf"))
    }

    func testWaitsForBothCookies() {
        XCTAssertNil(SessionCookieExtractor.credentials(from: [], now: now))
        XCTAssertNil(SessionCookieExtractor.credentials(from: [cookie("auth_token", token)], now: now))
        XCTAssertNil(SessionCookieExtractor.credentials(from: [cookie("ct0", "csrf")], now: now))
    }

    func testPrefersXOverStaleTwitterCookies() {
        let stale = String(token.reversed())
        let credentials = SessionCookieExtractor.credentials(from: [
            cookie("auth_token", token), cookie("ct0", "new"),
            cookie("auth_token", stale, domain: ".twitter.com"), cookie("ct0", "old", domain: ".twitter.com")
        ], now: now)
        XCTAssertEqual(credentials, XCredentials(authToken: token, ct0: "new"))
    }

    func testIgnoresOtherSitesAndExpiredCookies() {
        for domain in [".notx.com", "x.com.evil.com", ".google.com"] {
            XCTAssertNil(SessionCookieExtractor.credentials(
                from: [cookie("auth_token", token, domain: domain), cookie("ct0", "csrf", domain: domain)], now: now
            ), domain)
        }
        XCTAssertNil(SessionCookieExtractor.credentials(
            from: [cookie("auth_token", token, expiresIn: -60), cookie("ct0", "csrf")], now: now
        ))
    }

    // MARK: - The TV's answer

    func testReadsTheTVsAnswer() throws {
        XCTAssertEqual(try AppleTVConnector.handle(from: Data(#"{"ok":true,"handle":"ElectricRob","displayName":"Rob"}"#.utf8)), "ElectricRob")
        XCTAssertThrowsError(try AppleTVConnector.handle(from: Data(#"{"ok":false,"message":"Wrong code."}"#.utf8))) {
            XCTAssertEqual($0 as? AppleTVConnector.Failure, .refused("Wrong code."))
        }
        XCTAssertThrowsError(try AppleTVConnector.handle(from: Data("<html>".utf8))) {
            XCTAssertEqual($0 as? AppleTVConnector.Failure, .notAnAppleTV)
        }
    }

    func testTheRequestSentToTheTVIsWellFormed() throws {
        let body = try JSONEncoder().encode(PairingRequest(code: "ABC234", authToken: token, ct0: "csrf"))
        guard case .complete(let message) = HTTPMessage.parse(HTTPMessage.postRequest(path: PairingService.connectPath, host: "xtube.local", json: body)) else {
            return XCTFail("Expected a complete request")
        }
        XCTAssertEqual(message.path, "/api/connect")
        let request = PairingRequest(fields: message.fields)
        XCTAssertEqual(request.code, "ABC234")
        XCTAssertEqual(request.credentials, XCredentials(authToken: token, ct0: "csrf"))
    }

    func testRepliesWithoutALengthEndWhenTheConnectionCloses() {
        let reply = Data("HTTP/1.1 200 OK\r\n\r\n{}".utf8)
        XCTAssertEqual(HTTPMessage.parse(reply), .incomplete)
        guard case .complete(let message) = HTTPMessage.parse(reply, atEndOfStream: true) else { return XCTFail("Expected a reply") }
        XCTAssertEqual(message.status, 200)
        XCTAssertEqual(message.body, Data("{}".utf8))
    }
}
