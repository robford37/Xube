import Foundation
import Network

/// Hands the X session to an Apple TV.
///
/// A scanned QR code gives a URL, so that goes through `URLSession`. A TV found over Bonjour is only a
/// service name; `NWConnection` can resolve one, so the same request is written to it by hand.
struct AppleTVConnector: Sendable {
    enum Target: Sendable {
        case link(PairingLink)
        case bonjour(NWEndpoint)
    }

    struct Result: Sendable {
        let handle: String
        let deviceName: String?
    }

    enum Failure: LocalizedError, Equatable {
        case unreachable
        case notAnAppleTV
        case refused(String)

        var errorDescription: String? {
            switch self {
            case .unreachable:
                "Couldn’t reach the Apple TV. Check that both devices are on the same Wi-Fi, and that Xube is allowed under Settings › Privacy & Security › Local Network."
            case .notAnAppleTV:
                "That address isn’t an Apple TV running Xube."
            case .refused(let message):
                message
            }
        }
    }

    /// The TV checks the session with X before it answers.
    private static let replyTimeout: TimeInterval = 45

    func signIn(_ account: XAccount, on target: Target, code: PairingCode) async throws -> Result {
        let request = PairingRequest(code: code.rawValue, authToken: account.authToken, ct0: account.ct0)
        let body = try JSONEncoder().encode(request)

        switch target {
        case .link(let link):
            let ping = try await self.ping(link)
            let reply = try await post(body, to: link.endpoint(PairingService.connectPath))
            return Result(handle: try Self.handle(from: reply), deviceName: ping.deviceName)
        case .bonjour(let endpoint):
            let message = HTTPMessage.postRequest(path: PairingService.connectPath, host: "xtube.local", json: body)
            let reply = try await RawHTTPExchange(endpoint: endpoint, request: message).run(timeout: Self.replyTimeout)
            return Result(handle: try Self.handle(from: reply), deviceName: nil)
        }
    }

    static func handle(from reply: Data) throws -> String {
        guard let response = try? JSONDecoder().decode(PairingResponse.self, from: reply) else { throw Failure.notAnAppleTV }
        guard response.ok, let handle = response.handle else {
            throw Failure.refused(response.message ?? "The Apple TV didn’t accept the sign-in.")
        }
        return handle
    }

    /// Makes sure XTube is really at this address before any credentials are sent there. The first attempts can
    /// fail while iOS is still showing its Local Network prompt, so this keeps trying for a little while.
    private func ping(_ link: PairingLink) async throws -> PairingPing {
        var request = URLRequest(url: link.endpoint(PairingService.pingPath))
        request.timeoutInterval = 4
        for _ in 0..<10 {
            if let (data, _) = try? await URLSession.shared.data(for: request) {
                guard let ping = try? JSONDecoder().decode(PairingPing.self, from: data),
                      ping.app == PairingService.appIdentifier else { throw Failure.notAnAppleTV }
                return ping
            }
            try await Task.sleep(for: .seconds(1))
        }
        throw Failure.unreachable
    }

    private func post(_ body: Data, to url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = Self.replyTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            return try await URLSession.shared.data(for: request).0
        } catch {
            throw Failure.unreachable
        }
    }
}

/// One HTTP request and reply over an `NWConnection`.
///
/// The connection's callbacks, the timeout, and task cancellation can all try to finish the exchange.
/// `lock` makes sure that only the first one does.
private final class RawHTTPExchange: @unchecked Sendable {
    private let connection: NWConnection
    private let request: Data
    private let queue = DispatchQueue(label: "com.electricrob.XTubeOpusCompanion.exchange")

    private let lock = NSLock()
    private var continuation: CheckedContinuation<Data, Error>?
    private var isFinished = false

    init(endpoint: NWEndpoint, request: Data) {
        connection = NWConnection(to: endpoint, using: .tcp)
        self.request = request
    }

    func run(timeout: TimeInterval) async throws -> Data {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard begin(continuation) else { return }
                connection.stateUpdateHandler = { [weak self] state in
                    switch state {
                    case .ready: self?.sendRequest()
                    case .failed, .cancelled: self?.finish(.failure(AppleTVConnector.Failure.unreachable))
                    default: break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                    self?.finish(.failure(AppleTVConnector.Failure.unreachable))
                }
            }
        } onCancel: {
            finish(.failure(CancellationError()))
        }
    }

    private func begin(_ continuation: CheckedContinuation<Data, Error>) -> Bool {
        let wasCancelled = lock.withLock {
            if !isFinished { self.continuation = continuation }
            return isFinished
        }
        if wasCancelled { continuation.resume(throwing: CancellationError()) }
        return !wasCancelled
    }

    private func finish(_ result: Swift.Result<Data, Error>) {
        let waiting = lock.withLock {
            defer { continuation = nil }
            isFinished = true
            return continuation
        }
        connection.cancel()
        waiting?.resume(with: result)
    }

    private func sendRequest() {
        connection.send(content: request, completion: .contentProcessed { [weak self] error in
            if error != nil { self?.finish(.failure(AppleTVConnector.Failure.unreachable)) }
        })
        receive(Data())
    }

    private func receive(_ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] chunk, _, isComplete, error in
            guard let self else { return }
            let data = buffer + (chunk ?? Data())
            switch HTTPMessage.parse(data, atEndOfStream: isComplete) {
            case .complete(let reply):
                self.finish(.success(reply.body))
            case .incomplete where error == nil && !isComplete:
                self.receive(data)
            case .incomplete, .invalid:
                self.finish(.failure(AppleTVConnector.Failure.unreachable))
            }
        }
    }
}
