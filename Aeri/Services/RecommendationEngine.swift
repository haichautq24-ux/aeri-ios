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
        let bundle = await InnerTubeClient.shared.fetchFeaturedTrendingBundle()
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
    /// unless `allowIfEmpty` is true and no playlists exist yet.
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

    /// Immediately rebuilds all recommended playlists & Home shelves right after signing in
    /// to YouTube and extracting Watch History (bypassing the per-launch lock).
    func refreshNowFromHistory() async {
        let history = ListeningHistoryStore.shared
        guard !history.entries.isEmpty else {
            autoPlaylists = []
            personalizedShelves = []
            return
        }
        buildTask?.cancel()
        hasGeneratedForCurrentLaunch = true
        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            await self.buildRecommendations()
        }
        buildTask = task
        await task.value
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
        let recent = history.recentTracks(limit: 16).filter { !Self.isRemixOrDerivative($0) }
        let topTracks = history.topTracks(limit: 12).filter { !Self.isRemixOrDerivative($0) }
        let topArtists = history.topArtists(limit: 5)
        let topGenres = history.topGenres(limit: 6).filter { $0.genre != .edmRemix }

        let seedFallback = recent.isEmpty ? history.recentTracks(limit: 12) : recent
        guard !seedFallback.isEmpty else { return }
        isGenerating = true
        defer { isGenerating = false }

        // Recommended playlists & Home shelves strictly exclude remixes/derivatives and honor explicit filter
        let filterRecommended: (Track) -> Bool = { track in
            (!hideExplicit || !track.isExplicit) && !Self.isRemixOrDerivative(track)
        }

        // Build Spotify-style user artist affinity map from YouTube Watch History + local history
        var artistAffinity: [String: Double] = [:]
        for artist in topArtists {
            artistAffinity[artist.name.lowercased()] = artist.score
        }
        for entry in history.entries.prefix(60) {
            let name = (entry.track.artists.first?.name ?? entry.track.artistLine).lowercased()
            if !name.isEmpty, name != "nghệ sĩ không rõ", name != "unknown artist" {
                artistAffinity[name, default: 0] += Double(entry.playCount)
            }
        }
        let playedIds = Set(history.entries.prefix(25).map(\.track.id))
        let playedCanonical = Set(history.entries.prefix(25).map { Self.canonicalSongKey(for: $0.track) })

        // 1. Fetch YouTube Music radio seeds in parallel for top + most recent watched/listened tracks
        let radioSeeds = Self.deduplicateCanonicalTracks(
            Array(seedFallback.prefix(4)) + Array(topTracks.prefix(5))
        ).prefix(6)
        var radioByVideoId: [String: [Track]] = [:]

        await withTaskGroup(of: (String, [Track]).self) { group in
            for seed in radioSeeds {
                group.addTask {
                    let tracks = (try? await InnerTubeClient.shared.fetchRadio(videoId: seed.id, limit: 35)) ?? []
                    return (seed.id, tracks)
                }
            }
            for await (seedId, tracks) in group {
                radioByVideoId[seedId] = tracks.filter(filterRecommended)
            }
        }
        if Task.isCancelled { return }

        // 2. Fetch distinct YouTube Music song pools per genre + top artists in parallel
        let targetGenres: [(genre: MusicGenre, seeds: [Track])] = topGenres.prefix(5).map { ($0.genre, $0.seeds) }
        var genrePool: [MusicGenre: [Track]] = [:]

        await withTaskGroup(of: (MusicGenre, [Track]).self) { group in
            for (idx, item) in targetGenres.enumerated() {
                group.addTask {
                    var collected: [Track] = []
                    let nonRemixSeeds = item.seeds.filter { !Self.isRemixOrDerivative($0) }
                    let chosenSeed = nonRemixSeeds.indices.contains(idx % max(nonRemixSeeds.count, 1))
                        ? nonRemixSeeds[idx % nonRemixSeeds.count]
                        : item.seeds.first
                    if let seed = chosenSeed,
                       let radio = try? await InnerTubeClient.shared.fetchRadio(videoId: seed.id, limit: 30) {
                        collected.append(contentsOf: radio)
                    }
                    for query in item.genre.infiniteQueries.prefix(2) {
                        if let searched = try? await InnerTubeClient.shared.searchSongsOnly(query: query) {
                            collected.append(contentsOf: searched)
                        }
                    }
                    return (item.genre, collected)
                }
            }
            for await (genre, tracks) in group {
                genrePool[genre] = tracks.filter(filterRecommended)
            }
        }
        if Task.isCancelled { return }

        // 3. Curate Spotify-style Mix candidates (scored by taste affinity + genre + freshness,
        //    zero remixes, zero canonical duplicates, max 2 songs per artist per Mix)
        var candidates: [PlaylistCandidate] = []

        for item in targetGenres {
            let cleanSeeds = item.seeds.filter(filterRecommended)
            let rawPool = Array(cleanSeeds.prefix(2)) + (genrePool[item.genre] ?? [])
            let curated = Self.curateSpotifyMixPool(
                rawPool,
                targetGenre: item.genre,
                artistAffinity: artistAffinity,
                recentlyPlayedIds: playedIds,
                recentlyPlayedKeys: playedCanonical,
                maxPerArtist: 2
            )
            guard !curated.isEmpty else { continue }
            candidates.append(
                PlaylistCandidate(
                    id: "genre-\(item.genre.rawValue)",
                    title: item.genre.mixTitle,
                    genre: item.genre,
                    seedLabel: "Tự động tạo từ lịch sử xem YouTube & gu \(item.genre.rawValue)",
                    fallbackSubtitle: "Tổng hợp \(item.genre.rawValue) theo gu nghe của bạn",
                    pool: curated
                )
            )
        }

        if let favArtist = topArtists.first {
            let radio = radioByVideoId[favArtist.seedTrack.id] ?? []
            let artistSeed = filterRecommended(favArtist.seedTrack) ? [favArtist.seedTrack] : []
            let curatedArtist = Self.curateSpotifyMixPool(
                artistSeed + radio,
                targetGenre: ListeningHistoryStore.detectGenres(for: favArtist.seedTrack).first,
                artistAffinity: artistAffinity,
                recentlyPlayedIds: playedIds,
                recentlyPlayedKeys: playedCanonical,
                maxPerArtist: 2
            )
            if !curatedArtist.isEmpty {
                candidates.append(
                    PlaylistCandidate(
                        id: "artist-\(favArtist.name.lowercased())",
                        title: "Mix \(favArtist.name)",
                        genre: ListeningHistoryStore.detectGenres(for: favArtist.seedTrack).first,
                        seedLabel: "Tương tự các bài của \(favArtist.name) từ lịch sử YouTube",
                        fallbackSubtitle: "Tuyển tập bài hát tương đồng với \(favArtist.name)",
                        pool: curatedArtist
                    )
                )
            }
        }

        let allRadioTracks = radioSeeds.flatMap { radioByVideoId[$0.id] ?? [] }
        let curatedDiscovery = Self.curateSpotifyMixPool(
            allRadioTracks,
            targetGenre: nil,
            artistAffinity: artistAffinity,
            recentlyPlayedIds: playedIds,
            recentlyPlayedKeys: playedCanonical,
            preferFreshDiscovery: true,
            maxPerArtist: 2
        )
        if !curatedDiscovery.isEmpty {
            candidates.append(
                PlaylistCandidate(
                    id: "discovery-daily",
                    title: "Khám phá cho bạn",
                    genre: nil,
                    seedLabel: "Đề xuất phong cách Spotify từ lịch sử xem YouTube",
                    fallbackSubtitle: "Bài hát mới tương tự gu nghe gần đây",
                    pool: curatedDiscovery
                )
            )
        }

        let builtPlaylists = Self.allocateDistinctPlaylists(candidates: candidates, targetCount: 30, minCount: 8)

        // 4. Build Spotify-style personalized track shelves (strictly zero remixes, zero canonical duplicates)
        var usedShelfIds = Set<String>()
        var usedShelfKeys = Set<String>()
        var shelves: [PersonalizedTrackShelf] = []

        func takeUnique(_ source: [Track], excludingIds: Set<String> = [], limit: Int = 24) -> [Track] {
            let curated = Self.curateSpotifyMixPool(
                source.filter(filterRecommended),
                targetGenre: nil,
                artistAffinity: artistAffinity,
                recentlyPlayedIds: playedIds,
                recentlyPlayedKeys: playedCanonical,
                maxPerArtist: 2
            ).filter { !excludingIds.contains($0.id) }

            let strictlyFresh = curated.filter { track in
                !usedShelfIds.contains(track.id) && !usedShelfKeys.contains(Self.canonicalSongKey(for: track))
            }
            let picked = Array(strictlyFresh.prefix(limit))
            for track in picked {
                usedShelfIds.insert(track.id)
                usedShelfKeys.insert(Self.canonicalSongKey(for: track))
            }
            return picked
        }

        if let latest = seedFallback.first {
            let similar = takeUnique(radioByVideoId[latest.id] ?? [], excludingIds: [latest.id])
            if !similar.isEmpty {
                shelves.append(
                    PersonalizedTrackShelf(
                        id: "similar-latest-\(latest.id)",
                        title: "Tương tự như \(latest.title)",
                        subtitle: "Đề xuất dựa trên lịch sử xem & nghe của bạn",
                        tracks: similar
                    )
                )
            }
        }

        if let topArtist = topArtists.first {
            let artistSimilar = takeUnique(radioByVideoId[topArtist.seedTrack.id] ?? [], excludingIds: [topArtist.seedTrack.id])
            if !artistSimilar.isEmpty {
                shelves.append(
                    PersonalizedTrackShelf(
                        id: "because-artist-\(topArtist.name)",
                        title: "Vì bạn hay nghe \(topArtist.name)",
                        subtitle: "Các bài hát bản gốc có giai điệu tương đồng",
                        tracks: artistSimilar
                    )
                )
            }
        }

        if let mainGenre = targetGenres.first, let pool = genrePool[mainGenre.genre] {
            let pick = takeUnique(pool, excludingIds: playedIds)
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

    // MARK: - Spotify-Style Curation, Remix Exclusion & Canonical Deduplication

    /// Detects remixes, DJ mixes, Vinahouse, nonstop, mashups, sped-up/slowed edits so recommended
    /// playlists & Home shelves stay clean with original studio releases from YouTube Music.
    nonisolated static func isRemixOrDerivative(_ track: Track) -> Bool {
        let raw = "\(track.title) \(track.artistLine) \(track.albumTitle ?? "")"
        let folded = foldDiacritics(raw).lowercased()

        let remixTokens = [
            "remix", "rmx", "vinahouse", "nonstop", "mashup", "megamix",
            "sped up", "speed up", "slowed", "reverb", "nightcore", "8d audio",
            "bass boosted", "bootleg", "club mix", "house mix", "extended mix",
            "tiktok mix", "tik tok mix", "lofi flip", "nhac san", "lien khuc",
            "dj mix", "ft. dj", "feat. dj", "(dj ", "[dj ", " dj "
        ]
        if remixTokens.contains(where: { folded.contains($0) }) {
            return true
        }
        // Catch leading "DJ ..." artist/title prefixes
        let artistFolded = foldDiacritics(track.artistLine).lowercased()
        if artistFolded.hasPrefix("dj ") || folded.hasPrefix("lk ") || folded.hasPrefix("dj ") {
            return true
        }
        return false
    }

    /// Canonical normalized song key (`cleanTitle|primaryArtist`) used to eliminate duplicate songs
    /// uploaded under different YouTube video IDs (e.g. MV vs Official Audio vs Lyrics Video).
    nonisolated static func canonicalSongKey(for track: Track) -> String {
        var title = foldDiacritics(track.title).lowercased()
        // Strip bracketed/parenthetical descriptors like "(Official MV)", "[Lyrics]", "(feat. ...)"
        title = title.replacingOccurrences(of: "\\([^)]*\\)", with: " ", options: .regularExpression)
        title = title.replacingOccurrences(of: "\\[[^\\]]*\\]", with: " ", options: .regularExpression)
        // Strip trailing separator noise like " - Official Music Video" or " | Lyric Video"
        for marker in [" - official", " | ", " official mv", " official video", " official audio", " lyric video", " lyrics", " mv", " feat.", " ft.", " cung voi"] {
            if let range = title.range(of: marker) {
                title = String(title[..<range.lowerBound])
            }
        }
        let cleanTitle = title.replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)

        let rawArtist = track.artists.first?.name ?? track.artistLine
        let cleanArtist = foldDiacritics(rawArtist)
            .lowercased()
            .replacingOccurrences(of: " - topic", with: "")
            .replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)

        if cleanTitle.isEmpty { return track.id }
        return "\(cleanTitle)|\(cleanArtist)"
    }

    nonisolated private static func foldDiacritics(_ text: String) -> String {
        text.replacingOccurrences(of: "đ", with: "d")
            .replacingOccurrences(of: "Đ", with: "D")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    /// Deduplicates tracks by BOTH exact `videoId` and canonical `(title, primaryArtist)` identity.
    nonisolated static func deduplicateCanonicalTracks<S: Sequence>(_ tracks: S) -> [Track] where S.Element == Track {
        var seenIds = Set<String>()
        var seenKeys = Set<String>()
        var out: [Track] = []
        for t in tracks where !t.id.isEmpty {
            let key = canonicalSongKey(for: t)
            if seenIds.insert(t.id).inserted && seenKeys.insert(key).inserted {
                out.append(t)
            }
        }
        return out
    }

    /// Spotify-style recommendation ranker & diversity filter for curated playlists:
    /// 1. Strips all remixes/derivatives & canonical song duplicates.
    /// 2. Scores candidates by artist affinity, genre coherence, studio-track quality, and discovery balance.
    /// 3. Enforces max `maxPerArtist` songs per primary artist and prevents back-to-back same-artist repeats.
    nonisolated static func curateSpotifyMixPool(
        _ source: [Track],
        targetGenre: MusicGenre?,
        artistAffinity: [String: Double],
        recentlyPlayedIds: Set<String>,
        recentlyPlayedKeys: Set<String>,
        preferFreshDiscovery: Bool = false,
        maxPerArtist: Int = 2
    ) -> [Track] {
        let clean = deduplicateCanonicalTracks(source.filter { !isRemixOrDerivative($0) })
        guard !clean.isEmpty else { return [] }

        let maxAffinity = max(artistAffinity.values.max() ?? 1.0, 1.0)

        let scored: [(track: Track, score: Double, index: Int)] = clean.enumerated().map { idx, track in
            var score = 0.0
            let artistKey = (track.artists.first?.name ?? track.artistLine).lowercased()

            // 1. Artist affinity from YouTube Watch History & listening history
            if let aff = artistAffinity[artistKey] {
                score += (aff / maxAffinity) * 2.6
            }

            // 2. Genre coherence with target Mix
            if let targetGenre {
                let detected = ListeningHistoryStore.detectGenres(for: track)
                if detected.first == targetGenre {
                    score += 2.2
                } else if detected.contains(targetGenre) {
                    score += 1.2
                }
            }

            // 3. Discovery vs familiarity balance (Spotify Daily Mix / Discover Weekly feel)
            let isRecentlyHeard = recentlyPlayedIds.contains(track.id)
                || recentlyPlayedKeys.contains(canonicalSongKey(for: track))
            if preferFreshDiscovery {
                score += isRecentlyHeard ? -2.0 : 2.0
            } else {
                score += isRecentlyHeard ? -0.45 : 0.95
            }

            // 4. Official studio duration quality signal (2m – 6m30s)
            if let dur = track.durationSeconds, (120...390).contains(dur) {
                score += 0.65
            }

            // 5. Preserve YouTube Music collaborative radio ordering gently as tie-breaker
            score += max(0, 1.0 - Double(idx) * 0.015)

            return (track, score, idx)
        }

        var remaining = scored.sorted {
            if abs($0.score - $1.score) > 0.001 { return $0.score > $1.score }
            return $0.index < $1.index
        }.map(\.track)

        // Enforce artist diversity cap (`maxPerArtist`) and avoid consecutive tracks by the same artist
        var artistCounts: [String: Int] = [:]
        var result: [Track] = []
        var lastArtist = ""

        while !remaining.isEmpty {
            let pickIdx = remaining.firstIndex { track in
                let a = (track.artists.first?.name ?? track.artistLine).lowercased()
                let underCap = a.isEmpty || artistCounts[a, default: 0] < maxPerArtist
                return underCap && (a.isEmpty || a != lastArtist)
            } ?? remaining.firstIndex { track in
                let a = (track.artists.first?.name ?? track.artistLine).lowercased()
                return a.isEmpty || artistCounts[a, default: 0] < maxPerArtist
            }

            guard let idx = pickIdx else { break }
            let chosen = remaining.remove(at: idx)
            let artist = (chosen.artists.first?.name ?? chosen.artistLine).lowercased()
            if !artist.isEmpty {
                artistCounts[artist, default: 0] += 1
                lastArtist = artist
            }
            result.append(chosen)
        }

        return result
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
    /// (enforcing uniqueness by BOTH `videoId` and canonical `(title, primaryArtist)` key,
    /// and blocking remixes) so every Mix gets fresh, unique songs with zero duplicates.
    nonisolated static func allocateDistinctPlaylists(
        candidates: [PlaylistCandidate],
        targetCount: Int = 20,
        minCount: Int = 6
    ) -> [AutoPlaylist] {
        guard !candidates.isEmpty else { return [] }

        var allocated = [[Track]](repeating: [], count: candidates.count)
        var cursors = [Int](repeating: 0, count: candidates.count)
        var globalUsedIds = Set<String>()
        var globalUsedKeys = Set<String>()

        // Pass 1: Round-robin strict exclusivity by both ID and canonical song key
        var madeProgress = true
        while madeProgress {
            madeProgress = false
            for idx in candidates.indices {
                guard allocated[idx].count < targetCount else { continue }
                let pool = candidates[idx].pool
                while cursors[idx] < pool.count {
                    let track = pool[cursors[idx]]
                    cursors[idx] += 1
                    guard !isRemixOrDerivative(track) else { continue }
                    let key = canonicalSongKey(for: track)
                    if !globalUsedIds.contains(track.id) && !globalUsedKeys.contains(key) {
                        allocated[idx].append(track)
                        globalUsedIds.insert(track.id)
                        globalUsedKeys.insert(key)
                        madeProgress = true
                        break
                    }
                }
            }
        }

        // Pass 2: Minimal-overlap top-up ONLY for playlists still below `minCount`, still never repeating
        // a song inside the same playlist and still excluding remixes.
        for idx in candidates.indices where allocated[idx].count < minCount {
            var localIds = Set(allocated[idx].map(\.id))
            var localKeys = Set(allocated[idx].map { canonicalSongKey(for: $0) })
            for track in candidates[idx].pool {
                guard !isRemixOrDerivative(track) else { continue }
                let key = canonicalSongKey(for: track)
                if !localIds.contains(track.id) && !localKeys.contains(key) {
                    allocated[idx].append(track)
                    localIds.insert(track.id)
                    localKeys.insert(key)
                    if allocated[idx].count >= minCount { break }
                }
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
