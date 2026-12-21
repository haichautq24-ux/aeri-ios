import Foundation
import Observation

/// Persistent local listening history with genre & artist affinity profiling for Home recommendations.
@Observable
@MainActor
final class ListeningHistoryStore {
    static let shared = ListeningHistoryStore()

    private(set) var entries: [HistoryEntry] = []
    private(set) var recentItems: [RecentPlayedItem] = []
    private(set) var historyVersion: Int = 0

    private let fileURL: URL
    private let recentItemsURL: URL
    private let maxEntries = 500
    private let maxRecentItems = 24

    init() {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let dir = appSupport.appendingPathComponent("Aeri", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("listening_history.json")
        self.recentItemsURL = dir.appendingPathComponent("recent_items.json")
        load()
    }

    func recordPlay(track: Track, sourcePlaylist: SavedPlaylistRecord? = nil) {
        let genres = Self.detectGenres(for: track)
        let now = Date()

        if let idx = entries.firstIndex(where: { $0.track.id == track.id }) {
            var updated = entries.remove(at: idx)
            updated.playCount += 1
            updated.lastPlayedAt = now
            if updated.genres.isEmpty {
                updated.genres = genres
            }
            entries.insert(updated, at: 0)
        } else {
            let entry = HistoryEntry(
                track: track,
                playCount: 1,
                lastPlayedAt: now,
                totalListenedSeconds: 0,
                genres: genres
            )
            entries.insert(entry, at: 0)
        }

        if entries.count > maxEntries {
            entries = Array(entries.prefix(maxEntries))
        }

        // Context-aware Recently Played: playlist when played inside a playlist, standalone song otherwise
        let recentItem: RecentPlayedItem = sourcePlaylist.map { .playlist($0) } ?? .track(track)
        recentItems = Self.updatedRecentItems(recentItems, with: recentItem, maxCount: maxRecentItems)

        historyVersion += 1
        save()
        saveRecentItems()
    }

    func recentPlaylist(id: String) -> SavedPlaylistRecord? {
        for item in recentItems {
            if case let .playlist(record) = item, record.id == id {
                return record
            }
        }
        return nil
    }

    nonisolated static func updatedRecentItems(
        _ list: [RecentPlayedItem],
        with item: RecentPlayedItem,
        maxCount: Int = 24
    ) -> [RecentPlayedItem] {
        var copy = list
        copy.removeAll { $0.id == item.id }
        copy.insert(item, at: 0)
        if copy.count > maxCount {
            copy = Array(copy.prefix(maxCount))
        }
        return copy
    }

    /// Imports listening history & liked songs from a signed-in Google / YouTube Music account,
    /// preserving order and merging with local plays without losing counts.
    func importAccountHistory(historyTracks: [Track], likedTracks: [Track] = []) {
        let mergedSource = RecommendationEngine.deduplicateTracks(historyTracks + likedTracks.prefix(30))
        guard !mergedSource.isEmpty else { return }

        var byId: [String: HistoryEntry] = Dictionary(uniqueKeysWithValues: entries.map { ($0.track.id, $0) })
        let baseDate = Date()

        for (offset, track) in mergedSource.enumerated() {
            let genres = Self.detectGenres(for: track)
            // Preserve YouTube Music's newest-first recency ordering
            let syntheticDate = baseDate.addingTimeInterval(-Double(offset) * 180.0)
            if var existing = byId[track.id] {
                if existing.genres.isEmpty { existing.genres = genres }
                if existing.playCount < 2 && offset < 20 {
                    existing.playCount += 1
                }
                byId[track.id] = existing
            } else {
                byId[track.id] = HistoryEntry(
                    track: track,
                    playCount: offset < 15 ? 2 : 1,
                    lastPlayedAt: syntheticDate,
                    totalListenedSeconds: Double(track.durationSeconds ?? 180),
                    genres: genres
                )
            }
        }

        entries = Array(
            byId.values
                .sorted { $0.lastPlayedAt > $1.lastPlayedAt }
                .prefix(maxEntries)
        )
        historyVersion += 1
        save()
    }

    func addListenedTime(videoId: String, seconds: Double) {
        guard seconds > 0, let idx = entries.firstIndex(where: { $0.track.id == videoId }) else { return }
        entries[idx].totalListenedSeconds += seconds
        save()
    }

    func removeEntry(videoId: String) {
        entries.removeAll { $0.track.id == videoId }
        historyVersion += 1
        save()
    }

    func clearHistory() {
        entries.removeAll()
        recentItems.removeAll()
        historyVersion += 1
        save()
        saveRecentItems()
    }

    // MARK: - Listening Intelligence Queries

    func recentTracks(limit: Int = 16) -> [Track] {
        Array(entries.prefix(limit).map(\.track))
    }

    func topTracks(limit: Int = 10) -> [Track] {
        let now = Date()
        let scored = entries.map { entry -> (Track, Double) in
            let daysAgo = max(0, now.timeIntervalSince(entry.lastPlayedAt) / 86_400.0)
            let recencyWeight = 1.0 / (1.0 + daysAgo * 0.25)
            let score = Double(entry.playCount) * (1.0 + recencyWeight * 1.5)
            return (entry.track, score)
        }
        return Array(scored.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0))
    }

