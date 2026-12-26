import Foundation
import Observation
import WebKit

@MainActor
@Observable
final class CompanionModel {
    enum Connection: Equatable {
        case idle
        case connecting(tvName: String)
        case connected(tvName: String, handle: String)
        case failed(String)
    }

    private(set) var account: XAccount?
    private(set) var isVerifyingAccount = false
    private(set) var accountError: String?
    private(set) var connection = Connection.idle
    /// A TV that was scanned before signing in to X. It is paired as soon as sign-in finishes.
    private(set) var pendingLink: PairingLink?

    var isShowingLogin = false
    let browser = BonjourTVBrowser()

    @ObservationIgnored private let keychain = KeychainStore(service: "com.electricrob.XTubeOpusCompanion", key: "x-account")
    @ObservationIgnored private let verifier = XSessionVerifier()
    @ObservationIgnored private let connector = AppleTVConnector()
    /// The login page reports its cookies every second, which shouldn't mean asking X every second.
    @ObservationIgnored private var refusedToken: String?
    @ObservationIgnored private var nextVerification = Date.distantPast

    var isConnecting: Bool {
        if case .connecting = connection { return true }
        return false
    }

    init() {
        // Has to be known before the first deep link arrives, which can be ahead of `launch()`.
        account = keychain.load(XAccount.self)
    }

    /// Starts looking for TVs, and makes sure a stored session still works.
    func launch() async {
        browser.start()
        guard let stored = account, let credentials = stored.credentials else { return }
        do {
            let updated = try await verifier.verify(credentials)
            guard account?.authToken == stored.authToken else { return }
            account = updated
            keychain.save(updated)
        } catch XSessionError.rejected {
            guard account?.authToken == stored.authToken else { return }
            await signOut()
            accountError = "Your X session expired. Sign in again."
        } catch {}
    }

    // MARK: - X account

    /// Called whenever the login page's cookies contain a complete session.
    func captured(_ credentials: XCredentials) async {
        guard account == nil, !isVerifyingAccount, credentials.authToken != refusedToken, Date() >= nextVerification else { return }
        isVerifyingAccount = true
        accountError = nil
        defer { isVerifyingAccount = false }
        do {
            let verified = try await verifier.verify(credentials)
            account = verified
            keychain.save(verified)
            isShowingLogin = false
            resumePendingPairing()
        } catch {
            if error as? XSessionError == .rejected { refusedToken = credentials.authToken }
            nextVerification = Date().addingTimeInterval(5)
            accountError = error.localizedDescription
        }
    }

    func signOut() async {
        account = nil
        refusedToken = nil
        accountError = nil
        connection = .idle
        keychain.delete()
        let store = WKWebsiteDataStore.default()
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    // MARK: - Apple TV

    /// Handles `xtubeopus://pair` links from the TV's web page.
    func open(_ url: URL) {
        guard let link = PairingLink(url: url) else {
            connection = .failed("That link isn’t from an Apple TV on your network.")
            return
        }
        pair(with: link)
        isShowingLogin = pendingLink != nil
    }

    /// Returns `false` when the scanned code has nothing to do with XTube, so that the scanner keeps looking.
    @discardableResult
    func scanned(_ text: String) -> Bool {
        guard let link = PairingLink(string: text) else { return false }
        pair(with: link)
        return true
    }

    func pair(with link: PairingLink) {
        guard account != nil else {
            pendingLink = link
            return
        }
        connect(to: .link(link), code: link.code, name: "Apple TV")
    }

    func pair(with tv: DiscoveredTV, code: PairingCode) {
        connect(to: .bonjour(tv.endpoint), code: code, name: tv.name)
    }

    func dismissConnection() {
        connection = .idle
    }

    func cancelPendingPairing() {
        pendingLink = nil
    }

    private func resumePendingPairing() {
        guard account != nil, let link = pendingLink else { return }
        pendingLink = nil
        pair(with: link)
    }

    private func connect(to target: AppleTVConnector.Target, code: PairingCode, name: String) {
        guard let account, !isConnecting else { return }
        connection = .connecting(tvName: name)
        Task {
            do {
                let result = try await connector.signIn(account, on: target, code: code)
                connection = .connected(tvName: result.deviceName ?? name, handle: result.handle)
            } catch {
                connection = .failed(error.localizedDescription)
            }
        }
    }
}
