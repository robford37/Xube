import Foundation
import Network
import Observation
import UIKit

/// Runs the pairing server and publishes what the Account screen shows.
@MainActor
@Observable
final class PairingController {
    enum Status: Equatable {
        case stopped
        case starting
        case ready(PairingLink)
        case noNetwork
        case failed(String)
    }

    private(set) var status = Status.stopped
    private(set) var code = PairingCode.random()
    private(set) var isVerifying = false
    private(set) var lastError: String?

    @ObservationIgnored var onPaired: ((XAccount) -> Void)?
    @ObservationIgnored private var server: TVPairingServer?
    @ObservationIgnored private var port: UInt16?
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private let deviceName = UIDevice.current.name

    var link: PairingLink? {
        if case .ready(let link) = status { return link }
        return nil
    }

    func start() {
        guard status == .stopped || server == nil else { return }
        status = .starting
        lastError = nil

        let verifier = XSessionVerifier()
        let server = TVPairingServer(
            verify: { try await verifier.verify($0) },
            onEvent: { [weak self] event in
                Task { @MainActor [weak self] in self?.handle(event) }
            }
        )
        self.server = server
        server.start(serviceName: deviceName)

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor [weak self] in self?.publishLink() }
        }
        monitor.start(queue: .main)
        pathMonitor = monitor
    }

    func stop() {
        server?.stop()
        server = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        port = nil
        isVerifying = false
        status = .stopped
    }

    func restart() {
        stop()
        start()
    }

    func regenerateCode() {
        code = .random()
        lastError = nil
        publishLink()
    }

    private func handle(_ event: TVPairingServer.Event) {
        guard server != nil else { return }
        switch event {
        case .ready(let port):
            self.port = port
            publishLink()
        case .failed(let message):
            stop()
            status = .failed(message)
        case .verifying:
            isVerifying = true
            lastError = nil
        case .paired(let account):
            isVerifying = false
            // A code is good for one sign-in.
            regenerateCode()
            onPaired?(account)
        case .rejected(let message):
            isVerifying = false
            lastError = message
        case .tooManyAttempts:
            regenerateCode()
            lastError = "Too many wrong codes. Here’s a new one."
        }
    }

    /// Rebuilds the address, which changes when the TV joins another network.
    private func publishLink() {
        guard let server, let port else { return }
        guard let address = LocalNetwork.ipv4Address(),
              let url = URL(string: "http://\(address):\(port)"),
              let link = PairingLink(baseURL: url, code: code) else {
            status = .noNetwork
            return
        }
        status = .ready(link)
        server.setRouter(PairingRouter(link: link, deviceName: deviceName))
    }
}
