import Foundation
import Observation

/// Generates personalized Home shelves and multiple auto-curated genre Mix playlists
/// (e.g. V-Pop Mix, Ballad Mix, Anime/OST Mix, Rap Mix, Artist Mix) from local listening history.
@Observable
@MainActor
final class RecommendationEngine {
    static let shared = RecommendationEngine()

    private(set) var autoPlaylists: [AutoPlaylist] = []
    private(set) var personalizedShelves: [PersonalizedTrackShelf] = []
    private(set) var isGenerating: Bool = false

    private var lastBuiltHistoryVersion: Int = -1
    private var lastBuiltAt: Date = .distantPast
    private var buildTask: Task<Void, Never>?

    func playlist(id: String) -> AutoPlaylist? {
        autoPlaylists.first(where: { $0.id == id })
    }

    func refreshIfNeeded(force: Bool = false) {
        let history = ListeningHistoryStore.shared
        guard !history.entries.isEmpty else {
            autoPlaylists = []
            personalizedShelves = []
            return
        }
        let elapsed = Date().timeIntervalSince(lastBuiltAt)
        if !force && history.historyVersion == lastBuiltHistoryVersion && !autoPlaylists.isEmpty {
            return
        }
        if !force && elapsed < 15 && !autoPlaylists.isEmpty {
            return
        }

        buildTask?.cancel()
        buildTask = Task { [weak self] in
            await self?.buildRecommendations()
        }
    }

