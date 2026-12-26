import SwiftUI

struct AccountView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let account = model.account.account {
                ProfileView(account: account)
            } else {
                PairingView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .cinemaBackground()
        .animation(.easeInOut(duration: 0.35), value: model.account.isSignedIn)
    }
}

// MARK: - Signed out

private struct PairingView: View {
    @Environment(AppModel.self) private var model
    @State private var isEnteringManually = false

    private var pairing: PairingController { model.pairing }

    var body: some View {
        HStack(alignment: .center, spacing: 110) {
            VStack(alignment: .leading, spacing: 40) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Sign in with your iPhone")
                        .font(.system(size: 64, weight: .bold))
                        .tracking(-1)
                    Text(model.account.needsSignInAgain
                         ? "Your last session expired. Scan to sign in again."
                         : "Get your Following feed and complete channel histories.")
                        .font(.callout)
                        .foregroundStyle(Theme.secondaryText)
                }
                PairingStep(number: 1, title: "Point your iPhone camera at the code", detail: "Use the Camera app, or the scanner in Xube for iPhone.")
                PairingStep(number: 2, title: "Sign in to X on your phone", detail: "This screen updates by itself when you’re done.")
                HStack(spacing: 26) {
                    Button("New Code") { pairing.regenerateCode() }
                    Button("Enter Manually") { isEnteringManually = true }
                    if needsRestart {
                        Button("Try Again") { pairing.restart() }
                    }
                }
                .buttonStyle(PillButtonStyle())
                .focusSection()
            }
            .frame(maxWidth: 860, alignment: .leading)

            VStack(spacing: 28) {
                codeImage.frame(width: 500, height: 500)
                VStack(spacing: 8) {
                    Text("Pairing code").font(.caption).foregroundStyle(Theme.secondaryText)
                    Text(pairing.code.display)
                        .font(.system(size: 64, weight: .bold, design: .monospaced))
                        .contentTransition(.numericText())
                        .animation(.default, value: pairing.code)
                        .accessibilityLabel("Pairing code \(pairing.code.rawValue.map(String.init).joined(separator: " "))")
                }
                NetworkStatusPill(status: pairing.status, isVerifying: pairing.isVerifying)
                if let error = pairing.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(Theme.warning)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 560)
                }
            }
        }
        .padding(.horizontal, 40)
        .sheet(isPresented: $isEnteringManually) { ManualSignInView() }
    }

    private var needsRestart: Bool {
        switch pairing.status {
        case .failed, .noNetwork, .stopped: true
        case .starting, .ready: false
        }
    }

    @ViewBuilder
    private var codeImage: some View {
        if let link = pairing.link {
            QRCode(text: link.webURL.absoluteString)
                .overlay {
                    if pairing.isVerifying {
                        RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.black.opacity(0.75))
                        VStack(spacing: 24) {
                            ProgressView().scaleEffect(1.5)
                            Text("Checking with X").font(.callout.weight(.semibold))
                        }
                    }
                }
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Theme.card)
                if needsRestart {
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 90, weight: .light))
                        .foregroundStyle(Theme.secondaryText)
                } else {
                    ProgressView()
                }
            }
        }
    }
}

