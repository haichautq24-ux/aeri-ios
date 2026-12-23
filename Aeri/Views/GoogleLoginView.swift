import SwiftUI
import WebKit

struct YouTubeLoginPayload: Sendable {
    let cookie: String
    let accountName: String?
    let avatarURL: URL?
}

struct GoogleLoginView: View {
    @Environment(\.dismiss) private var dismiss
    let onComplete: (YouTubeLoginPayload) -> Void

    var body: some View {
        NavigationStack {
            YouTubeLoginWebView(onLoginCaptured: onComplete)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Đăng nhập YouTube")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Hủy") { dismiss() }
                    }
                }
        }
    }
}

private struct YouTubeLoginWebView: UIViewRepresentable {
    let onLoginCaptured: (YouTubeLoginPayload) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onLoginCaptured: onLoginCaptured)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"
        if let url = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fm.youtube.com%2F") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let onLoginCaptured: (YouTubeLoginPayload) -> Void
        private var didCapture = false

        init(onLoginCaptured: @escaping (YouTubeLoginPayload) -> Void) {
            self.onLoginCaptured = onLoginCaptured
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !didCapture,
                  let host = webView.url?.host?.lowercased(),
                  host.hasSuffix("youtube.com") else {
                return
            }

            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self, !self.didCapture else { return }
                let ytCookies = cookies.filter {
                    let domain = $0.domain.lowercased()
                    return domain.hasSuffix("youtube.com") || domain.hasSuffix("google.com")
                }
                let hasAuth = ytCookies.contains {
                    $0.name == "SAPISID" || $0.name == "__Secure-1PAPISID" || $0.name == "__Secure-3PAPISID"
                }
                guard hasAuth else { return }

                self.didCapture = true

                // Deduplicate cookie names while preferring YouTube-scoped cookies over generic Google cookies
                var deduped: [String: (value: String, isYouTube: Bool)] = [:]
                for cookie in ytCookies {
                    let isYT = cookie.domain.lowercased().hasSuffix("youtube.com")
                    if let existing = deduped[cookie.name], existing.isYouTube && !isYT {
                        continue
                    }
                    deduped[cookie.name] = (cookie.value, isYT)
                }
                let header = deduped
                    .sorted { $0.key < $1.key }
                    .map { "\($0.key)=\($0.value.value)" }
                    .joined(separator: "; ")

                // Best-effort instant scrape of the signed-in YouTube profile avatar & name from the loaded page
                let js = """
                (function() {
                    try {
                        var img = document.querySelector('img.yt-spec-avatar-shape__image, #avatar-btn img, ytm-topbar-menu-button-renderer img, button.topbar-menu-button-avatar-button img');
                        var src = img ? (img.currentSrc || img.src || '') : '';
                        var name = '';
                        if (window.ytInitialData) {
                            var str = JSON.stringify(window.ytInitialData);
                            var m = str.match(/"accountPhoto":\\{"thumbnails":\\[\\{"url":"([^"]+)"/);
                            if (!src && m && m[1]) src = m[1];
                            var nm = str.match(/"accountName":\\{"simpleText":"([^"]+)"/);
                            if (nm && nm[1]) name = nm[1];
                        }
                        return JSON.stringify({ src: src, name: name });
                    } catch (e) {
                        return JSON.stringify({ src: '', name: '' });
                    }
                })();
                """

                DispatchQueue.main.async {
                    webView.evaluateJavaScript(js) { result, _ in
                        var name: String?
                        var avatarURL: URL?
                        if let rawStr = result as? String,
                           let data = rawStr.data(using: .utf8),
                           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
                            if let n = obj["name"], !n.isEmpty { name = n }
                            if let s = obj["src"], !s.isEmpty {
                                avatarURL = URL.sizedYouTubeAvatar(s, size: 256)
                            }
                        }
                        self.onLoginCaptured(
                            YouTubeLoginPayload(cookie: header, accountName: name, avatarURL: avatarURL)
                        )
                    }
                }
            }
        }
    }
}
