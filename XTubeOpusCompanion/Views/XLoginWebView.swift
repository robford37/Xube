import SwiftUI
import UIKit
import WebKit

struct XLoginView: View {
    @Environment(CompanionModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            XLoginWebView(isLoading: $isLoading) { credentials in
                Task { await model.captured(credentials) }
            }
            .ignoresSafeArea(edges: .bottom)
            .overlay {
                if model.isVerifyingAccount {
                    ZStack {
                        CompanionTheme.background.opacity(0.92).ignoresSafeArea()
                        VStack(spacing: 18) {
                            ProgressView().controlSize(.large)
                            Text("Finishing sign-in").font(.headline)
                        }
                    }
                } else if isLoading {
                    ProgressView().controlSize(.large)
                }
            }
            .safeAreaInset(edge: .top) {
                if let error = model.accountError {
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(CompanionTheme.warning)
                        .padding(12)
                        .frame(maxWidth: .infinity)
                        .background(CompanionTheme.card)
                }
            }
            .navigationTitle("Sign In to X")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .background(CompanionTheme.background.ignoresSafeArea())
        }
        .interactiveDismissDisabled(model.isVerifyingAccount)
    }
}

/// X's own login page. The app never sees the password, only the session cookies X sets afterwards.
struct XLoginWebView: UIViewRepresentable {
    static let loginURL = URL(string: "https://x.com/i/flow/login")!

    @Binding var isLoading: Bool
    let onSession: (XCredentials) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(isLoading: $isLoading, onSession: onSession)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.customUserAgent = XWeb.mobileUserAgent
        webView.overrideUserInterfaceStyle = .dark
        webView.isOpaque = false
        webView.backgroundColor = UIColor(CompanionTheme.background)
        webView.scrollView.backgroundColor = UIColor(CompanionTheme.background)
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator

        context.coordinator.startWatching(configuration.websiteDataStore.httpCookieStore)
        webView.load(URLRequest(url: Self.loginURL))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.stopWatching()
        webView.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKHTTPCookieStoreObserver {
        private let isLoading: Binding<Bool>
        private let onSession: (XCredentials) -> Void
        private var cookieStore: WKHTTPCookieStore?
        private var pollTask: Task<Void, Never>?
        private weak var popup: WKWebView?

        init(isLoading: Binding<Bool>, onSession: @escaping (XCredentials) -> Void) {
            self.isLoading = isLoading
            self.onSession = onSession
        }

        func startWatching(_ store: WKHTTPCookieStore) {
            cookieStore = store
            store.add(self)
            // The observer doesn't fire for every cookie that a page script sets.
            pollTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    await self?.checkCookies()
                }
            }
        }

        func stopWatching() {
            pollTask?.cancel()
            cookieStore?.remove(self)
            cookieStore = nil
        }

        private func checkCookies() async {
            guard let cookies = await cookieStore?.allCookies(),
                  let credentials = SessionCookieExtractor.credentials(from: cookies) else { return }
            onSession(credentials)
        }

        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
            Task { await checkCookies() }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading.wrappedValue = false
            Task { await checkCookies() }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isLoading.wrappedValue = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            isLoading.wrappedValue = false
        }

        // MARK: Pop-ups, which "Sign in with Google" and "Sign in with Apple" depend on

        func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            popup?.removeFromSuperview()
            let popup = WKWebView(frame: webView.bounds, configuration: configuration)
            popup.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            popup.customUserAgent = webView.customUserAgent
            popup.overrideUserInterfaceStyle = .dark
            popup.navigationDelegate = self
            popup.uiDelegate = self
            webView.addSubview(popup)
            self.popup = popup
            return popup
        }

        func webViewDidClose(_ webView: WKWebView) {
            guard webView === popup else { return }
            webView.removeFromSuperview()
        }
    }
}
