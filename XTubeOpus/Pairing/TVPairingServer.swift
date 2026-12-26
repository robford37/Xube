import Foundation
import Network

/// A small HTTP server that lets a phone on the same network hand over an X session.
///
/// Advertised over Bonjour for the companion app and reachable through the QR code for everyone else.
/// All mutable state is confined to `queue`.
final class TVPairingServer: @unchecked Sendable {
    enum Event: Sendable {
        case ready(port: UInt16)
        case failed(String)
        case verifying
        case paired(XAccount)
        case rejected(String)
        /// Too many wrong guesses. The code on screen has to be replaced.
        case tooManyAttempts
    }

    private static let maximumWrongCodes = 8
    /// Long enough for X to answer while a phone waits.
    private static let connectionLifetime: TimeInterval = 60

    private let queue = DispatchQueue(label: "com.electricrob.XTubeOpus.pairing")
    private let verify: @Sendable (XCredentials) async throws -> XAccount
    private let onEvent: @Sendable (Event) -> Void

    private var listener: NWListener?
    private var router: PairingRouter?
    private var wrongCodes = 0

    init(
        verify: @escaping @Sendable (XCredentials) async throws -> XAccount,
        onEvent: @escaping @Sendable (Event) -> Void
    ) {
        self.verify = verify
        self.onEvent = onEvent
    }

    func start(serviceName: String) {
        queue.async { self.startListening(serviceName: serviceName) }
    }

    func stop() {
        queue.async {
            self.listener?.cancel()
            self.listener = nil
            self.router = nil
        }
    }

    /// Requests are refused until a router is set, because the port isn't known before the listener is ready.
    func setRouter(_ router: PairingRouter) {
        queue.async {
            self.router = router
            self.wrongCodes = 0
        }
    }

    private func startListening(serviceName: String) {
        listener?.cancel()
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let listener = try NWListener(using: parameters)
            listener.service = NWListener.Service(name: serviceName, type: PairingService.bonjourType)
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self, let listener, listener === self.listener else { return }
                switch state {
                case .ready:
                    if let port = listener.port?.rawValue { self.onEvent(.ready(port: port)) }
                case .failed(let error):
                    self.listener = nil
                    self.onEvent(.failed(error.localizedDescription))
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            self.listener = listener
            listener.start(queue: queue)
        } catch {
            onEvent(.failed(error.localizedDescription))
        }
    }

    private func accept(_ connection: NWConnection) {
        connection.stateUpdateHandler = { [weak connection] state in
            if case .failed = state { connection?.cancel() }
        }
        connection.start(queue: queue)

        queue.asyncAfter(deadline: .now() + Self.connectionLifetime) { connection.cancel() }
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 32 * 1024) { [weak self] chunk, _, isComplete, error in
            guard let self else { return connection.cancel() }
            let data = buffer + (chunk ?? Data())
            switch HTTPMessage.parse(data, atEndOfStream: isComplete) {
            case .complete(let request):
                self.handle(request, on: connection)
            case .incomplete where error == nil && !isComplete:
                self.receive(on: connection, buffer: data)
            case .incomplete, .invalid:
                self.send(.json(PairingResponse.failure("Bad request."), status: 400), on: connection)
            }
        }
    }

    private func handle(_ request: HTTPMessage, on connection: NWConnection) {
        guard let router else { return connection.cancel() }
        switch router.decide(request) {
        case .reply(let reply):
            send(reply, on: connection)
        case .wrongCode:
            send(PairingRouter.wrongCodeReply, on: connection)
            wrongCodes += 1
            if wrongCodes == Self.maximumWrongCodes {
                self.router = nil
                onEvent(.tooManyAttempts)
            }
        case .verify(let credentials):
            onEvent(.verifying)
            Task { await self.pair(with: credentials, on: connection) }
        }
    }

    private func pair(with credentials: XCredentials, on connection: NWConnection) async {
        do {
            let account = try await verify(credentials)
            send(.json(PairingResponse.success(account)), on: connection)
            onEvent(.paired(account))
        } catch {
            let status = error as? XSessionError == .rejected ? 401 : 502
            send(.json(PairingResponse.failure(error.localizedDescription), status: status), on: connection)
            onEvent(.rejected(error.localizedDescription))
        }
    }

    private func send(_ reply: HTTPReply, on connection: NWConnection) {
        connection.send(content: reply.serialized, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
