import Foundation
import Network
import Observation

struct DiscoveredTV: Hashable, Identifiable, Sendable {
    let name: String
    let endpoint: NWEndpoint

    var id: NWEndpoint { endpoint }
}

/// Keeps a live list of the Apple TVs on this network that are waiting to be paired.
@MainActor
@Observable
final class BonjourTVBrowser {
    enum Status: Equatable {
        case searching
        /// Usually means the Local Network permission was declined.
        case blocked
    }

    private(set) var tvs: [DiscoveredTV] = []
    private(set) var status = Status.searching

    @ObservationIgnored private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: PairingService.bonjourType, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let found = Self.tvs(in: results.map(\.endpoint))
            Task { @MainActor [weak self] in self?.tvs = found }
        }
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in self?.stateChanged(to: state) }
        }
        self.browser = browser
        status = .searching
        browser.start(queue: .main)
    }

    func restart() {
        browser?.cancel()
        browser = nil
        start()
    }

    private func stateChanged(to state: NWBrowser.State) {
        switch state {
        case .ready: status = .searching
        case .waiting: status = .blocked
        case .failed:
            browser?.cancel()
            browser = nil
            tvs = []
            status = .blocked
        default: break
        }
    }

    private nonisolated static func tvs(in endpoints: [NWEndpoint]) -> [DiscoveredTV] {
        endpoints
            .compactMap { endpoint in
                guard case .service(let name, _, _, _) = endpoint else { return nil }
                return DiscoveredTV(name: name, endpoint: endpoint)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
