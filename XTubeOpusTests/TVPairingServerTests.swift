import XCTest
@testable import XTubeOpus

/// Talks to a real listener over the loopback interface. Only the check with X is replaced.
final class TVPairingServerTests: XCTestCase {
    private let token = "0123456789abcdef0123456789abcdef01234567"
    private let code = PairingCode("ABC-234")!

    private func startServer() async throws -> (server: TVPairingServer, baseURL: URL, events: AsyncStream<TVPairingServer.Event>) {
        let (events, continuation) = AsyncStream.makeStream(of: TVPairingServer.Event.self)
        let server = TVPairingServer(
            verify: { credentials in
                guard credentials.authToken.hasPrefix("0") else { throw XSessionError.rejected }
                return XAccount(
                    authToken: credentials.authToken, ct0: credentials.ct0 ?? "issued", userID: "1", handle: "ElectricRob",
                    displayName: "Rob", isVerified: true, signedInAt: Date()
                )
            },
            onEvent: { continuation.yield($0) }
        )
        server.start(serviceName: "XTube Tests")
        addTeardownBlock { server.stop() }

        for await event in events {
            if case .ready(let port) = event {
                let baseURL = URL(string: "http://127.0.0.1:\(port)")!
                server.setRouter(PairingRouter(link: try XCTUnwrap(PairingLink(baseURL: baseURL, code: code)), deviceName: "Test TV"))
                return (server, baseURL, events)
            }
            if case .failed(let message) = event { throw XCTSkip("No listener here: \(message)") }
        }
        throw XCTSkip("The listener never started")
    }

    private func connect(_ baseURL: URL, code: String, authToken: String) async throws -> (status: Int?, response: PairingResponse) {
        var request = URLRequest(url: baseURL.appendingPathComponent(PairingService.connectPath))
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(PairingRequest(code: code, authToken: authToken))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await URLSession.shared.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode, try JSONDecoder().decode(PairingResponse.self, from: data))
    }

    func testPairsAPhone() async throws {
        let (_, baseURL, events) = try await startServer()

        let (ping, _) = try await URLSession.shared.data(from: baseURL.appendingPathComponent(PairingService.pingPath))
        XCTAssertEqual(try JSONDecoder().decode(PairingPing.self, from: ping).deviceName, "Test TV")

        let reply = try await connect(baseURL, code: "abc234", authToken: token)
        XCTAssertEqual(reply.status, 200)
        XCTAssertEqual(reply.response.handle, "ElectricRob")

        for await event in events {
            guard case .paired(let account) = event else { continue }
            XCTAssertEqual(account.handle, "ElectricRob")
            break
        }
    }

    func testRefusesAWrongCodeAndARejectedSession() async throws {
        let (_, baseURL, _) = try await startServer()
        let wrongCode = try await connect(baseURL, code: "ZZZ-999", authToken: token)
        XCTAssertEqual(wrongCode.status, 403)
        let rejected = try await connect(baseURL, code: code.display, authToken: String(token.reversed()))
        XCTAssertEqual(rejected.status, 401)
        XCTAssertFalse(rejected.response.ok)
    }

    func testStopsAnsweringAfterTooManyWrongCodes() async throws {
        let (_, baseURL, events) = try await startServer()
        for _ in 0..<8 { _ = try await connect(baseURL, code: "ZZZ-999", authToken: token) }
        for await event in events {
            if case .tooManyAttempts = event { break }
        }
        do {
            _ = try await connect(baseURL, code: code.display, authToken: token)
            XCTFail("The old code must stop working")
        } catch {}
    }

    func testPicksTheAddressAPhoneCanReach() {
        XCTAssertEqual(LocalNetwork.best(of: [("utun3", "10.8.0.2"), ("en1", "192.168.1.21"), ("en0", "169.254.3.3")]), "192.168.1.21")
        XCTAssertEqual(LocalNetwork.best(of: [("en1", "192.168.1.21"), ("en0", "10.0.0.5")]), "10.0.0.5")
        XCTAssertEqual(LocalNetwork.best(of: [("en0", "169.254.3.3")]), "169.254.3.3")
        XCTAssertNil(LocalNetwork.best(of: [("en0", "8.8.8.8")]))
        XCTAssertNil(LocalNetwork.best(of: []))
    }
}
