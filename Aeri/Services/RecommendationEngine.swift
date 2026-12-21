import Foundation
import Observation

/// Generates personalized Home shelves and multiple auto-curated genre Mix playlists
/// with strict cross-playlist deduplication.
/// Refresh policy: generates new recommendations ONLY on a fresh app launch
/// (after the user closes and reopens the app), never reshuffling mid-session.
@Observable
@MainActor
final class RecommendationEngine {
    static let shared = RecommendationEngine()

    private(set) var autoPlaylists: [AutoPlaylist] = []
    private(set) var personalizedShelves: [PersonalizedTrackShelf] = []
    private(set) var isGenerating: Bool = false

    /// Locked to `true` once recommendations have been generated for the current app launch.
    /// Closing and reopening the app resets this in-memory flag and builds fresh recommendations
    /// from the updated listening history.
    private var hasGeneratedForCurrentLaunch: Bool = false
    private var buildTask: Task<Void, Never>?

    func playlist(id: String) -> AutoPlaylist? {
        autoPlaylists.first(where: { $0.id == id })
    }

    /// Generates recommendations once per app launch.
    /// Does nothing if recommendations were already built during this launch,
    /// unless `allowIfEmpty` is true and no playlists exist yet (e.g. right after first Google login).
    func loadForAppLaunchIfNeeded(allowIfEmpty: Bool = false) {
        let history = ListeningHistoryStore.shared
        guard !history.entries.isEmpty else {
            autoPlaylists = []
            personalizedShelves = []
            return
        }

        if hasGeneratedForCurrentLaunch {
            if !(allowIfEmpty && autoPlaylists.isEmpty) {
                return
            }
        }
        guard !isGenerating else { return }

        hasGeneratedForCurrentLaunch = true
        buildTask?.cancel()
        buildTask = Task { [weak self] in
            await self?.buildRecommendations()
        }
    }

    /// Clears cached recommendations (e.g. when user clears listening history).
    func clearRecommendations() {
        buildTask?.cancel()
        autoPlaylists = []
        personalizedShelves = []
        hasGeneratedForCurrentLaunch = false
    }

