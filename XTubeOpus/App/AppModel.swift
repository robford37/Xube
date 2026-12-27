import Foundation
import Observation
import SwiftUI

enum AppTab: Hashable {
    case home, live, channels, search, library, account, settings
}

/// Channels pushed onto each tab's navigation stack.
struct NavigationPaths: Equatable {
    var home: [XChannel] = []
    var live: [XChannel] = []
    var channels: [XChannel] = []
    var search: [XChannel] = []
    var library: [XChannel] = []
}

struct Toast: Equatable, Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    var avatarURL: URL?
}

/// Connects the stores and holds app-wide interface state.
@MainActor
@Observable
final class AppModel {
    let client: XClient
    let account: AccountStore
    let feeds: FeedStore
    let library: LibraryStore
    let preferences: Preferences
    let pairing: PairingController

    var selectedTab = AppTab.home
    var paths = NavigationPaths()
    var playback: PlaybackQueue?
    private(set) var toast: Toast?

    #if DEBUG
    let uiTestState: UITestState?
    #endif

    @ObservationIgnored private var hasLaunched = false
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    init() {
        #if DEBUG
        if let testSetup = UITestSupport.makeSetup() {
            self.client = testSetup.client
            self.account = AccountStore(client: testSetup.client)
            self.feeds = FeedStore(client: testSetup.client, storage: testSetup.storage, cache: nil)
            self.library = LibraryStore(storage: testSetup.storage)
            self.preferences = Preferences(storage: testSetup.storage)
            self.pairing = PairingController()
            self.uiTestState = testSetup.state
        } else {
            let client = XClient()
            self.client = client
            account = AccountStore(client: client)
            feeds = FeedStore(client: client)
            library = LibraryStore()
            preferences = Preferences()
            pairing = PairingController()
            self.uiTestState = nil
        }
        #else
        let client = XClient()
        self.client = client
        account = AccountStore(client: client)
        feeds = FeedStore(client: client)
        library = LibraryStore()
        preferences = Preferences()
        pairing = PairingController()
        #endif

        pairing.onPaired = { [weak self] account in
            Task { [weak self] in await self?.completeSignIn(account) }
        }
        feeds.onSessionExpired = { [weak self] in
            Task { [weak self] in await self?.sessionExpired() }
        }
    }

    // MARK: - Lifecycle

    func launch() async {
        guard !hasLaunched else { return }
        hasLaunched = true
        await account.restore()
        await feeds.restoreCache()
        updatePairing()

        async let channels: Void = feeds.refreshAll()
        async let session: Void = account.revalidate()
        if account.isSignedIn { await feeds.loadFollowing() }
        _ = await (channels, session)
        updatePairing()
    }

    func scenePhaseChanged(to phase: ScenePhase) {
        switch phase {
        case .active:
            guard hasLaunched else { return }
            updatePairing()
            Task { await feeds.refreshAll() }
        case .background:
            // The system closes the listening socket while the app is suspended.
            pairing.stop()
        default:
            break
        }
    }

    /// Accepts phones only while there is a reason to: nobody is signed in yet.
    private func updatePairing() {
        if account.isSignedIn {
            pairing.stop()
        } else {
            pairing.start()
        }
    }

    // MARK: - Account

    func signIn(with credentials: XCredentials) async throws {
        await completeSignIn(try await XSessionVerifier().verify(credentials))
    }

    private func completeSignIn(_ newAccount: XAccount) async {
        await account.signIn(newAccount)
        show(Toast(title: "Welcome, \(newAccount.displayName)", detail: "Signed in as @\(newAccount.handle)", avatarURL: newAccount.avatarURL))
        await feeds.accountChanged(isSignedIn: true)
        updatePairing()
    }

    func signOut() async {
        await account.signOut()
        updatePairing()
        await feeds.accountChanged(isSignedIn: false)
    }

    private func sessionExpired() async {
        guard account.isSignedIn else { return }
        await account.expire()
        updatePairing()
        show(Toast(title: "Signed out of X", detail: "Your session expired. Sign in again from Account."))
        await feeds.accountChanged(isSignedIn: false)
    }

    // MARK: - Interface

    func play(_ video: XVideo, in videos: [XVideo]) {
        playback = PlaybackQueue(videos: videos, startingAt: video)
    }

    func open(_ channel: XChannel) {
        let channel = feeds.details(for: channel)
        switch selectedTab {
        case .home: paths.home.append(channel)
        case .live: paths.live.append(channel)
        case .channels: paths.channels.append(channel)
        case .search: paths.search.append(channel)
        case .library: paths.library.append(channel)
        case .account, .settings: break
        }
    }

    func show(_ toast: Toast) {
        self.toast = toast
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self.toast = nil
        }
    }
}
