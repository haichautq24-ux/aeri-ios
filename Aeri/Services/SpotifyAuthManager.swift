import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

enum SpotifyAuthError: LocalizedError {
    case invalidClientId
    case invalidAuthURL
    case cancelled
    case missingAuthCode
    case tokenExchangeFailed(String)
    case missingRefreshToken

    var errorDescription: String? {
        switch self {
        case .invalidClientId:
            return "Vui lòng nhập Spotify Client ID hợp lệ (32 ký tự từ developer.spotify.com)."
        case .invalidAuthURL:
            return "Không tạo được liên kết đăng nhập Spotify."
        case .cancelled:
            return "Bạn đã hủy đăng nhập Spotify."
        case .missingAuthCode:
            return "Spotify không trả về mã xác thực. Hãy kiểm tra lại Redirect URI \"vybe://callback\"."
        case let .tokenExchangeFailed(msg):
            return "Xác thực Spotify thất bại: \(msg)"
        case .missingRefreshToken:
            return "Phiên Spotify đã hết hạn. Vui lòng đăng nhập lại."
        }
    }
}

/// Official Spotify Authorization Code Flow with PKCE (RFC 7636) using Apple's native
/// `CryptoKit` + `ASWebAuthenticationSession` (zero client secret needed on iOS).
@MainActor
final class SpotifyAuthManager: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = SpotifyAuthManager()

    static let callbackScheme = "vybe"
    static let redirectURI = "vybe://callback"
    static let savedClientIdKey = "vybe.spotify.clientId"

    static let scopes: [String] = [
        "user-read-private",
        "user-read-email",
        "user-library-read",
        "user-library-modify",
        "user-top-read",
        "user-read-recently-played",
        "user-follow-read",
        "playlist-read-private",
        "playlist-read-collaborative",
        "playlist-modify-public",
        "playlist-modify-private"
    ]

    private var activeWebSession: ASWebAuthenticationSession?

    var savedClientId: String {
        get { UserDefaults.standard.string(forKey: Self.savedClientIdKey) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.savedClientIdKey) }
    }

    // MARK: - PKCE Helpers (pure & unit-testable)

    nonisolated static func generateCodeVerifier(byteCount: Int = 64) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return base64URLEncode(Data(bytes))
    }

    nonisolated static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLEncode(Data(digest))
    }

    nonisolated static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    nonisolated static func buildAuthorizeURL(clientId: String, codeChallenge: String, state: String) -> URL? {
        var comps = URLComponents(string: "https://accounts.spotify.com/authorize")
        comps?.queryItems = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " "))
        ]
        return comps?.url
    }

    // MARK: - Interactive Login

    func signIn(clientId rawClientId: String) async throws -> SpotifySession {
        let clientId = rawClientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clientId.count >= 16 else {
            throw SpotifyAuthError.invalidClientId
        }
        savedClientId = clientId

        let verifier = Self.generateCodeVerifier()
        let challenge = Self.codeChallenge(for: verifier)
        let state = Self.generateCodeVerifier(byteCount: 16)

        guard let authURL = Self.buildAuthorizeURL(clientId: clientId, codeChallenge: challenge, state: state) else {
            throw SpotifyAuthError.invalidAuthURL
        }

        let callbackURL: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: authURL,
                callbackURLScheme: Self.callbackScheme
            ) { [weak self] url, error in
                self?.activeWebSession = nil
                if let error {
                    let ns = error as NSError
                    if ns.domain == ASWebAuthenticationSessionErrorDomain &&
                        ns.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                        continuation.resume(throwing: SpotifyAuthError.cancelled)
                    } else {
                        continuation.resume(throwing: error)
                    }
                    return
                }
                guard let url else {
                    continuation.resume(throwing: SpotifyAuthError.missingAuthCode)
                    return
                }
                continuation.resume(returning: url)
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.activeWebSession = session
            session.start()
        }

        let comps = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)
        if let err = comps?.queryItems?.first(where: { $0.name == "error" })?.value {
            throw SpotifyAuthError.tokenExchangeFailed(err)
        }
        guard let code = comps?.queryItems?.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw SpotifyAuthError.missingAuthCode
        }

        return try await Self.exchangeCodeForToken(clientId: clientId, code: code, verifier: verifier)
    }

    // MARK: - Token Exchange & Silent Refresh

    nonisolated static func exchangeCodeForToken(
        clientId: String,
        code: String,
        verifier: String
    ) async throws -> SpotifySession {
        let params: [String: String] = [
            "client_id": clientId,
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirectURI,
            "code_verifier": verifier
        ]
        return try await requestToken(clientId: clientId, formParams: params, existingRefreshToken: nil)
    }

    nonisolated static func refreshSession(_ session: SpotifySession) async throws -> SpotifySession {
        guard let refreshToken = session.refreshToken, !refreshToken.isEmpty else {
            throw SpotifyAuthError.missingRefreshToken
        }
        let params: [String: String] = [
            "client_id": session.clientId,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken
        ]
        var refreshed = try await requestToken(
            clientId: session.clientId,
            formParams: params,
            existingRefreshToken: refreshToken
        )
        refreshed.accountName = session.accountName
        refreshed.accountAvatarURL = session.accountAvatarURL
        refreshed.market = session.market
        refreshed.product = session.product
        return refreshed
    }

    private nonisolated static func requestToken(
        clientId: String,
        formParams: [String: String],
        existingRefreshToken: String?
    ) async throws -> SpotifySession {
        guard let url = URL(string: "https://accounts.spotify.com/api/token") else {
            throw SpotifyAuthError.invalidAuthURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formEncode(formParams).data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]

        guard (200..<300).contains(status),
              let accessToken = json["access_token"] as? String,
              !accessToken.isEmpty else {
            let desc = (json["error_description"] as? String)
                ?? (json["error"] as? String)
                ?? "HTTP \(status)"
            throw SpotifyAuthError.tokenExchangeFailed(desc)
        }

        let expiresIn = (json["expires_in"] as? Double)
            ?? Double(json["expires_in"] as? Int ?? 3600)
        let newRefresh = (json["refresh_token"] as? String) ?? existingRefreshToken

        return SpotifySession(
            clientId: clientId,
            accessToken: accessToken,
            refreshToken: newRefresh,
            expiresAt: Date().addingTimeInterval(max(60, expiresIn))
        )
    }

    private nonisolated static func formEncode(_ params: [String: String]) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=?/")
        return params
            .map { key, value in
                let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
                let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
                return "\(k)=\(v)"
            }
            .joined(separator: "&")
    }

    // MARK: - ASWebAuthenticationPresentationContextProviding

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let active = scenes.first(where: { $0.activationState == .foregroundActive }),
           let key = active.windows.first(where: { $0.isKeyWindow }) {
            return key
        }
        if let firstWindow = scenes.first?.windows.first {
            return firstWindow
        }
        return ASPresentationAnchor()
    }
}
