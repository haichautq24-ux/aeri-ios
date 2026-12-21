import SwiftUI
import WebKit

struct GoogleLoginView: View {
    @Environment(\.dismiss) private var dismiss
    let onComplete: (String) -> Void

    var body: some View {
        NavigationStack {
            GoogleLoginWebView(onCookieCaptured: onComplete)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Sign in to YouTube Music")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
    }
}

private struct GoogleLoginWebView: UIViewRepresentable {
    let onCookieCaptured: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCookieCaptured: onCookieCaptured)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"
        if let url = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let onCookieCaptured: (String) -> Void
        private var didCapture = false

        init(onCookieCaptured: @escaping (String) -> Void) {
            self.onCookieCaptured = onCookieCaptured
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !didCapture,
                  let host = webView.url?.host?.lowercased(),
                  host.hasSuffix("music.youtube.com") || host.hasSuffix("youtube.com") else {
                return
            }

            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self, !self.didCapture else { return }
                let ytCookies = cookies.filter {
                    let domain = $0.domain.lowercased()
                    return domain.hasSuffix("youtube.com") || domain.hasSuffix("google.com")
                }
                let hasAuth = ytCookies.contains { $0.name == "SAPISID" || $0.name == "__Secure-1PAPISID" }
                guard hasAuth else { return }

                self.didCapture = true
                let header = ytCookies
                    .map { "\($0.name)=\($0.value)" }
                    .joined(separator: "; ")
                DispatchQueue.main.async {
                    self.onCookieCaptured(header)
                }
            }
        }
    }
}