private struct PairingStep: View {
    let number: Int
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 26) {
            Text("\(number)")
                .font(.callout.weight(.bold))
                .foregroundStyle(.black)
                .frame(width: 58, height: 58)
                .background(Theme.accent, in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.callout.weight(.semibold))
                Text(detail).font(.body).foregroundStyle(Theme.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct NetworkStatusPill: View {
    let status: PairingController.Status
    let isVerifying: Bool

    var body: some View {
        HStack(spacing: 14) {
            Circle().fill(color).frame(width: 14, height: 14)
            Text(text).font(.caption.weight(.medium)).monospacedDigit()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(Theme.card, in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch status {
        case .ready: Theme.success
        case .starting: Theme.accent
        case .stopped, .noNetwork, .failed: Theme.warning
        }
    }

    private var text: String {
        if isVerifying { return "Phone connected" }
        switch status {
        case .ready(let link): return "Ready at \(link.baseURL.host ?? "")\(link.baseURL.port.map { ":\($0)" } ?? "")"
        case .starting: return "Getting ready"
        case .stopped: return "Pairing is off"
        case .noNetwork: return "Connect this Apple TV to your home network"
        case .failed(let message): return message
        }
    }
}

private struct ManualSignInView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var session = ""
    @State private var csrfToken = ""
    @State private var error: String?
    @State private var isVerifying = false

    var body: some View {
        VStack(spacing: 34) {
            VStack(spacing: 12) {
                Text("Enter an X Session").font(.title2.weight(.bold))
                Text("Use the Apple TV keyboard on your iPhone to paste an auth_token cookie, a full Cookie header, or a cURL command from x.com.")
                    .font(.body)
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 1000)
            }
            Group {
                TextField("auth_token, Cookie header, or cURL", text: $session)
                TextField("ct0 (optional)", text: $csrfToken)
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .frame(maxWidth: 1000)

            if let error {
                Text(error).font(.body).foregroundStyle(Theme.warning).multilineTextAlignment(.center).frame(maxWidth: 1000)
            }
            HStack(spacing: 28) {
                Button { Task { await submit() } } label: {
                    HStack(spacing: 16) {
                        if isVerifying { ProgressView() }
                        Text(isVerifying ? "Checking with X" : "Sign In")
                    }
                }
                .disabled(session.isEmpty || isVerifying)
                Button("Cancel") { dismiss() }
            }
            .buttonStyle(PillButtonStyle())
        }
        .padding(80)
        .frame(minWidth: 1200, minHeight: 760)
        .cinemaBackground()
    }

    private func submit() async {
        let request = PairingRequest(fields: ["authToken": session, "ct0": csrfToken])
        guard let credentials = request.credentials else {
            error = "That doesn’t contain an auth_token."
            return
        }
        isVerifying = true
        error = nil
        defer { isVerifying = false }
        do {
            try await model.signIn(with: credentials)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Signed in

private struct ProfileView: View {
    @Environment(AppModel.self) private var model
    @State private var isConfirmingSignOut = false
    let account: XAccount

    var body: some View {
        VStack(spacing: 44) {
            VStack(spacing: 22) {
                Avatar(url: account.avatarURL, name: account.displayName, diameter: 220)
                    .overlay(Circle().strokeBorder(Theme.accent, lineWidth: 5).padding(-10))
                VStack(spacing: 6) {
                    Text(account.displayName).font(.title2.weight(.bold))
                    Text("@\(account.handle)").font(.callout).foregroundStyle(Theme.secondaryText)
                }
            }
            HStack(spacing: 80) {
                if let following = account.followingCount { stat(DisplayFormat.count(following), "Following") }
                if let followers = account.followerCount { stat(DisplayFormat.count(followers), "Followers") }
                stat("\(model.feeds.subscriptions.count)", "Channels")
                stat("\(model.feeds.following.videos.count)", "New from Following")
            }
            .padding(.horizontal, 70)
            .padding(.vertical, 34)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 28, style: .continuous))

            HStack(spacing: 28) {
                Button("Add Channels You Follow") { model.selectedTab = .channels }
                    .buttonStyle(PillButtonStyle())
                Button("Sign Out") { isConfirmingSignOut = true }
                    .buttonStyle(PillButtonStyle(kind: .destructive))
            }
            .focusSection()
        }
        .confirmationDialog("Sign out of @\(account.handle)?", isPresented: $isConfirmingSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { Task { await model.signOut() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your channels, saved videos, and history stay on this Apple TV.")
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.title3.weight(.bold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(Theme.secondaryText)
        }
        .accessibilityElement(children: .combine)
    }
}
