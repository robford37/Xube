import Foundation
import Observation

/// The signed-in X account, kept in the Keychain between launches.
@MainActor
@Observable
final class AccountStore {
    private(set) var account: XAccount?
    /// The last session stopped working and hasn't been replaced yet.
    private(set) var needsSignInAgain = false

    @ObservationIgnored private let keychain = KeychainStore(service: "com.electricrob.XTubeOpus", key: "x-account")
    @ObservationIgnored private let client: XClient
    @ObservationIgnored private let verifier: XSessionVerifier

    var isSignedIn: Bool { account != nil }

    init(client: XClient, verifier: XSessionVerifier = XSessionVerifier()) {
        self.client = client
        self.verifier = verifier
    }

    func restore() async {
        guard account == nil, let stored = keychain.load(XAccount.self) else { return }
        account = stored
        await client.setAccount(stored)
    }

    /// Checks a restored session and picks up a new avatar or follower count.
    /// Being offline is not a reason to sign anyone out.
    func revalidate() async {
        guard let current = account, let credentials = current.credentials else { return }
        do {
            var updated = try await verifier.verify(credentials)
            guard account?.authToken == current.authToken else { return }
            updated.signedInAt = current.signedInAt
            await signIn(updated)
        } catch XSessionError.rejected {
            guard account?.authToken == current.authToken else { return }
            await expire()
        } catch {}
    }

    func signIn(_ account: XAccount) async {
        self.account = account
        needsSignInAgain = false
        keychain.save(account)
        await client.setAccount(account)
    }

    func signOut() async {
        account = nil
        needsSignInAgain = false
        keychain.delete()
        await client.setAccount(nil)
    }

    func expire() async {
        await signOut()
        needsSignInAgain = true
    }
}