    func topArtists(limit: Int = 4) -> [(name: String, seedTrack: Track, score: Double)] {
        var map: [String: (name: String, seed: Track, score: Double)] = [:]
        let now = Date()
        for entry in entries {
            let artistName = entry.track.artists.first?.name ?? entry.track.artistLine
            guard !artistName.isEmpty, artistName != "Nghệ sĩ không rõ", artistName != "Unknown Artist" else { continue }
            let key = artistName.lowercased()
            let daysAgo = max(0, now.timeIntervalSince(entry.lastPlayedAt) / 86_400.0)
            let weight = Double(entry.playCount) * (1.0 + 1.0 / (1.0 + daysAgo * 0.2))
            if var existing = map[key] {
                existing.score += weight
                map[key] = existing
            } else {
                map[key] = (artistName, entry.track, weight)
            }
        }
        return Array(map.values.sorted { $0.score > $1.score }.prefix(limit).map { ($0.name, $0.seed, $0.score) })
    }

    func topGenres(limit: Int = 6) -> [(genre: MusicGenre, score: Double, seeds: [Track])] {
        var scores: [MusicGenre: Double] = [:]
        var seeds: [MusicGenre: [Track]] = [:]
        let now = Date()

        for entry in entries {
            let daysAgo = max(0, now.timeIntervalSince(entry.lastPlayedAt) / 86_400.0)
            let weight = Double(entry.playCount) * (1.0 + 1.0 / (1.0 + daysAgo * 0.2))
            let list = entry.genres.isEmpty ? Self.detectGenres(for: entry.track) : entry.genres
            for genre in list {
                scores[genre, default: 0] += weight
                if (seeds[genre]?.count ?? 0) < 5 {
                    seeds[genre, default: []].append(entry.track)
                }
            }
        }

        return scores
            .sorted { $0.value > $1.value }
            .prefix(limit)
            .map { (genre: $0.key, score: $0.value, seeds: seeds[$0.key] ?? []) }
    }

    // MARK: - Heuristic Genre Detection (V-Pop, Ballad, Rap, Anime/OST, K-Pop, Chill/Lo-Fi, Indie, EDM, Rock, Pop)

