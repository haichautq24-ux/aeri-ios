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
    private(set) var recommendedAlbums: [MediaCard] = []
    private(set) var featuredTrendingPlaylists: [AutoPlaylist] = []
    private(set) var featuredTrendingTracks: [Track] = []
    private(set) var chartPlaylists: [MediaCard] = []
    private(set) var personalizedShelves: [PersonalizedTrackShelf] = []
    private(set) var isGenerating: Bool = false
    private(set) var isLoadingTrending: Bool = false

    /// Locked to `true` once recommendations have been generated for the current app launch.
    /// Closing and reopening the app resets this in-memory flag and builds fresh recommendations
    /// from the updated listening history.
    private var hasGeneratedForCurrentLaunch: Bool = false
    private var loadedTrendingLocale: ContentLocale?
    private var buildTask: Task<Void, Never>?

    func playlist(id: String) -> AutoPlaylist? {
        autoPlaylists.first(where: { $0.id == id })
            ?? featuredTrendingPlaylists.first(where: { $0.id == id })
    }

    func loadFeaturedTrendingIfNeeded(force: Bool = false) async {
        let locale = SettingsStore.shared.contentLocale
        if !force, loadedTrendingLocale == locale, !featuredTrendingPlaylists.isEmpty {
            return
        }
        guard !isLoadingTrending else { return }
        isLoadingTrending = true
        defer { isLoadingTrending = false }

        let hideExplicit = SettingsStore.shared.hideExplicit
        let bundle: FeaturedTrendingBundle
        if SessionStore.shared.isSignedIn {
            bundle = await SpotifyClient.shared.fetchFeaturedTrendingBundle()
        } else {
            bundle = await InnerTubeClient.shared.fetchFeaturedTrendingBundle()
        }
        let filteredPlaylists = bundle.featuredPlaylists.map { mix in
            let tracks = hideExplicit ? mix.tracks.filter { !$0.isExplicit } : mix.tracks
            return AutoPlaylist(
                id: mix.id,
                title: mix.title,
                subtitle: mix.subtitle,
                genre: mix.genre,
                seedLabel: mix.seedLabel,
                tracks: tracks
            )
        }.filter { !$0.tracks.isEmpty }

        featuredTrendingPlaylists = filteredPlaylists
        chartPlaylists = bundle.chartPlaylists
        featuredTrendingTracks = hideExplicit
            ? bundle.trendingTracks.filter { !$0.isExplicit }
            : bundle.trendingTracks
        loadedTrendingLocale = locale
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
        recommendedAlbums = []
        personalizedShelves = []
        hasGeneratedForCurrentLaunch = false
    }

    private func buildRecommendations() async {
        let history = ListeningHistoryStore.shared
        let hideExplicit = SettingsStore.shared.hideExplicit
        let useSpotify = SessionStore.shared.isSignedIn
        let recent = history.recentTracks(limit: 12)
        let topTracks = history.topTracks(limit: 10)
        let topArtists = history.topArtists(limit: 3)
        let topGenres = history.topGenres(limit: 5)

        guard !recent.isEmpty else { return }
        isGenerating = true
        defer { isGenerating = false }

        let filterTrack: (Track) -> Bool = { !hideExplicit || !$0.isExplicit }

        // 0. Fetch Spotify-recommended Albums in parallel when signed into Spotify
        let albumsTask: Task<[MediaCard], Never> = Task {
            guard useSpotify else { return [] }
            return await SpotifyClient.shared.fetchRecommendedAlbums(limit: 18)
        }

        // 1. Fetch radio/recommendation seeds in parallel for latest + top tracks (Spotify-first)
        let radioSeeds = Self.deduplicateTracks(Array(recent.prefix(3)) + Array(topTracks.prefix(5))).prefix(6)
        var radioByVideoId: [String: [Track]] = [:]

        await withTaskGroup(of: (String, [Track]).self) { group in
            for seed in radioSeeds {
                group.addTask {
                    let tracks: [Track]
                    if useSpotify {
                        tracks = await SpotifyClient.shared.fetchRecommendedTracks(seedTrack: seed, limit: 35)
                    } else {
                        tracks = (try? await InnerTubeClient.shared.fetchRadio(videoId: seed.id, limit: 35)) ?? []
                    }
                    return (seed.id, tracks)
                }
            }
            for await (seedId, tracks) in group {
                radioByVideoId[seedId] = tracks.filter(filterTrack)
            }
        }
        if Task.isCancelled { return }

        // 2. Fetch distinct genre pools in parallel (Spotify recommendations + diverse genre searches)
        let targetGenres: [(genre: MusicGenre, seeds: [Track])] = topGenres.prefix(5).map { ($0.genre, $0.seeds) }
        var genrePool: [MusicGenre: [Track]] = [:]

        await withTaskGroup(of: (MusicGenre, [Track]).self) { group in
            for (idx, item) in targetGenres.enumerated() {
                group.addTask {
                    var collected: [Track] = []
                    let chosenSeed = item.seeds.indices.contains(idx % max(item.seeds.count, 1))
                        ? item.seeds[idx % item.seeds.count]
                        : item.seeds.first
                    if useSpotify {
                        if let seed = chosenSeed {
                            let rec = await SpotifyClient.shared.fetchRecommendedTracks(
                                seedTrack: seed,
                                genres: Array(item.genre.infiniteQueries.prefix(2)),
                                limit: 30
                            )
                            collected.append(contentsOf: rec)
                        }
                        for query in item.genre.infiniteQueries.prefix(2) {
                            if let searched = try? await SpotifyClient.shared.searchSongsOnly(query: query, limit: 20) {
                                collected.append(contentsOf: searched)
                            }
                        }
                    } else {
                        if let seed = chosenSeed,
                           let radio = try? await InnerTubeClient.shared.fetchRadio(videoId: seed.id, limit: 30) {
                            collected.append(contentsOf: radio)
                        }
                        for query in item.genre.infiniteQueries.prefix(2) {
                            if let searched = try? await InnerTubeClient.shared.searchSongsOnly(query: query) {
                                collected.append(contentsOf: searched)
                            }
                        }
                    }
                    return (item.genre, collected)
                }
            }
            for await (genre, tracks) in group {
                genrePool[genre] = tracks.filter(filterTrack)
            }
        }
        let fetchedAlbums = await albumsTask.value
        if Task.isCancelled { return }
        recommendedAlbums = fetchedAlbums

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

        let builtPlaylists = Self.allocateDistinctPlaylists(candidates: candidates, targetCount: 35, minCount: 10)

        // 4. Build expanded personalized track shelves (24-28 songs each while minimizing overlap)
        var usedInShelves = Set<String>()
        var shelves: [PersonalizedTrackShelf] = []

        func takeUnique(_ source: [Track], excluding: Set<String> = [], limit: Int = 28) -> [Track] {
            let dedup = Self.deduplicateTracks(source).filter { !excluding.contains($0.id) }
            let strictlyFresh = dedup.filter { !usedInShelves.contains($0.id) }
            let picked: [Track]
            if strictlyFresh.count >= 10 {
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

        if let thirdGenre = targetGenres.dropFirst(2).first, let pool = genrePool[thirdGenre.genre] {
            let pick = takeUnique(pool)
            if !pick.isEmpty {
                shelves.append(
                    PersonalizedTrackShelf(
                        id: "more-genre-\(thirdGenre.genre.rawValue)",
                        title: "Tuyển chọn \(thirdGenre.genre.rawValue)",
                        subtitle: "Mở rộng danh sách đề xuất cho bạn",
                        tracks: pick
                    )
                )
            }
        }

        self.autoPlaylists = builtPlaylists
        self.personalizedShelves = shelves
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

    /// Spotify-style Up Next queue builder:
    /// - Explicitly keeps remixes, covers, live, and acoustic editions (never filtered out).
    /// - Deduplicates only exact `videoId`s so original + remix/cover versions can coexist.
    /// - Demotes recently played tracks while blending core radio affinity with artist/remix/cover matches
    ///   in a natural 2:1 Spotify pacing without repeating the same artist more than twice in a row.
    nonisolated static func buildSpotifyStyleQueue(
        seed: Track,
        radioTracks: [Track],
        relatedTracks: [Track],
        existingQueueIds: Set<String> = [],
        recentTrackIds: Set<String> = [],
        hideExplicit: Bool = false,
        limit: Int = 20
    ) -> [Track] {
        var blocked = existingQueueIds
        blocked.insert(seed.id)

        func cleanPool(_ source: [Track]) -> [Track] {
            deduplicateTracks(source).filter { track in
                !blocked.contains(track.id) && (!hideExplicit || !track.isExplicit)
            }
        }

        let radioClean = cleanPool(radioTracks)
        let radioIds = Set(radioClean.map(\.id))
        let relatedClean = cleanPool(relatedTracks).filter { !radioIds.contains($0.id) }

        var freshRadio = radioClean.filter { !recentTrackIds.contains($0.id) }
        var freshRelated = relatedClean.filter { !recentTrackIds.contains($0.id) }
        let recycledFallback = radioClean.filter { recentTrackIds.contains($0.id) }
            + relatedClean.filter { recentTrackIds.contains($0.id) }

        var result: [Track] = []
        result.reserveCapacity(limit)
        var lastArtist = (seed.artists.first?.name ?? "").lowercased()
        var sameArtistStreak = 1

        func popNext(from list: inout [Track]) -> Track? {
            guard !list.isEmpty else { return nil }
            if sameArtistStreak >= 2, !lastArtist.isEmpty,
               let diffIdx = list.firstIndex(where: { ($0.artists.first?.name ?? "").lowercased() != lastArtist }) {
                return list.remove(at: diffIdx)
            }
            return list.removeFirst()
        }

        func appendPicked(_ track: Track) {
            result.append(track)
            let artist = (track.artists.first?.name ?? "").lowercased()
            if !artist.isEmpty && artist == lastArtist {
                sameArtistStreak += 1
            } else {
                lastArtist = artist
                sameArtistStreak = 1
            }
        }

        // Spotify-style 2:1 cadence: 2 collaborative radio vibe tracks + 1 artist/remix/cover affinity track
        var step = 0
        while result.count < limit && (!freshRadio.isEmpty || !freshRelated.isEmpty) {
            let preferRelated = (step % 3 == 2)
            if preferRelated, let pick = popNext(from: &freshRelated) {
                appendPicked(pick)
            } else if let pick = popNext(from: &freshRadio) {
                appendPicked(pick)
            } else if let pick = popNext(from: &freshRelated) {
                appendPicked(pick)
            }
            step += 1
        }

        if result.count < limit {
            let usedIds = Set(result.map(\.id))
            for track in recycledFallback where !usedIds.contains(track.id) {
                result.append(track)
                if result.count >= limit { break }
            }
        }

        return result
    }

    /// Identifies the dominant genres from the most recently played tracks in a playlist/session
    /// so infinite autoplay seamlessly continues with matching-genre songs after a playlist ends.
    nonisolated static func dominantGenres(for tracks: [Track], limit: Int = 2) -> [MusicGenre] {
        var counts: [MusicGenre: Double] = [:]
        for (idx, track) in tracks.enumerated() {
            // Weight more recent songs in the playlist slightly higher
            let recencyBoost = 1.0 + Double(idx) * 0.2
            for genre in ListeningHistoryStore.detectGenres(for: track) {
                counts[genre, default: 0] += recencyBoost
            }
        }
        let sorted = counts.sorted { $0.value > $1.value }.map(\.key)
        return sorted.isEmpty ? [.vpop] : Array(sorted.prefix(limit))
    }

    /// Builds an infinite next-up batch blending Radio + dominant-genre continuation + artist/remix/cover affinity.
    /// Never filters out remixes/covers, avoids queue duplicates, and gracefully recycles oldest tracks only if
    /// all fresh candidates are exhausted so playback is genuinely infinite.
    nonisolated static func buildInfiniteNextBatch(
        seed: Track,
        dominantGenres: [MusicGenre],
        radioTracks: [Track],
        relatedTracks: [Track],
        genreTracks: [Track],
        existingQueueIds: Set<String>,
        recentTrackIds: Set<String>,
        hideExplicit: Bool = false,
        limit: Int = 25
    ) -> [Track] {
        let genreSet = Set(dominantGenres)

        // Prioritize tracks in `genreTracks` and `relatedTracks` that match the playlist's dominant genres
        let rankedGenre = deduplicateTracks(genreTracks).sorted { lhs, rhs in
            let lMatch = ListeningHistoryStore.detectGenres(for: lhs).contains { genreSet.contains($0) }
            let rMatch = ListeningHistoryStore.detectGenres(for: rhs).contains { genreSet.contains($0) }
            if lMatch != rMatch { return lMatch }
            return false
        }

        // Blend radio + genre continuation as primary stream, related (including remixes/covers) as secondary
        var interleavedPrimary: [Track] = []
        let maxLen = max(radioTracks.count, rankedGenre.count)
        for i in 0..<maxLen {
            if i < radioTracks.count { interleavedPrimary.append(radioTracks[i]) }
            if i < rankedGenre.count { interleavedPrimary.append(rankedGenre[i]) }
        }

        let primaryBatch = buildSpotifyStyleQueue(
            seed: seed,
            radioTracks: interleavedPrimary,
            relatedTracks: relatedTracks,
            existingQueueIds: existingQueueIds,
            recentTrackIds: recentTrackIds,
            hideExplicit: hideExplicit,
            limit: limit
        )

        if !primaryBatch.isEmpty {
            return primaryBatch
        }

        // Guaranteed non-empty fallback when user has already heard hundreds of tracks in one long session
        let fallbackPool = deduplicateTracks(interleavedPrimary + relatedTracks).filter {
            $0.id != seed.id && (!hideExplicit || !$0.isExplicit)
        }
        return Array(fallbackPool.prefix(limit))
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