    private func buildRecommendations() async {
        let history = ListeningHistoryStore.shared
        let hideExplicit = SettingsStore.shared.hideExplicit
        let recent = history.recentTracks(limit: 12)
        let topTracks = history.topTracks(limit: 10)
        let topArtists = history.topArtists(limit: 3)
        let topGenres = history.topGenres(limit: 5)

        guard !recent.isEmpty else { return }
        isGenerating = true
        defer { isGenerating = false }

        let filterTrack: (Track) -> Bool = { !hideExplicit || !$0.isExplicit }

        // 1. Fetch radio seeds in parallel for latest + top tracks
        let radioSeeds = Self.deduplicateTracks(Array(recent.prefix(2)) + Array(topTracks.prefix(4))).prefix(5)
        var radioByVideoId: [String: [Track]] = [:]

        await withTaskGroup(of: (String, [Track]).self) { group in
            for seed in radioSeeds {
                group.addTask {
                    let tracks = (try? await InnerTubeClient.shared.fetchRadio(videoId: seed.id, limit: 25)) ?? []
                    return (seed.id, tracks)
                }
            }
            for await (seedId, tracks) in group {
                radioByVideoId[seedId] = tracks.filter(filterTrack)
            }
        }
        if Task.isCancelled { return }

        // 2. Fetch distinct genre pools in parallel (each genre uses its own seed + genre search)
        let targetGenres: [(genre: MusicGenre, seeds: [Track])] = topGenres.prefix(4).map { ($0.genre, $0.seeds) }
        var genrePool: [MusicGenre: [Track]] = [:]

        await withTaskGroup(of: (MusicGenre, [Track]).self) { group in
            for (idx, item) in targetGenres.enumerated() {
                group.addTask {
                    var collected: [Track] = []
                    // Pick a distinct seed track when multiple seeds exist so two genres don't share the same radio
                    let chosenSeed = item.seeds.indices.contains(idx % max(item.seeds.count, 1))
                        ? item.seeds[idx % item.seeds.count]
                        : item.seeds.first
                    if let seed = chosenSeed,
                       let radio = try? await InnerTubeClient.shared.fetchRadio(videoId: seed.id, limit: 20) {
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

        // 3. Prepare candidate playlists and allocate strictly non-overlapping tracks across them
        var candidates: [PlaylistCandidate] = []

        for item in targetGenres {
            let pool = genrePool[item.genre] ?? []
            let combined = Self.deduplicateTracks(Array(item.seeds.prefix(2)) + pool)
            guard !combined.isEmpty else { continue }
            candidates.append(
                PlaylistCandidate(
                    id: "genre-\(item.genre.rawValue)",
                    title: item.genre.mixTitle,
                    genre: item.genre,
                    seedLabel: "Tự động tạo từ lịch sử nghe \(item.genre.rawValue)",
                    fallbackSubtitle: "Tổng hợp \(item.genre.rawValue) theo gu nghe của bạn",
                    pool: combined
                )
            )
        }

        if let favArtist = topArtists.first {
            let radio = radioByVideoId[favArtist.seedTrack.id] ?? []
            let artistPool = Self.deduplicateTracks([favArtist.seedTrack] + radio)
            if !artistPool.isEmpty {
                candidates.append(
                    PlaylistCandidate(
                        id: "artist-\(favArtist.name.lowercased())",
                        title: "Mix \(favArtist.name)",
                        genre: ListeningHistoryStore.detectGenres(for: favArtist.seedTrack).first,
                        seedLabel: "Tương tự các bài của \(favArtist.name)",
                        fallbackSubtitle: "Tuyển tập bài hát tương đồng với \(favArtist.name)",
                        pool: artistPool
                    )
                )
            }
        }

        let playedIds = Set(history.entries.prefix(20).map(\.track.id))
        let allRadioTracks = Self.deduplicateTracks(radioSeeds.flatMap { radioByVideoId[$0.id] ?? [] })
        let freshDiscovery = allRadioTracks.filter { !playedIds.contains($0.id) }
        let discoveryPool = freshDiscovery.count >= 8 ? freshDiscovery : allRadioTracks
        if !discoveryPool.isEmpty {
            candidates.append(
                PlaylistCandidate(
                    id: "discovery-daily",
                    title: "Khám phá cho bạn",
                    genre: nil,
                    seedLabel: "Cập nhật mỗi khi mở lại ứng dụng",
                    fallbackSubtitle: "Bài hát mới tương tự gu nghe gần đây",
                    pool: discoveryPool
                )
            )
        }

        let builtPlaylists = Self.allocateDistinctPlaylists(candidates: candidates, targetCount: 20, minCount: 6)

        // 4. Build personalized track shelves (also minimizing overlap across shelves)
        var usedInShelves = Set<String>()
        var shelves: [PersonalizedTrackShelf] = []

        func takeUnique(_ source: [Track], excluding: Set<String> = [], limit: Int = 16) -> [Track] {
            let dedup = Self.deduplicateTracks(source).filter { !excluding.contains($0.id) }
            let strictlyFresh = dedup.filter { !usedInShelves.contains($0.id) }
            let picked: [Track]
            if strictlyFresh.count >= 6 {
                picked = Array(strictlyFresh.prefix(limit))
            } else {
                picked = Array(Self.deduplicateTracks(strictlyFresh + dedup).prefix(limit))
            }
            usedInShelves.formUnion(picked.map(\.id))
            return picked
        }

        if let latest = recent.first {
            let similar = takeUnique(radioByVideoId[latest.id] ?? [], excluding: [latest.id])
            if !similar.isEmpty {
                shelves.append(
                    PersonalizedTrackShelf(
                        id: "similar-latest-\(latest.id)",
                        title: "Tương tự như \(latest.title)",
                        subtitle: "Đề xuất dựa trên bài bạn vừa nghe",
                        tracks: similar
                    )
                )
            }
        }

        if let topArtist = topArtists.first {
            let artistSimilar = takeUnique(radioByVideoId[topArtist.seedTrack.id] ?? [], excluding: [topArtist.seedTrack.id])
            if !artistSimilar.isEmpty {
                shelves.append(
                    PersonalizedTrackShelf(
                        id: "because-artist-\(topArtist.name)",
                        title: "Vì bạn hay nghe \(topArtist.name)",
                        subtitle: "Các bài hát có giai điệu tương đồng",
                        tracks: artistSimilar
                    )
                )
            }
        }

        if let mainGenre = targetGenres.first, let pool = genrePool[mainGenre.genre] {
            let pick = takeUnique(pool, excluding: playedIds)
            if !pick.isEmpty {
                shelves.append(
                    PersonalizedTrackShelf(
                        id: "more-genre-\(mainGenre.genre.rawValue)",
                        title: "Thêm nhạc \(mainGenre.genre.rawValue) cho bạn",
                        subtitle: "Chọn lọc theo thể loại bạn nghe nhiều nhất",
                        tracks: pick
                    )
                )
            }
        }

        if let secondGenre = targetGenres.dropFirst().first, let pool = genrePool[secondGenre.genre] {
            let pick = takeUnique(pool)
            if !pick.isEmpty {
                shelves.append(
                    PersonalizedTrackShelf(
                        id: "more-genre-\(secondGenre.genre.rawValue)",
                        title: "Đổi gió với \(secondGenre.genre.rawValue)",
                        subtitle: "Đề xuất theo gu nhạc của bạn",
                        tracks: pick
                    )
                )
            }
        }

        self.autoPlaylists = builtPlaylists
        self.personalizedShelves = shelves
    }

    // MARK: - Spotify-Style Next-Song Recommendation Engine (Remix & Cover Inclusive)

    /// Builds a Spotify-style Up Next queue from a seed track (including songs played from Search).
    /// Deliberately preserves remixes, covers, acoustic, and live versions without filtering them out.
    func fetchSpotifyStyleNextTracks(
        for seed: Track,
        excluding existingIds: Set<String> = [],
        dislikedIds: Set<String> = []
    ) async -> [Track] {
        let hideExplicit = SettingsStore.shared.hideExplicit
        let history = ListeningHistoryStore.shared
        let recentIds = Set(history.recentTracks(limit: 25).map(\.id))
        let preferredGenres = Set(history.topGenres(limit: 4).map(\.genre))
        let seedGenres = ListeningHistoryStore.detectGenres(for: seed)

        let primaryArtist = seed.artists.first?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let expansionQuery: String
        if !primaryArtist.isEmpty, primaryArtist != "Nghệ sĩ không rõ", primaryArtist != "Unknown Artist" {
            if let genre = seedGenres.first {
                expansionQuery = "\(primaryArtist) \(genre.rawValue)"
            } else {
                expansionQuery = "\(primaryArtist) \(seed.title)"
            }
        } else {
            expansionQuery = seed.title
        }

        async let radioTask: [Track] = (try? await InnerTubeClient.shared.fetchRadio(videoId: seed.id, limit: 25)) ?? []
        async let expandedTask: [Track] = (try? await InnerTubeClient.shared.searchAllAudioCandidates(query: expansionQuery)) ?? []

        let radioRaw = await radioTask
        let expandedRaw = await expandedTask

        let radio = hideExplicit ? radioRaw.filter { !$0.isExplicit } : radioRaw
        let expanded = hideExplicit ? expandedRaw.filter { !$0.isExplicit } : expandedRaw

        return Self.rankSpotifyStyleQueue(
            seed: seed,
            radioTracks: radio,
            expandedTracks: expanded,
            recentHistoryIds: recentIds,
            preferredGenres: preferredGenres,
            excluding: existingIds,
            dislikedIds: dislikedIds,
            limit: 20
        )
    }

    /// Pure Spotify-style candidate ranker:
    /// 1) Never filters out remixes, covers, live, or acoustic edits.
    /// 2) Combines collaborative radio order + expanded audio search consensus + genre/vibe affinity + freshness decay.
    /// 3) Enforces artist diversity so consecutive Up Next songs avoid repeating the same artist when alternatives exist.
    nonisolated static func rankSpotifyStyleQueue(
        seed: Track,
        radioTracks: [Track],
        expandedTracks: [Track],
        recentHistoryIds: Set<String>,
        preferredGenres: Set<MusicGenre>,
        excluding: Set<String>,
        dislikedIds: Set<String>,
        limit: Int = 20
    ) -> [Track] {
        let blocked = excluding.union(dislikedIds).union([seed.id])
        let seedGenres = Set(ListeningHistoryStore.detectGenres(for: seed))
        let seedIsRemixOrCover = isRemixOrCoverVariant(seed.title)

        var tracksById: [String: Track] = [:]
        var scores: [String: Double] = [:]
        var inRadio = Set<String>()

        for (idx, track) in radioTracks.enumerated() where !track.id.isEmpty && !blocked.contains(track.id) {
            if tracksById[track.id] == nil {
                tracksById[track.id] = track
                scores[track.id] = max(35.0, 100.0 - Double(idx) * 2.4)
                inRadio.insert(track.id)
            }
        }

        for (idx, track) in expandedTracks.enumerated() where !track.id.isEmpty && !blocked.contains(track.id) {
            if inRadio.contains(track.id) {
                // Appears in both collaborative radio and expanded search -> strong relevance boost
                scores[track.id, default: 0] += 18.0
            } else if tracksById[track.id] == nil {
                tracksById[track.id] = track
                scores[track.id] = max(25.0, 72.0 - Double(idx) * 1.8)
            }
        }

        guard !tracksById.isEmpty else { return [] }

        // Apply vibe/genre affinity and soft recency decay (never drop remixes/covers)
        for (id, track) in tracksById {
            var score = scores[id] ?? 0
            let trackGenres = Set(ListeningHistoryStore.detectGenres(for: track))
            let seedOverlap = trackGenres.intersection(seedGenres).count
            score += Double(min(seedOverlap, 2)) * 10.0

            let tasteOverlap = trackGenres.intersection(preferredGenres).count
            score += Double(min(tasteOverlap, 2)) * 6.0

            if seedIsRemixOrCover && isRemixOrCoverVariant(track.title) {
                score += 8.0
            }
            if recentHistoryIds.contains(id) {
                score -= 14.0
            }
            scores[id] = score
        }

        // Greedy Spotify-style artist separation selection
        var remaining = tracksById.values.sorted { a, b in
            let sa = scores[a.id] ?? 0
            let sb = scores[b.id] ?? 0
            if sa != sb { return sa > sb }
            return a.id < b.id
        }

        var selected: [Track] = []
        var recentArtists: [String] = [normalizedPrimaryArtist(seed)].filter { !$0.isEmpty }

        while selected.count < limit && !remaining.isEmpty {
            let window2 = Set(recentArtists.suffix(2))
            let lastArtist = recentArtists.last

            let pickIndex: Int
            if let idx = remaining.firstIndex(where: {
                let artist = normalizedPrimaryArtist($0)
                return artist.isEmpty || !window2.contains(artist)
            }) {
                pickIndex = idx
            } else if let lastArtist, let idx = remaining.firstIndex(where: {
                normalizedPrimaryArtist($0) != lastArtist
            }) {
                pickIndex = idx
            } else {
                pickIndex = 0
            }

            let chosen = remaining.remove(at: pickIndex)
            selected.append(chosen)
            let artist = normalizedPrimaryArtist(chosen)
            if !artist.isEmpty {
                recentArtists.append(artist)
            }
        }

        return selected
    }

    nonisolated private static func normalizedPrimaryArtist(_ track: Track) -> String {
        let raw = (track.artists.first?.name ?? track.artistLine)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if raw.isEmpty || raw == "nghệ sĩ không rõ" || raw == "unknown artist" {
            return ""
        }
        return raw
    }

    nonisolated private static func isRemixOrCoverVariant(_ title: String) -> Bool {
        let lower = title.lowercased()
        let markers = ["remix", "cover", "lofi", "lo-fi", "sped up", "slowed", "mashup", "acoustic", "live", "mix", "drill", "vinahouse"]
        return markers.contains { lower.contains($0) }
    }

    // MARK: - Cross-Playlist Exclusive Track Allocator

    struct PlaylistCandidate: Sendable {
        let id: String
        let title: String
        let genre: MusicGenre?
        let seedLabel: String
        let fallbackSubtitle: String
        let pool: [Track]
    }

    /// Allocates tracks across candidate playlists using round-robin exclusive claims first
    /// so every Mix gets unique songs with zero overlap whenever possible, falling back to
    /// least-used tracks only if a playlist would otherwise fall below `minCount`.
    nonisolated static func allocateDistinctPlaylists(
        candidates: [PlaylistCandidate],
        targetCount: Int = 20,
        minCount: Int = 6
    ) -> [AutoPlaylist] {
        guard !candidates.isEmpty else { return [] }

        var allocated = [[Track]](repeating: [], count: candidates.count)
        var cursors = [Int](repeating: 0, count: candidates.count)
        var globalUsageCount: [String: Int] = [:]

        // Pass 1: Round-robin strict exclusivity — each playlist claims 1 unseen track per round
        // so earlier playlists cannot starve later playlists of shared genre tracks.
        var madeProgress = true
        while madeProgress {
            madeProgress = false
            for idx in candidates.indices {
                guard allocated[idx].count < targetCount else { continue }
                let pool = candidates[idx].pool
                while cursors[idx] < pool.count {
                    let track = pool[cursors[idx]]
                    cursors[idx] += 1
                    if globalUsageCount[track.id, default: 0] == 0 {
                        allocated[idx].append(track)
                        globalUsageCount[track.id] = 1
                        madeProgress = true
                        break
                    }
                }
            }
        }

        // Pass 2: Minimal-overlap top-up ONLY for playlists that still have fewer than `minCount` tracks
        for idx in candidates.indices where allocated[idx].count < minCount {
            let existingIds = Set(allocated[idx].map(\.id))
            let extras = candidates[idx].pool
                .filter { !existingIds.contains($0.id) }
                .sorted { globalUsageCount[$0.id, default: 0] < globalUsageCount[$1.id, default: 0] }

            for track in extras {
                allocated[idx].append(track)
                globalUsageCount[track.id, default: 0] += 1
                if allocated[idx].count >= minCount { break }
            }
        }

        return candidates.indices.compactMap { idx in
            let tracks = allocated[idx]
            guard tracks.count >= 4 else { return nil }
            let c = candidates[idx]
            let artists = featuredArtistSummary(from: tracks)
            return AutoPlaylist(
                id: c.id,
                title: c.title,
                subtitle: artists.isEmpty ? c.fallbackSubtitle : artists,
                genre: c.genre,
                seedLabel: c.seedLabel,
                tracks: tracks
            )
        }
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

    nonisolated private static func featuredArtistSummary(from tracks: [Track]) -> String {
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
