import SwiftUI
import UIKit

struct CompanionRootView: View {
    @Environment(CompanionModel.self) private var model
    @State private var isScanning = false
    @State private var selectedTV: DiscoveredTV?

    var body: some View {
        @Bindable var model = model

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if model.pendingLink != nil { pendingNotice }
                accountCard
                appleTVCard
            }
            .padding(20)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .background(CompanionTheme.background.ignoresSafeArea())
        .overlay {
            if model.connection != .idle {
                ConnectionCard(connection: model.connection) { model.dismissConnection() }
                    .transition(.opacity)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: model.connection)
        .animation(.easeInOut(duration: 0.25), value: model.account)
        .sensoryFeedback(trigger: model.connection) { _, connection in
            switch connection {
            case .connected: .success
            case .failed: .error
            case .idle, .connecting: nil
            }
        }
        .sensoryFeedback(.success, trigger: model.account?.handle) { old, new in old == nil && new != nil }
        .sheet(isPresented: $model.isShowingLogin) { XLoginView() }
        .fullScreenCover(isPresented: $isScanning, onDismiss: signInForPendingTV) {
            QRScannerView { text in
                guard model.scanned(text) else { return false }
                isScanning = false
                return true
            }
        }
        .sheet(item: $selectedTV) { tv in
            PairingCodeEntryView(tv: tv) { code in
                selectedTV = nil
                model.pair(with: tv, code: code)
            }
            .presentationDetents([.medium])
        }
    }

    /// Runs after the scanner has closed, because two sheets can't trade places in one step.
    private func signInForPendingTV() {
        if model.pendingLink != nil { model.isShowingLogin = true }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Xube").font(.largeTitle.weight(.bold))
            Text("Sign in here once, and your Apple TV is signed in too.")
                .font(.body)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
    }

    private var pendingNotice: some View {
        HStack(spacing: 14) {
            Image(systemName: "appletv.fill").font(.title3).foregroundStyle(CompanionTheme.accent)
            Text("Apple TV found. Sign in to X and it connects by itself.").font(.subheadline)
            Spacer(minLength: 0)
            Button("Cancel", systemImage: "xmark") { model.cancelPendingPairing() }
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(CompanionTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Step 1

    private var accountCard: some View {
        CompanionCard {
            StepTitle(number: 1, title: "Sign in to X", isDone: model.account != nil)
            if let account = model.account {
                HStack(spacing: 14) {
                    AsyncImage(url: account.avatarURL) { $0.resizable().scaledToFill() } placeholder: { CompanionTheme.raised }
                        .frame(width: 48, height: 48)
                        .clipShape(Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(account.displayName).font(.body.weight(.semibold)).lineLimit(1)
                        Label("Signed in as @\(account.handle)", systemImage: "checkmark.seal.fill")
                            .font(.subheadline)
                            .foregroundStyle(CompanionTheme.success)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(CompanionTheme.success.opacity(0.1), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(CompanionTheme.success.opacity(0.35)))

                Button("Sign Out", role: .destructive) { Task { await model.signOut() } }
                    .font(.subheadline.weight(.medium))
                    .frame(minHeight: 44)
            } else {
                Text("Use Face ID with a saved password, or sign in with Apple or Google. Your password goes only to X.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let error = model.accountError {
                    Text(error).font(.subheadline).foregroundStyle(CompanionTheme.warning)
                }
                Button("Sign In to X") { model.isShowingLogin = true }
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
    }

    // MARK: - Step 2

    private var appleTVCard: some View {
        CompanionCard {
            StepTitle(number: 2, title: "Connect your Apple TV", isDone: false)
            Text("Open Xube on Apple TV and choose Sign In.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button { isScanning = true } label: {
                Label("Scan Apple TV QR Code", systemImage: "qrcode.viewfinder")
            }
            .buttonStyle(PrimaryButtonStyle())

            Divider().overlay(.white.opacity(0.1))

            nearbyTVs
        }
    }

    @ViewBuilder
    private var nearbyTVs: some View {
        HStack(spacing: 10) {
            Text("Nearby on Wi-Fi").font(.subheadline.weight(.semibold))
            if model.browser.status == .searching { ProgressView().controlSize(.small) }
        }
        if model.browser.status == .blocked {
            VStack(alignment: .leading, spacing: 10) {
                Text("Xube can’t see your network. Allow Local Network access in Settings, then search again.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                HStack(spacing: 24) {
                    if let settings = URL(string: UIApplication.openSettingsURLString) {
                        Link("Open Settings", destination: settings)
                    }
                    Button("Search Again") { model.browser.restart() }
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
            }
        } else if model.browser.tvs.isEmpty {
            Text("Looking for Apple TVs. They appear here when their sign-in screen is ready.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            ForEach(model.browser.tvs) { tv in
                Button { selectedTV = tv } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "appletv.fill").font(.title3).foregroundStyle(CompanionTheme.accent)
                        Text(tv.name).font(.body.weight(.medium))
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 56)
                    .background(CompanionTheme.raised, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(model.account == nil)
            }
            if model.account == nil {
                Text("Sign in to X first.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

private struct StepTitle: View {
    let number: Int
    let title: String
    let isDone: Bool

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(isDone ? CompanionTheme.success : CompanionTheme.raised)
                if isDone {
                    Image(systemName: "checkmark").font(.footnote.weight(.heavy)).foregroundStyle(.black)
                } else {
                    Text("\(number)").font(.subheadline.weight(.bold))
                }
            }
            .frame(width: 30, height: 30)
            Text(title).font(.title3.weight(.semibold))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(number), \(title)\(isDone ? ", done" : "")")
        .accessibilityAddTraits(.isHeader)
    }
}

/// Covers the screen while a TV is being signed in, and shows how it went.
private struct ConnectionCard: View {
    let connection: CompanionModel.Connection
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.65).ignoresSafeArea()
            VStack(spacing: 20) {
                icon.frame(height: 84)
                VStack(spacing: 8) {
                    Text(title).font(.title2.weight(.bold))
                    Text(detail).font(.body).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                if !isConnecting {
                    Button("Done", action: onDismiss).buttonStyle(PrimaryButtonStyle()).padding(.top, 6)
                }
            }
            .padding(28)
            .frame(maxWidth: 360)
            .background(CompanionTheme.card, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 32, style: .continuous).strokeBorder(.white.opacity(0.09)))
            .padding(24)
        }
        .accessibilityAddTraits(.isModal)
    }

    private var isConnecting: Bool {
        if case .connecting = connection { return true }
        return false
    }

    @ViewBuilder
    private var icon: some View {
        switch connection {
        case .idle, .connecting:
            ProgressView().controlSize(.large)
        case .connected:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 76))
                .foregroundStyle(CompanionTheme.success)
                .symbolEffect(.bounce, value: connection)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 64))
                .foregroundStyle(CompanionTheme.warning)
        }
    }

    private var title: String {
        switch connection {
        case .idle: ""
        case .connecting(let name): "Signing in on \(name)"
        case .connected: "You’re all set"
        case .failed: "Couldn’t connect"
        }
    }

    private var detail: String {
        switch connection {
        case .idle: ""
        case .connecting: "Your Apple TV is checking with X."
        case .connected(let name, let handle): "\(name) is signed in as @\(handle)."
        case .failed(let message): message
        }
    }
}
