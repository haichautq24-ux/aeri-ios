import Foundation
import Security

enum KeychainStore {
    private static let service = "app.aerimusic.ios.session"
    private static let account = "google_session"
    private static let spotifyAccount = "spotify_session"

    static func saveSession(_ session: GoogleSession) {
        saveCodable(session, account: account)
    }

    static func loadSession() -> GoogleSession? {
        loadCodable(GoogleSession.self, account: account)
    }

    static func deleteSession() {
        delete(account: account)
    }

    static func saveSpotifySession(_ session: SpotifySession) {
        saveCodable(session, account: spotifyAccount)
    }

    static func loadSpotifySession() -> SpotifySession? {
        loadCodable(SpotifySession.self, account: spotifyAccount)
    }

    static func deleteSpotifySession() {
        delete(account: spotifyAccount)
    }

    private static func saveCodable<T: Encodable>(_ value: T, account: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        delete(account: account)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            kSecValueData as String: data
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private static func loadCodable<T: Decodable>(_ type: T.Type, account: String) -> T? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