    nonisolated static func detectGenres(for track: Track) -> [MusicGenre] {
        let combined = "\(track.title) \(track.artistLine) \(track.albumTitle ?? "")".lowercased()
        var found: [MusicGenre] = []

        let hasVietnameseDiacritics = combined.range(
            of: "[ăâđêôơưàáảãạằắẳẵặầấẩẫậèéẻẽẹềếểễệìíỉĩịòóỏõọồốổỗộờớởỡợùúủũụừứửữựỳýỷỹỵ]",
            options: .regularExpression
        ) != nil
        let hasJapanese = combined.range(of: "[\\u{3040}-\\u{30FF}]", options: .regularExpression) != nil
        let hasKorean = combined.range(of: "[\\u{AC00}-\\u{D7AF}]", options: .regularExpression) != nil

        // 1. Anime & Game OST
        let animeKeywords = [
            "ost", "soundtrack", "persona", "atlus", "reload", "anime", "opening", "ending",
            "genshin", "honkai", "nier", "final fantasy", "kenshi yonezu", "yoasobi", "king gnu",
            "ado", "lisa", "eve", "vaundy", "creepy nuts", "mrs. green apple", "shihoko hirata",
            "lotus juice", "lyn", "azumi takahashi", "sawano", "radwimps", "aimyon"
        ]
        if hasJapanese || animeKeywords.contains(where: { combined.contains($0) }) {
            found.append(.animeOST)
        }

        // 2. K-Pop
        let kpopKeywords = [
            "k-pop", "kpop", "bts", "blackpink", "newjeans", "aespa", "twice", "stray kids",
            "seventeen", "bigbang", "g-dragon", "jungkook", "jennie", "babymonster", "le sserafim", "illit"
        ]
        if hasKorean || kpopKeywords.contains(where: { combined.contains($0) }) {
            found.append(.kpop)
        }

        // 3. Rap & Hip-Hop
        let rapKeywords = [
            "rap", "hip-hop", "hip hop", "drill", "trap", "freestyle", "cypher",
            "binz", "hieuthuhai", "negav", "đen", "tlinh", "mck", "low g", "wxrdie",
            "karik", "bray", "obito", "dangrangto", "hngle", "andree", "kendrick", "drake", "eminem", "travis scott", "post malone"
        ]
        if rapKeywords.contains(where: { combined.contains($0) }) {
            found.append(.rapHipHop)
        }

        // 4. Chill & Lo-Fi
        let chillKeywords = ["lofi", "lo-fi", "chill", "study", "beats", "sleep", "thư giãn", "nhẹ nhàng", "ambient"]
        if chillKeywords.contains(where: { combined.contains($0) }) {
            found.append(.chillLofi)
        }

        // 5. Indie & Acoustic
        let indieKeywords = [
            "indie", "acoustic", "unplugged", "guitar", "buitruonglinh", "vũ.", "ngọt", "cá hồi hoang",
            "thịnh suy", "madihu", "marzuz", "trang", "tùng", "chillies", "da lab"
        ]
        if indieKeywords.contains(where: { combined.contains($0) }) {
            found.append(.indieAcoustic)
        }

        // 6. Ballad
        let balladKeywords = [
            "ballad", "buồn", "khóc", "lãng mạn", "tình", "lời hứa", "một đời", "ôm em", "tìm em",
            "anh sai", "giá như", "cơn đau", "kẻ say tình", "lưu niên", "đừng khóc", "hà nhi",
            "khắc việt", "quốc thiên", "lệ quyên", "quân a.p", "bảo anh", "kai đinh", "anh quân",
            "hòa minzy", "trung quân", "bùi anh tuấn", "hương tràm", "mỹ tâm", "phan mạnh quỳnh", "noo phước thịnh", "erik", "đức phúc"
        ]
        if balladKeywords.contains(where: { combined.contains($0) }) {
            found.append(.ballad)
        }

        // 7. EDM & Remix
        let edmKeywords = ["remix", "edm", "vinahouse", "house", "techno", "dubstep", "club", "dj ", "mashup", "mix)"]
        if edmKeywords.contains(where: { combined.contains($0) }) {
            found.append(.edmRemix)
        }

        // 8. Rock
        let rockKeywords = ["rock", "metal", "punk", "linkin park", "coldplay", "imagine dragons", "one ok rock", "bức tường"]
        if rockKeywords.contains(where: { combined.contains($0) }) {
            found.append(.rock)
        }

        // 9. V-Pop
        let vpopArtists = [
            "sơn tùng", "soobin", "quang hùng", "jack", "j97", "min", "grey d", "amee",
            "tinh hà", "say hi", "masked singer", "v-pop", "vpop", "cùng với", "việt nam",
            "hoàng thùy linh", "bích phương", "tăng duy tân", "mono", "wren evans", "phương ly", "rhyder", "captain"
        ]
        if hasVietnameseDiacritics || vpopArtists.contains(where: { combined.contains($0) }) {
            if !found.contains(.vpop) {
                found.insert(.vpop, at: 0)
            }
        }

        if found.isEmpty {
            found.append(.popInternational)
        }
        return Array(found.prefix(2))
    }

    // MARK: - Persistence

    private func load() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            entries = decoded
        }
        if let recentData = try? Data(contentsOf: recentItemsURL),
           let decodedRecent = try? JSONDecoder().decode([RecentPlayedItem].self, from: recentData) {
            recentItems = decodedRecent
        } else if !entries.isEmpty {
            // One-time migration for existing users so Recently Played is populated immediately
            recentItems = entries.prefix(12).map { .track($0.track) }
        }
    }

    private func save() {
        let snapshot = entries
        let targetURL = fileURL
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: targetURL, options: .atomic)
            }
        }
    }

    private func saveRecentItems() {
        let snapshot = recentItems
        let targetURL = recentItemsURL
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: targetURL, options: .atomic)
            }
        }
    }
}