    private func buildRecommendations() async {
        let history = ListeningHistoryStore.shared
        let hideExplicit = SettingsStore.shared.hideExplicit
        let recent = history.recentTracks(limit: 12)
        let topTracks = history.topTracks(limit: 8)
        let topArtists = history.topArtists(limit: 3)
        let topGenres = history.topGenres(limit: 5)

        guard !recent.isEmpty else { return }
        isGenerating = true
        defer { isGenerating = false }

        let filterTrack: (Track) -> Bool = { !hideExplicit || !$0.isExplicit }

        // 1. Fetch radio seeds in parallel for the latest track + top tracks
        let radioSeeds = Self.deduplicateTracks(Array((recent.prefix(2) + topTracks.prefix(3)))).prefix(4)
        var radioByVideoId: [String: [Track]] = [:]

        await withTaskGroup(of: (String, [Track]).self) { group in
            for seed in radioSeeds {
                group.addTask {
                    let tracks = (try? await InnerTubeClient.shared.fetchRadio(videoId: seed.id, limit: 22)) ?? []
                    return (seed.id, tracks)
                }
            }
            for await (seedId, tracks) in group {
                radioByVideoId[seedId] = tracks.filter(filterTrack)
            }
        }
        if Task.isCancelled { return }

        // 2. Fetch genre-matched tracks in parallel for every genre in user's listening history
        let targetGenres: [(genre: MusicGenre, seeds: [Track])] = topGenres.prefix(4).map { ($0.genre, $0.seeds) }
        var genrePool: [MusicGenre: [Track]] = [:]

        await withTaskGroup(of: (MusicGenre, [Track]).self) { group in
            for item in targetGenres {
                group.addTask {
                    var collected: [Track] = []
                    if let seed = item.seeds.first,
                       let radio = try? await InnerTubeClient.shared.fetchRadio(videoId: seed.id, limit: 16) {
                        collected.append(contentsOf: radio)
                    }
                    if let searched = try? await InnerTubeClient.shared.searchSongsOnly(query: item.genre.searchQuery) {
                        collected.append(contentsOf: searched)
                    }
                    return (item.genre, collected)
                }
            }
            for await (genre, tracks) in group {
                genrePool[genre] = tracks.filter(filterTrack)
            }
        }
        if Task.isCancelled { return }

        // 3. Build multiple distinct AutoPlaylists (Genre Mixes + Artist Mix + Discovery Mix)
        var builtPlaylists: [AutoPlaylist] = []

        for item in targetGenres {
            let pool = genrePool[item.genre] ?? []
            let combined = Self.deduplicateTracks(Array(item.seeds.prefix(3)) + pool)
            guard combined.count >= 4 else { continue }
            let artistNames = Self.featuredArtistSummary(from: combined)
            builtPlaylists.append(
                AutoPlaylist(
                    id: "genre-\(item.genre.rawValue)",
                    title: item.genre.mixTitle,
                    subtitle: artistNames.isEmpty ? "Tổng hợp \(item.genre.rawValue) theo gu nghe của bạn" : artistNames,
                    genre: item.genre,
                    seedLabel: "Tự động tạo từ lịch sử nghe \(item.genre.rawValue)",
                    tracks: Array(combined.prefix(25))
                )
            )
        }

        if let favArtist = topArtists.first {
            let radio = radioByVideoId[favArtist.seedTrack.id] ?? []
            let artistTracks = Self.deduplicateTracks([favArtist.seedTrack] + radio)
            if artistTracks.count >= 4 {
                builtPlaylists.append(
                    AutoPlaylist(
                        id: "artist-\(favArtist.name.lowercased())",
                        title: "Mix \(favArtist.name)",
                        subtitle: Self.featuredArtistSummary(from: artistTracks),
                        genre: ListeningHistoryStore.detectGenres(for: favArtist.seedTrack).first,
                        seedLabel: "Tương tự các bài của \(favArtist.name)",
                        tracks: Array(artistTracks.prefix(25))
                    )
                )
            }
        }

        // Always include a blended "Khám phá mới cho bạn" Mix combining unseen radio songs across all seeds
        let playedIds = Set(history.entries.prefix(20).map(\.track.id))
        let allRadioTracks = Self.deduplicateTracks(radioSeeds.flatMap { radioByVideoId[$0.id] ?? [] })
        let freshDiscovery = allRadioTracks.filter { !playedIds.contains($0.id) }
        let discoveryList = freshDiscovery.count >= 6 ? freshDiscovery : allRadioTracks
        if discoveryList.count >= 4 {
            builtPlaylists.append(
                AutoPlaylist(
                    id: "discovery-daily",
                    title: "Khám phá cho bạn",
                    subtitle: "Bài hát mới tương tự gu nghe gần đây",
                    genre: nil,
                    seedLabel: "Cập nhật tự động theo lịch sử nghe của bạn",
                    tracks: Array(discoveryList.prefix(25))
                )
            )
        }

        // 4. Build multiple personalized track shelves for Trang chủ
        var shelves: [PersonalizedTrackShelf] = []

        if let latest = recent.first {
            let similar = Self.deduplicateTracks((radioByVideoId[latest.id] ?? []).filter { $0.id != latest.id })
            if !similar.isEmpty {
                shelves.append(
                    PersonalizedTrackShelf(
                        id: "similar-latest-\(latest.id)",
                        title: "Tương tự như \(latest.title)",
                        subtitle: "Đề xuất dựa trên bài bạn vừa nghe",
                        tracks: Array(similar.prefix(16))
                    )
                )
            }
        }

        if let topArtist = topArtists.first {
            let artistSimilar = Self.deduplicateTracks(
                (radioByVideoId[topArtist.seedTrack.id] ?? []).filter { $0.id != topArtist.seedTrack.id }
            )
            if !artistSimilar.isEmpty {
                shelves.append(
                    PersonalizedTrackShelf(
                        id: "because-artist-\(topArtist.name)",
                        title: "Vì bạn hay nghe \(topArtist.name)",
                        subtitle: "Các bài hát có giai điệu tương đồng",
                        tracks: Array(artistSimilar.prefix(16))
                    )
                )
            }
        }

        if let mainGenre = targetGenres.first,
           let pool = genrePool[mainGenre.genre] {
            let freshGenre = Self.deduplicateTracks(pool.filter { !playedIds.contains($0.id) })
            let pick = freshGenre.count >= 4 ? freshGenre : Self.deduplicateTracks(pool)
            if !pick.isEmpty {
                shelves.append(
                    PersonalizedTrackShelf(
                        id: "more-genre-\(mainGenre.genre.rawValue)",
                        title: "Thêm nhạc \(mainGenre.genre.rawValue) cho bạn",
                        subtitle: "Chọn lọc theo thể loại bạn nghe nhiều nhất",
                        tracks: Array(pick.prefix(16))
                    )
                )
            }
        }

        if let secondGenre = targetGenres.dropFirst().first,
           let pool = genrePool[secondGenre.genre] {
            let pick = Self.deduplicateTracks(pool)
            if !pick.isEmpty {
                shelves.append(
                    PersonalizedTrackShelf(
                        id: "more-genre-\(secondGenre.genre.rawValue)",
                        title: "Đổi gió với \(secondGenre.genre.rawValue)",
                        subtitle: "Đề xuất theo gu nhạc của bạn",
                        tracks: Array(pick.prefix(16))
                    )
                )
            }
        }

        self.autoPlaylists = builtPlaylists
        self.personalizedShelves = shelves
        self.lastBuiltHistoryVersion = history.historyVersion
        self.lastBuiltAt = Date()
    }

    nonisolated static func deduplicateTracks<S: Sequence>(_ tracks: S) -> [Track] where S.Element == Track {
        var seen = Set<String>()
        var out: [Track] = []
        for t in tracks where !t.id.isEmpty {
            if seen.insert(t.id).inserted {
                out.append(t)
            }
        }
        return out
    }

    private static func featuredArtistSummary(from tracks: [Track]) -> String {
        var seen = Set<String>()
        var names: [String] = []
        for t in tracks {
            let name = t.artists.first?.name ?? t.artistLine
            guard !name.isEmpty, name != "Nghệ sĩ không rõ", name != "Unknown Artist" else { continue }
            if seen.insert(name.lowercased()).inserted {
                names.append(name)
                if names.count == 3 { break }
            }
        }
        return names.isEmpty ? "" : names.joined(separator: ", ") + " và nhiều nghệ sĩ khác"
    }
}
