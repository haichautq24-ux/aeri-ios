import Foundation
import Observation

/// Persistent search history storing songs the user actually tapped while searching.
@Observable
@MainActor
final class SearchHistoryStore {
    static let shared = SearchHistoryStore()

    private(set) var recentTracks: [Track] = []

    private let fileURL: URL
    private let maxCount = 30

    init() {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let dir = appSupport.appendingPathComponent("Aeri", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("search_history.json")
        load()
    }

    func recordTappedSong(_ track: Track) {
        recentTracks = Self.updatedHistory(recentTracks, with: track, maxCount: maxCount)
        save()
    }

    func removeSong(id: String) {
        recentTracks.removeAll { $0.id == id }
        save()
    }

    func clearAll() {
        recentTracks.removeAll()
        save()
    }

    nonisolated static func updatedHistory(_ existing: [Track], with track: Track, maxCount: Int = 30) -> [Track] {
        var next = existing.filter { $0.id != track.id }
        next.insert(track, at: 0)
        if next.count > maxCount {
            next = Array(next.prefix(maxCount))
        }
        return next
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([Track].self, from: data) else {
            return
        }
        recentTracks = decoded
    }

    private func save() {
        let snapshot = recentTracks
        let targetURL = fileURL
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: targetURL, options: .atomic)
            }
        }
    }
}
