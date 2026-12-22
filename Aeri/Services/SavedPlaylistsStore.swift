import Foundation
import Observation

/// Stores playlists, albums, and auto-mixes saved to the user's Library (persisted locally + synced to YouTube Music when signed in).
@Observable
@MainActor
final class SavedPlaylistsStore {
    static let shared = SavedPlaylistsStore()

    private(set) var savedPlaylists: [SavedPlaylistRecord] = []

    private let fileURL: URL

    init() {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let dir = appSupport.appendingPathComponent("Aeri", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("saved_playlists.json")
        load()
    }

    func isSaved(id: String) -> Bool {
        savedPlaylists.contains { $0.id == id }
    }

    func playlist(id: String) -> SavedPlaylistRecord? {
        savedPlaylists.first { $0.id == id }
    }

    @discardableResult
    func toggleSave(_ record: SavedPlaylistRecord) async -> Bool {
        let (updated, nowSaved) = Self.toggled(savedPlaylists, record: record)
        savedPlaylists = updated
        save()

        // Sync with Spotify Library when signed in for real Spotify playlists/albums
        if !record.isAutoMix, SessionStore.shared.isSignedIn, SpotifyClient.isSpotifyId(record.id) {
            try? await SpotifyClient.shared.saveCollection(
                id: record.id,
                isAlbum: record.isAlbum,
                save: nowSaved
            )
        }
        return nowSaved
    }

    func remove(id: String) {
        savedPlaylists.removeAll { $0.id == id }
        save()
    }

    nonisolated static func toggled(
        _ list: [SavedPlaylistRecord],
        record: SavedPlaylistRecord
    ) -> (updated: [SavedPlaylistRecord], isNowSaved: Bool) {
        if let idx = list.firstIndex(where: { $0.id == record.id }) {
            var copy = list
            copy.remove(at: idx)
            return (copy, false)
        } else {
            return ([record] + list, true)
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([SavedPlaylistRecord].self, from: data) else {
            return
        }
        savedPlaylists = decoded
    }

    private func save() {
        let snapshot = savedPlaylists
        let targetURL = fileURL
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: targetURL, options: .atomic)
            }
        }
    }
}
