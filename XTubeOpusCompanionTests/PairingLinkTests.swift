import XCTest
@testable import XTubeOpusCompanion

final class PairingLinkTests: XCTestCase {
    // MARK: - QR code address

    func testParsesTheAddressInTheQRCode() throws {
        let link = try XCTUnwrap(PairingLink(string: "http://192.168.1.20:51234/?code=ABC-234"))
        XCTAssertEqual(link.baseURL.absoluteString, "http://192.168.1.20:51234")
        XCTAssertEqual(link.code.display, "ABC-234")
        XCTAssertEqual(link.endpoint(PairingService.connectPath).absoluteString, "http://192.168.1.20:51234/api/connect")
        XCTAssertEqual(link.endpoint(PairingService.pingPath).absoluteString, "http://192.168.1.20:51234/api/ping")
    }

    func testToleratesWhitespaceCaseAndAMissingDash() {
        XCTAssertEqual(PairingLink(string: "  HTTP://10.0.0.7:8080/?code=abc234\n")?.code.rawValue, "ABC234")
        XCTAssertNotNil(PairingLink(string: "http://apple-tv.local:8080?code=ABC234"))
    }

    func testIgnoresOtherQRCodes() {
        for text in [
            "", "hello", "https://x.com", "WIFI:S:Home;T:WPA;P:secret;;",
            "http://192.168.1.20:51234/", "http://192.168.1.20:51234/?code=ABC", "ftp://192.168.1.20/?code=ABC234"
        ] {
            XCTAssertNil(PairingLink(string: text), text)
        }
    }

    func testNeverTrustsAHostOutsideTheLocalNetwork() {
        for host in ["evil.com", "8.8.8.8", "172.32.0.1", "192.169.0.1", "192.168.1.20.evil.com", "192.168.1.20@evil.com", "10.0.0"] {
            XCTAssertNil(PairingLink(string: "http://\(host)/?code=ABC234"), host)
            XCTAssertNil(PairingLink(string: "xtubeopus://pair?url=http%3A%2F%2F\(host)&code=ABC234"), host)
        }
        for host in ["10.1.2.3", "172.16.0.1", "172.31.255.1", "192.168.0.9", "169.254.10.1", "127.0.0.1", "localhost"] {
            XCTAssertNotNil(PairingLink(string: "http://\(host):5000/?code=ABC234"), host)
        }
    }

    // MARK: - Deep link

    func testParsesTheDeepLink() throws {
        let url = try XCTUnwrap(URL(string: "xtubeopus://pair?url=http%3A%2F%2F192.168.1.20%3A51234&code=ABC-234"))
        XCTAssertEqual(PairingLink(url: url), PairingLink(string: "http://192.168.1.20:51234/?code=ABC-234"))
    }

    func testDeepLinkMayCarryTheCodeInsideItsAddress() {
        let link = PairingLink(string: "xtubeopus://pair?url=http%3A%2F%2F192.168.1.20%3A51234%2F%3Fcode%3DABC-234")
        XCTAssertEqual(link?.code.rawValue, "ABC234")
        XCTAssertEqual(link?.baseURL.absoluteString, "http://192.168.1.20:51234")
    }

    func testRejectsIncompleteDeepLinks() {
        for text in [
            "xtubeopus://pair", "xtubeopus://pair?code=ABC-234", "xtubeopus://pair?url=http%3A%2F%2F192.168.1.20",
            "xtubeopus://other?url=http%3A%2F%2F192.168.1.20&code=ABC-234", "xtubeopus://pair?url=https%3A%2F%2F192.168.1.20&code=ABC-234"
        ] {
            XCTAssertNil(PairingLink(string: text), text)
        }
    }

    func testBothFormsSurviveARoundTrip() throws {
        let link = try XCTUnwrap(PairingLink(string: "http://192.168.1.20:51234/?code=ABC-234"))
        XCTAssertEqual(link.webURL.absoluteString, "http://192.168.1.20:51234/?code=ABC-234")
        XCTAssertEqual(PairingLink(url: link.webURL), link)
        XCTAssertEqual(PairingLink(url: link.deepLinkURL), link)
    }

    // MARK: - Pairing code

    func testNormalizesCodes() {
        for input in ["ABC-234", "abc234", " a b c - 2 3 4 ", "abc–234"] {
            XCTAssertEqual(PairingCode.normalize(input), "ABC234", input)
            XCTAssertEqual(PairingCode(input)?.display, "ABC-234", input)
        }
        for input in ["", "ABC", "ABC-2345", "------"] { XCTAssertNil(PairingCode(input), input) }
    }

    func testFormatsACodeWhileItIsTyped() {
        XCTAssertEqual(PairingCode.format("ab"), "AB")
        XCTAssertEqual(PairingCode.format("abc"), "ABC")
        XCTAssertEqual(PairingCode.format("abc2"), "ABC-2")
        XCTAssertEqual(PairingCode.format("abc-234567"), "ABC-234")
    }

    func testCodeMatchingIgnoresCaseAndDashes() throws {
        let code = try XCTUnwrap(PairingCode("ABC-234"))
        XCTAssertTrue(code.matches("abc234"))
        XCTAssertTrue(code.matches("ABC-234"))
        XCTAssertFalse(code.matches("ABC-235"))
        XCTAssertFalse(code.matches(""))
    }
}
