import Foundation

enum SpotifyError: LocalizedError {
    case notSignedIn
    case invalidURL
    case httpError(status: Int, message: String)
    case audioMatchNotFound(String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return "Vui lòng đăng nhập tài khoản Spotify."
        case .invalidURL:
            return "Liên kết Spotify API không hợp lệ."
        case let .httpError(status, message):
            return "Spotify API (\(status)): \(message)"
        case let .audioMatchNotFound(title):
            return "Không tìm thấy nguồn âm thanh khớp với \"\(title)\"."
        }
    }
}

/// Complete Spotify Web API client + Spotube-style exact audio matcher.
/// All Spotify entity IDs use the `"sp:"` prefix so Spotify tracks, albums, artists, and playlists
/// coexist cleanly alongside legacy local history/downloads without collisions.
actor SpotifyClient {
    static let shared = SpotifyClient()

    private let baseURL = "https://api.spotify.com/v1"
    private let urlSession: URLSession
    private var session: SpotifySession?
    private var contentLocale: ContentLocale = .vietnam
    private var audioMatchCache: [String: String] = [:] // spotifyTrackId -> youtubeVideoId
    private let audioCacheURL: URL

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 35
        self.urlSession = URLSession(configuration: config)
        self.session = KeychainStore.loadSpotifySession()

        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let dir = appSupport.appendingPathComponent("Aeri", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        self.audioCacheURL = dir.appendingPathComponent("spotify_audio_map.json")
        if let data = try? Data(contentsOf: audioCacheURL),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            self.audioMatchCache = decoded
        }
    }

    // MARK: - ID Prefix Helpers

    nonisolated static func isSpotifyId(_ id: String) -> Bool {
        id.hasPrefix("sp:")
    }

    nonisolated static func wrapId(_ raw: String) -> String {
        raw.hasPrefix("sp:") ? raw : "sp:\(raw)"
    }

    nonisolated static func rawId(_ id: String) -> String {
        id.hasPrefix("sp:") ? String(id.dropFirst(3)) : id
    }

    // MARK: - Session & Locale

    func currentSession() -> SpotifySession? {
        session
    }

    func isSignedIn() -> Bool {
        session?.hasValidAuth == true
    }

    func setSession(_ newSession: SpotifySession?) {
        session = newSession
        if let newSession {
            KeychainStore.saveSpotifySession(newSession)
        } else {
            KeychainStore.deleteSpotifySession()
        }
    }

    func signOut() {
        session = nil
        KeychainStore.deleteSpotifySession()
    }

    func setContentLocale(_ locale: ContentLocale) {
        contentLocale = locale
    }

    private var effectiveMarket: String {
        if let m = session?.market, m.count == 2 {
            return m.uppercased()
        }
        return contentLocale.gl
    }

    // MARK: - Account Profile & Library

    func fetchProfile() async throws -> (name: String?, avatarURL: URL?, market: String?, product: String?) {
        let json = try await apiGet(path: "/me")
        let name = json["display_name"] as? String
        let market = json["country"] as? String
        let product = json["product"] as? String
        let images = json["images"] as? [[String: Any]] ?? []
        let avatarURL = Self.bestImageURL(from: images)
        return (name, avatarURL, market, product)
    }

    func fetchLikedSongs(limit: Int = 50) async throws -> [Track] {
        let json = try await apiGet(path: "/me/tracks", query: ["limit": "\(min(50, max(1, limit)))", "market": effectiveMarket])
        let items = json["items"] as? [[String: Any]] ?? []
        return items.compactMap { item in
            guard let trackObj = item["track"] as? [String: Any] else { return nil }
            return Self.parseTrack(trackObj)
        }
    }

    func fetchRecentlyPlayed(limit: Int = 50) async throws -> [Track] {
        let json = try await apiGet(path: "/me/player/recently-played", query: ["limit": "\(min(50, max(1, limit)))"])
        let items = json["items"] as? [[String: Any]] ?? []
        let tracks = items.compactMap { item -> Track? in
            guard let trackObj = item["track"] as? [String: Any] else { return nil }
            return Self.parseTrack(trackObj)
        }
        return RecommendationEngine.deduplicateTracks(tracks)
    }

    func fetchTopTracks(timeRange: String = "short_term", limit: Int = 30) async throws -> [Track] {
        let json = try await apiGet(
            path: "/me/top/tracks",
            query: ["time_range": timeRange, "limit": "\(min(50, max(1, limit)))"]
        )
        let items = json["items"] as? [[String: Any]] ?? []
        return items.compactMap { Self.parseTrack($0) }
    }

    func fetchTopArtistsWithGenres(timeRange: String = "short_term", limit: Int = 20) async throws -> [(card: MediaCard, genres: [String])] {
        let json = try await apiGet(
            path: "/me/top/artists",
            query: ["time_range": timeRange, "limit": "\(min(50, max(1, limit)))"]
        )
        let items = json["items"] as? [[String: Any]] ?? []
        return items.compactMap { obj in
            guard let card = Self.parseArtistCard(obj) else { return nil }
            let genres = obj["genres"] as? [String] ?? []
            return (card, genres)
        }
    }

    func fetchSavedPlaylists(limit: Int = 50) async throws -> [MediaCard] {
        let json = try await apiGet(path: "/me/playlists", query: ["limit": "\(min(50, max(1, limit)))"])
        let items = json["items"] as? [[String: Any]] ?? []
        return items.compactMap { Self.parsePlaylistCard($0) }
    }

    func fetchSavedAlbums(limit: Int = 50) async throws -> [MediaCard] {
        let json = try await apiGet(path: "/me/albums", query: ["limit": "\(min(50, max(1, limit)))", "market": effectiveMarket])
        let items = json["items"] as? [[String: Any]] ?? []
        return items.compactMap { item in
            guard let albumObj = item["album"] as? [String: Any] else { return nil }
            return Self.parseAlbumCard(albumObj)
        }
    }

    func fetchFollowedArtists(limit: Int = 50) async throws -> [MediaCard] {
        let json = try await apiGet(path: "/me/following", query: ["type": "artist", "limit": "\(min(50, max(1, limit)))"])
        let artistsObj = json["artists"] as? [String: Any]
        let items = artistsObj?["items"] as? [[String: Any]] ?? []
        return items.compactMap { Self.parseArtistCard($0) }
    }

    func setTrackLiked(trackId: String, liked: Bool) async throws {
        guard Self.isSpotifyId(trackId) else { return }
        let raw = Self.rawId(trackId)
        try await apiMutate(
            method: liked ? "PUT" : "DELETE",
            path: "/me/tracks",
            query: ["ids": raw]
        )
    }

    func saveCollection(id: String, isAlbum: Bool, save: Bool) async throws {
        guard Self.isSpotifyId(id) else { return }
        let raw = Self.rawId(id)
        if isAlbum {
            try await apiMutate(
                method: save ? "PUT" : "DELETE",
                path: "/me/albums",
                query: ["ids": raw]
            )
        } else {
            try await apiMutate(
                method: save ? "PUT" : "DELETE",
                path: "/playlists/\(raw)/followers"
            )
        }
    }

    // MARK: - Search & Live Instant Suggestions

    func search(query: String, limit: Int = 20) async throws -> SearchResults {
        let json = try await apiGet(
            path: "/search",
            query: [
                "q": query,
                "type": "track,album,artist,playlist",
                "market": effectiveMarket,
                "limit": "\(min(50, max(1, limit)))"
            ]
        )
        return Self.parseSearchResults(json)
    }

    func searchSongsOnly(query: String, limit: Int = 15) async throws -> [Track] {
        let json = try await apiGet(
            path: "/search",
            query: [
                "q": query,
                "type": "track",
                "market": effectiveMarket,
                "limit": "\(min(50, max(1, limit)))"
            ]
        )
        let items = (json["tracks"] as? [String: Any])?["items"] as? [[String: Any]] ?? []
        return items.compactMap { Self.parseTrack($0) }
    }

    func searchAlbumsOnly(query: String, limit: Int = 15) async throws -> [MediaCard] {
        let json = try await apiGet(
            path: "/search",
            query: [
                "q": query,
                "type": "album",
                "market": effectiveMarket,
                "limit": "\(min(50, max(1, limit)))"
            ]
        )
        let items = (json["albums"] as? [String: Any])?["items"] as? [[String: Any]] ?? []
        return items.compactMap { Self.parseAlbumCard($0) }
    }

    func searchPlaylistsOnly(query: String, limit: Int = 12) async throws -> [MediaCard] {
        let json = try await apiGet(
            path: "/search",
            query: [
                "q": query,
                "type": "playlist",
                "market": effectiveMarket,
                "limit": "\(min(50, max(1, limit)))"
            ]
        )
        let items = (json["playlists"] as? [String: Any])?["items"] as? [[String: Any]] ?? []
        return items.compactMap { Self.parsePlaylistCard($0) }
    }

    func fetchSearchSuggestions(input: String) async throws -> (queries: [String], cards: [MediaCard], songs: [Track]) {
        let json = try await apiGet(
            path: "/search",
            query: [
                "q": input,
                "type": "track,artist,album",
                "market": effectiveMarket,
                "limit": "8"
            ]
        )
        let parsed = Self.parseSearchResults(json)
        let directCards = Array((parsed.artists.prefix(3) + parsed.albums.prefix(3)))
        var queries: [String] = []
        var seen = Set<String>()
        for track in parsed.songs.prefix(6) {
            let suggestion = "\(track.title) \(track.artists.first?.name ?? "")".trimmingCharacters(in: .whitespaces)
            let key = suggestion.lowercased()
            if !suggestion.isEmpty && seen.insert(key).inserted {
                queries.append(suggestion)
            }
        }
        return (queries, directCards, Array(parsed.songs.prefix(6)))
    }

    // MARK: - Collection (Album / Playlist), Artist & Track Credits

    func fetchCollection(id: String, isAlbum: Bool) async throws -> CollectionDetail {
        let raw = Self.rawId(id)
        if isAlbum {
            let json = try await apiGet(path: "/albums/\(raw)", query: ["market": effectiveMarket])
            let title = json["name"] as? String ?? "Đĩa nhạc"
            let images = json["images"] as? [[String: Any]] ?? []
            let art = Self.bestImageURL(from: images)
            let artists = (json["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }.joined(separator: ", ")
            let releaseYear = (json["release_date"] as? String).map { String($0.prefix(4)) } ?? ""
            let subtitle = [artists, releaseYear].filter { !$0.isEmpty }.joined(separator: " • ")

            let tracksObj = json["tracks"] as? [String: Any]
            let items = tracksObj?["items"] as? [[String: Any]] ?? []
            let wrappedId = Self.wrapId(raw)
            let tracks = items.compactMap { Self.parseTrack($0, fallbackAlbum: (wrappedId, title, art)) }
            return CollectionDetail(
                id: wrappedId,
                title: title,
                subtitle: subtitle,
                description: json["label"] as? String,
                thumbnailURL: art,
                tracks: tracks,
                isAlbum: true
            )
        } else {
            let json = try await apiGet(path: "/playlists/\(raw)", query: ["market": effectiveMarket])
            let title = json["name"] as? String ?? "Danh sách phát"
            let images = json["images"] as? [[String: Any]] ?? []
            let art = Self.bestImageURL(from: images)
            let owner = (json["owner"] as? [String: Any])?["display_name"] as? String ?? "Spotify"
            let rawDesc = json["description"] as? String
            let cleanDesc = rawDesc?.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)

            let tracksObj = json["tracks"] as? [String: Any]
            let items = tracksObj?["items"] as? [[String: Any]] ?? []
            var tracks: [Track] = items.compactMap { item in
                guard let trackObj = item["track"] as? [String: Any] else { return nil }
                return Self.parseTrack(trackObj)
            }
            if let nextURL = tracksObj?["next"] as? String, tracks.count < 100,
               let page2 = try? await apiGetAbsolute(urlString: nextURL) {
                let moreItems = page2["items"] as? [[String: Any]] ?? []
                tracks.append(contentsOf: moreItems.compactMap { item in
                    guard let trackObj = item["track"] as? [String: Any] else { return nil }
                    return Self.parseTrack(trackObj)
                })
            }

            return CollectionDetail(
                id: Self.wrapId(raw),
                title: title,
                subtitle: "\(owner) • \(tracks.count) bài hát",
                description: cleanDesc,
                thumbnailURL: art,
                tracks: RecommendationEngine.deduplicateTracks(tracks),
                isAlbum: false
            )
        }
    }

    func fetchArtist(id: String) async throws -> ArtistDetail {
        let raw = Self.rawId(id)
        async let artistTask = apiGet(path: "/artists/\(raw)")
        async let topTracksTask = try? apiGet(path: "/artists/\(raw)/top-tracks", query: ["market": effectiveMarket])
        async let albumsTask = try? apiGet(
            path: "/artists/\(raw)/albums",
            query: ["include_groups": "album,single,appears_on", "market": effectiveMarket, "limit": "30"]
        )

        let artistJson = try await artistTask
        let name = artistJson["name"] as? String ?? "Nghệ sĩ"
        let art = Self.bestImageURL(from: artistJson["images"] as? [[String: Any]] ?? [])
        let genres = artistJson["genres"] as? [String] ?? []
        let followersTotal = (artistJson["followers"] as? [String: Any])?["total"] as? Int
        let subscribers: String? = followersTotal.map { Self.formatFollowerCount($0) }

        var topSongs: [Track] = []
        if let topJson = await topTracksTask,
           let items = topJson["tracks"] as? [[String: Any]] {
            topSongs = items.compactMap { Self.parseTrack($0) }
        }

        // Top up artist songs cleanly up to 50 tracks from Spotify catalog (matching the 6 -> 50 Artist UX)
        if topSongs.count < 50 && !name.isEmpty {
            if let extra = try? await searchSongsOnly(query: "artist:\"\(name)\"", limit: 50) {
                let normalizedArtist = Self.foldForMatching(name)
                let matched = extra.filter { track in
                    track.artists.contains { Self.foldForMatching($0.name).contains(normalizedArtist) || normalizedArtist.contains(Self.foldForMatching($0.name)) }
                }
                topSongs = RecommendationEngine.deduplicateTracks(topSongs + matched + extra)
            }
        }
        topSongs = Array(topSongs.prefix(50))

        var albumCards: [MediaCard] = []
        var singleCards: [MediaCard] = []
        if let albJson = await albumsTask,
           let items = albJson["items"] as? [[String: Any]] {
            var seenNames = Set<String>()
            for item in items {
                guard let card = Self.parseAlbumCard(item) else { continue }
                let dedupKey = card.title.lowercased()
                guard seenNames.insert(dedupKey).inserted else { continue }
                let group = (item["album_group"] as? String) ?? (item["album_type"] as? String) ?? "album"
                if group == "single" {
                    singleCards.append(card)
                } else {
                    albumCards.append(card)
                }
            }
        }

        var shelves: [MediaShelf] = []
        if !albumCards.isEmpty {
            shelves.append(MediaShelf(id: "sp-albums-\(raw)", title: "Đĩa nhạc (Album)", cards: albumCards, tracks: []))
        }
        if !singleCards.isEmpty {
            shelves.append(MediaShelf(id: "sp-singles-\(raw)", title: "Đĩa đơn & EP", cards: singleCards, tracks: []))
        }

        let description = genres.isEmpty ? nil : "Thể loại trên Spotify: \(genres.prefix(4).joined(separator: " • "))"
        return ArtistDetail(
            id: Self.wrapId(raw),
            name: name,
            description: description,
            subscribers: subscribers,
            thumbnailURL: art,
            topSongs: topSongs,
            shelves: shelves
        )
    }

    func fetchTrackCredits(for track: Track) async -> TrackCreditsInfo {
        guard Self.isSpotifyId(track.id) else {
            return await InnerTubeClient.shared.fetchTrackCredits(for: track)
        }
        let raw = Self.rawId(track.id)
        if let json = try? await apiGet(path: "/tracks/\(raw)", query: ["market": effectiveMarket]) {
            let artists: [ArtistLink] = (json["artists"] as? [[String: Any]] ?? []).compactMap { obj in
                guard let name = obj["name"] as? String, !name.isEmpty else { return nil }
                let id = (obj["id"] as? String).map { Self.wrapId($0) }
                return ArtistLink(name: name, browseId: id)
            }
            var albumLink: AlbumLink?
            var year: String?
            if let alb = json["album"] as? [String: Any],
               let albId = alb["id"] as? String,
               let albName = alb["name"] as? String {
                let art = Self.bestImageURL(from: alb["images"] as? [[String: Any]] ?? [])
                albumLink = AlbumLink(id: Self.wrapId(albId), title: albName, thumbnailURL: art)
                if let release = alb["release_date"] as? String, release.count >= 4 {
                    year = String(release.prefix(4))
                }
            }
            return TrackCreditsInfo(
                artists: artists.isEmpty ? track.artists : artists,
                album: albumLink,
                yearOrMeta: year,
                contributors: []
            )
        }
        return TrackCreditsInfo(
            artists: track.artists,
            album: track.albumId.map { AlbumLink(id: $0, title: track.albumTitle ?? "Album", thumbnailURL: track.thumbnailURL) },
            yearOrMeta: nil,
            contributors: []
        )
    }

    func resolveArtistId(named name: String) async -> String? {
        guard let json = try? await apiGet(
            path: "/search",
            query: ["q": name, "type": "artist", "market": effectiveMarket, "limit": "3"]
        ),
        let items = (json["artists"] as? [String: Any])?["items"] as? [[String: Any]],
        let first = items.first,
        let id = first["id"] as? String else {
            return nil
        }
        return Self.wrapId(id)
    }

    // MARK: - Spotify Home, Recommended Albums & Personalized Recommendations

    private static let spotifyMoodChips: [(title: String, query: String, color: UInt32)] = [
        ("Nạp năng lượng", "energy workout upbeat pop hits", 0xFFFF5E3A),
        ("Vui tươi", "feel good happy pop hits", 0xFFFFC107),
        ("Thư giãn", "chill relaxing acoustic pop", 0xFF26C6DA),
        ("Tập trung", "deep focus lofi study beats", 0xFF5C6BC0),
        ("Lãng mạn", "romantic love ballad songs", 0xFFEC407A),
        ("Buồn", "sad ballad emotional songs", 0xFF7E57C2),
        ("Tiệc tùng", "party dance edm remix hits", 0xFFAB47BC),
        ("Tập thể dục", "gym workout hip hop edm", 0xFF66BB6A)
    ]

    func fetchHome(params: String?) async throws -> HomeFeed {
        let chips = Self.spotifyMoodChips.map { item in
            HomeChip(title: item.title, params: item.query, isSelected: params == item.query)
        }

        if let moodQuery = params, !moodQuery.isEmpty {
            async let moodTracks = (try? await searchSongsOnly(query: moodQuery, limit: 24)) ?? []
            async let moodPlaylists = (try? await searchPlaylistsOnly(query: moodQuery, limit: 12)) ?? []
            async let moodAlbums = (try? await searchAlbumsOnly(query: moodQuery, limit: 12)) ?? []

            let t = await moodTracks
            let p = await moodPlaylists
            let a = await moodAlbums
            var shelves: [MediaShelf] = []
            if !t.isEmpty {
                shelves.append(MediaShelf(id: "sp-mood-tracks", title: "Bài hát Spotify phù hợp", cards: [], tracks: t))
            }
            if !p.isEmpty {
                shelves.append(MediaShelf(id: "sp-mood-playlists", title: "Danh sách phát Spotify", cards: p, tracks: []))
            }
            if !a.isEmpty {
                shelves.append(MediaShelf(id: "sp-mood-albums", title: "Đĩa nhạc nổi bật", cards: a, tracks: []))
            }
            return HomeFeed(chips: chips, shelves: shelves)
        }

        async let recAlbumsTask = fetchRecommendedAlbums(limit: 18)
        async let topTracksTask = try? fetchTopTracks(timeRange: "short_term", limit: 24)
        async let topArtistsTask = try? fetchTopArtistsWithGenres(timeRange: "short_term", limit: 16)
        async let newReleasesTask = fetchNewAlbums(limit: 16)

        let recAlbums = await recAlbumsTask
        let topTracks = await topTracksTask ?? []
        let topArtists = await topArtistsTask ?? []
        let newReleases = await newReleasesTask

        // Also fetch Spotify playlists tailored to the user's top Spotify genre or region
        let primaryGenre = topArtists.flatMap(\.genres).first ?? (contentLocale == .vietnam ? "V-Pop Vietnam" : "Top Hits")
        let spotifyPlaylists = (try? await searchPlaylistsOnly(query: "\(primaryGenre) mix", limit: 12)) ?? []

        var shelves: [MediaShelf] = []
        if !recAlbums.isEmpty {
            shelves.append(
                MediaShelf(
                    id: "sp-recommended-albums",
                    title: "Đĩa nhạc đề xuất cho bạn",
                    cards: recAlbums,
                    tracks: []
                )
            )
        }
        if !topTracks.isEmpty {
            shelves.append(
                MediaShelf(
                    id: "sp-top-tracks",
                    title: "Nghe nhiều trên Spotify",
                    cards: [],
                    tracks: topTracks
                )
            )
        }
        if !topArtists.isEmpty {
            shelves.append(
                MediaShelf(
                    id: "sp-top-artists",
                    title: "Nghệ sĩ yêu thích của bạn",
                    cards: topArtists.map(\.card),
                    tracks: []
                )
            )
        }
        if !spotifyPlaylists.isEmpty {
            shelves.append(
                MediaShelf(
                    id: "sp-curated-playlists",
                    title: "Playlist Spotify hợp gu bạn",
                    cards: spotifyPlaylists,
                    tracks: []
                )
            )
        }
        if !newReleases.isEmpty {
            shelves.append(
                MediaShelf(
                    id: "sp-new-releases",
                    title: "Đĩa nhạc & đĩa đơn mới trên Spotify",
                    cards: newReleases,
                    tracks: []
                )
            )
        }

        return HomeFeed(chips: chips, shelves: shelves)
    }

    /// Spotify-powered Album Recommendation Algorithm:
    /// combines the user's Spotify Top Artists' albums/EPs, genre-matched albums, and Spotify New Releases.
    func fetchRecommendedAlbums(limit: Int = 18) async -> [MediaCard] {
        async let topArtistsTask = try? fetchTopArtistsWithGenres(timeRange: "medium_term", limit: 8)
        async let savedAlbumsTask = try? fetchSavedAlbums(limit: 30)
        async let newReleasesTask = fetchNewAlbums(limit: 16)

        let topArtists = await topArtistsTask ?? []
        let savedIds = Set((await savedAlbumsTask ?? []).map(\.id))
        let newReleases = await newReleasesTask

        var discovered: [MediaCard] = []
        let market = effectiveMarket

        // Pull albums from user's top Spotify artists in parallel
        await withTaskGroup(of: [MediaCard].self) { group in
            for item in topArtists.prefix(5) {
                if case let .artist(artistId) = item.card.target {
                    let raw = Self.rawId(artistId)
                    group.addTask {
                        guard let json = try? await self.apiGet(
                            path: "/artists/\(raw)/albums",
                            query: ["include_groups": "album,single", "market": market, "limit": "6"]
                        ),
                        let items = json["items"] as? [[String: Any]] else { return [] }
                        return items.compactMap { Self.parseAlbumCard($0) }
                    }
                }
            }

            // Also search albums matching user's top Spotify genres
            let topGenres = Array(Set(topArtists.flatMap(\.genres))).prefix(2)
            for genre in topGenres {
                group.addTask {
                    (try? await self.searchAlbumsOnly(query: genre, limit: 8)) ?? []
                }
            }

            for await batch in group {
                discovered.append(contentsOf: batch)
            }
        }

        // Prioritize fresh albums not already saved, then pad with Spotify New Releases
        var seenIds = Set<String>()
        var seenTitles = Set<String>()
        var result: [MediaCard] = []

        for card in discovered + newReleases {
            let titleKey = card.title.lowercased()
            guard !savedIds.contains(card.id),
                  seenIds.insert(card.id).inserted,
                  seenTitles.insert(titleKey).inserted else { continue }
            result.append(card)
            if result.count >= limit { break }
        }
        return result
    }

    /// Spotify Track Recommendation Algorithm (attempts `/v1/recommendations`, then seamlessly
    /// builds a Spotify Taste-Graph pool from artist top tracks + Spotify genre/query tracks, keeping remixes/covers).
    func fetchRecommendedTracks(
        seedTrack: Track?,
        artistNames: [String] = [],
        genres: [String] = [],
        limit: Int = 35
    ) async -> [Track] {
        // 1. Try native Spotify /v1/recommendations if available for this Client ID
        if let seedTrack, Self.isSpotifyId(seedTrack.id) {
            var params: [String: String] = [
                "seed_tracks": Self.rawId(seedTrack.id),
                "limit": "\(min(50, max(10, limit)))",
                "market": effectiveMarket
            ]
            if let firstArtistId = seedTrack.artists.first?.browseId, Self.isSpotifyId(firstArtistId) {
                params["seed_artists"] = Self.rawId(firstArtistId)
            }
            if let json = try? await apiGet(path: "/recommendations", query: params),
               let items = json["tracks"] as? [[String: Any]] {
                let parsed = items.compactMap { Self.parseTrack($0) }
                if parsed.count >= 8 {
                    return parsed
                }
            }
        }

        // 2. Resilient Spotify Taste-Graph Recommendations (works on ALL 2025/2026 Spotify Developer Apps!)
        var pool: [Track] = []
        let market = effectiveMarket
        await withTaskGroup(of: [Track].self) { group in
            // Seed track's artist top tracks on Spotify
            if let seedTrack {
                for artist in seedTrack.artists.prefix(2) {
                    if let aid = artist.browseId, Self.isSpotifyId(aid) {
                        let raw = Self.rawId(aid)
                        group.addTask {
                            guard let json = try? await self.apiGet(
                                path: "/artists/\(raw)/top-tracks",
                                query: ["market": market]
                            ),
                            let items = json["tracks"] as? [[String: Any]] else { return [] }
                            return items.compactMap { Self.parseTrack($0) }
                        }
                    }
                }
                // Related tracks by title/artist keywords on Spotify (keeps remixes & covers)
                let primaryArtist = seedTrack.artists.first?.name ?? ""
                if !primaryArtist.isEmpty {
                    group.addTask {
                        (try? await self.searchSongsOnly(query: primaryArtist, limit: 18)) ?? []
                    }
                }
                group.addTask {
                    let seedKeywords = "\(seedTrack.title) \(primaryArtist)".trimmingCharacters(in: .whitespaces)
                    return (try? await self.searchSongsOnly(query: seedKeywords, limit: 14)) ?? []
                }
            }

            // Additional artist & genre taste seeds
            for name in artistNames.prefix(2) where !name.isEmpty {
                group.addTask {
                    (try? await self.searchSongsOnly(query: name, limit: 14)) ?? []
                }
            }
            for genre in genres.prefix(2) where !genre.isEmpty {
                group.addTask {
                    (try? await self.searchSongsOnly(query: genre, limit: 18)) ?? []
                }
            }

            for await batch in group {
                pool.append(contentsOf: batch)
            }
        }

        let excludeId = seedTrack?.id
        return Array(
            RecommendationEngine.deduplicateTracks(pool)
                .filter { $0.id != excludeId }
                .prefix(limit)
        )
    }

    /// Infinite genre-matched Spotify continuation for Autoplay (keeps remixes & covers).
    func fetchInfiniteContinuation(
        seed: Track,
        dominantGenres: [MusicGenre],
        iteration: Int,
        limit: Int = 35
    ) async -> (radio: [Track], related: [Track], genreTracks: [Track]) {
        let genreQueries: [String] = dominantGenres.prefix(2).compactMap { genre in
            let queries = genre.infiniteQueries
            guard !queries.isEmpty else { return nil }
            return queries[iteration % queries.count]
        }

        async let primaryRec = fetchRecommendedTracks(seedTrack: seed, genres: genreQueries, limit: 28)
        async let relatedSearch: [Track] = {
            let primaryArtist = seed.artists.first?.name ?? ""
            let q = primaryArtist.isEmpty ? seed.title : "\(primaryArtist) remix cover hits"
            return (try? await self.searchSongsOnly(query: q, limit: 18)) ?? []
        }()
        async let genreBatch: [Track] = {
            var collected: [Track] = []
            for q in genreQueries {
                if let hits = try? await self.searchSongsOnly(query: q, limit: 20) {
                    collected.append(contentsOf: hits)
                }
            }
            return collected
        }()

        return (await primaryRec, await relatedSearch, await genreBatch)
    }

    // MARK: - Explore: Charts, New Releases, Featured Trending & Moods

    func fetchNewAlbums(limit: Int = 20) async -> [MediaCard] {
        guard let json = try? await apiGet(
            path: "/browse/new-releases",
            query: ["limit": "\(min(50, max(1, limit)))"]
        ),
        let albumsObj = json["albums"] as? [String: Any],
        let items = albumsObj["items"] as? [[String: Any]] else {
            return []
        }
        return items.compactMap { Self.parseAlbumCard($0) }
    }

    func fetchCharts() async -> ChartsResult {
        let regionName = contentLocale == .vietnam ? "Vietnam" : (contentLocale == .japan ? "Japan" : (contentLocale == .korea ? "Korea" : "Global"))
        async let chartPlaylists = (try? await searchPlaylistsOnly(query: "Top 50 \(regionName) Viral 50", limit: 12)) ?? []
        async let chartSongs = (try? await searchSongsOnly(query: contentLocale.trendingSongQueries.first ?? "Top 50 Hits", limit: 35)) ?? []
        return ChartsResult(playlists: await chartPlaylists, topTracks: await chartSongs)
    }

    func fetchFeaturedTrendingBundle() async -> FeaturedTrendingBundle {
        let locale = contentLocale
        let regionTitle = locale == .vietnam ? "Việt Nam" : (locale == .japan ? "Nhật Bản" : (locale == .korea ? "Hàn Quốc" : "Quốc Tế"))

        async let local1 = (try? await searchSongsOnly(query: locale.trendingSongQueries.first ?? "Top Hits", limit: 30)) ?? []
        async let local2 = (try? await searchSongsOnly(query: locale.trendingSongQueries.dropFirst().first ?? "Viral Hits", limit: 25)) ?? []
        async let globalSongs = (try? await searchSongsOnly(query: locale.globalTrendingQuery, limit: 30)) ?? []
        async let playlists = (try? await searchPlaylistsOnly(query: "Top 50 \(regionTitle) Spotify", limit: 12)) ?? []

        let firstLocal = await local1
        let secondLocal = await local2
        let trendingLocal = RecommendationEngine.deduplicateTracks(firstLocal + secondLocal)
        let trendingGlobal = RecommendationEngine.deduplicateTracks(await globalSongs)
        let chartCards = await playlists

        var mixes: [AutoPlaylist] = []
        if !trendingLocal.isEmpty {
            mixes.append(
                AutoPlaylist(
                    id: "featured-trending-local-\(locale.rawValue)",
                    title: "Top Thịnh Hành \(regionTitle)",
                    subtitle: "Top bài hát hot nhất trên Spotify • \(trendingLocal.count) bài",
                    genre: locale == .vietnam ? .vpop : .popInternational,
                    seedLabel: "Bảng xếp hạng bài hát thịnh hành từ Spotify",
                    tracks: Array(trendingLocal.prefix(40))
                )
            )
        }
        if !trendingGlobal.isEmpty {
            mixes.append(
                AutoPlaylist(
                    id: "featured-trending-global",
                    title: "Top 50 Toàn Cầu",
                    subtitle: "Bài hát viral toàn cầu trên Spotify • \(trendingGlobal.count) bài",
                    genre: .popInternational,
                    seedLabel: "Top Global Trending từ Spotify",
                    tracks: Array(trendingGlobal.prefix(40))
                )
            )
        }

        let combinedTracks = RecommendationEngine.deduplicateTracks(trendingLocal + trendingGlobal)
        return FeaturedTrendingBundle(
            featuredPlaylists: mixes,
            chartPlaylists: chartCards,
            trendingTracks: combinedTracks
        )
    }

    func fetchMoodGroups() async -> [MoodGroup] {
        let moodItems = Self.spotifyMoodChips.map {
            MoodItem(title: $0.title, params: $0.query, stripeARGB: $0.color)
        }
        let genreItems: [MoodItem] = [
            MoodItem(title: "V-Pop", params: "V-Pop Vietnam hits", stripeARGB: 0xFFF42E58),
            MoodItem(title: "Ballad", params: "Vietnamese ballad songs", stripeARGB: 0xFFB82970),
            MoodItem(title: "Rap & Hip-Hop", params: "Rap Hip Hop hits", stripeARGB: 0xFFEB7019),
            MoodItem(title: "K-Pop", params: "K-Pop top hits", stripeARGB: 0xFF9E38F0),
            MoodItem(title: "Anime & J-Pop", params: "Anime OST J-Pop hits", stripeARGB: 0xFF147AEB),
            MoodItem(title: "Indie & Acoustic", params: "Indie Acoustic chill", stripeARGB: 0xFF24A870),
            MoodItem(title: "EDM & Remix", params: "EDM Remix dance", stripeARGB: 0xFF1FC2D1),
            MoodItem(title: "Rock", params: "Rock Alternative hits", stripeARGB: 0xFFC7242E)
        ]
        return [
            MoodGroup(title: "Tâm trạng & khoảnh khắc (Spotify)", moods: moodItems),
            MoodGroup(title: "Dòng nhạc nổi bật", moods: genreItems)
        ]
    }

    func fetchMoodDetail(params: String, fallbackTitle: String) async throws -> MoodCategoryDetail {
        async let songs = (try? await searchSongsOnly(query: params, limit: 30)) ?? []
        async let playlists = (try? await searchPlaylistsOnly(query: params, limit: 12)) ?? []
        async let albums = (try? await searchAlbumsOnly(query: params, limit: 12)) ?? []

        var shelves: [MediaShelf] = []
        let s = await songs
        let p = await playlists
        let a = await albums
        if !s.isEmpty {
            shelves.append(MediaShelf(id: "sp-cat-songs", title: "Bài hát nổi bật", cards: [], tracks: s))
        }
        if !p.isEmpty {
            shelves.append(MediaShelf(id: "sp-cat-playlists", title: "Danh sách phát Spotify", cards: p, tracks: []))
        }
        if !a.isEmpty {
            shelves.append(MediaShelf(id: "sp-cat-albums", title: "Đĩa nhạc liên quan", cards: a, tracks: []))
        }
        return MoodCategoryDetail(title: fallbackTitle, shelves: shelves)
    }

    // MARK: - Spotube-Style Exact Audio Stream Matcher

    /// Resolves a Spotify track to its closest matching YouTube Music `videoId` (cached on disk)
    /// so playback and `.m4a` offline downloads work for both Spotify Free and Premium accounts.
    func resolveAudioVideoId(for track: Track) async throws -> String {
        guard Self.isSpotifyId(track.id) else {
            return track.id
        }
        if let cached = audioMatchCache[track.id], !cached.isEmpty {
            return cached
        }

        let primaryArtist = track.artists.first?.name ?? ""
        let query = "\(track.title) \(primaryArtist)".trimmingCharacters(in: .whitespacesAndNewlines)

        let candidates = (try? await InnerTubeClient.shared.searchSongsOnly(query: query)) ?? []
        if let best = Self.pickBestYouTubeMatch(for: track, candidates: candidates) {
            cacheAudioMatch(spotifyId: track.id, videoId: best.id)
            return best.id
        }

        // Secondary fallback query without extra parentheses
        let simplifiedTitle = track.title.replacingOccurrences(of: #"\s*[\(\[].*?[\)\]]"#, with: "", options: .regularExpression)
        let fallbackQuery = "\(simplifiedTitle) \(primaryArtist)".trimmingCharacters(in: .whitespacesAndNewlines)
        if fallbackQuery != query {
            let fallbackCandidates = (try? await InnerTubeClient.shared.searchSongsOnly(query: fallbackQuery)) ?? []
            if let best = Self.pickBestYouTubeMatch(for: track, candidates: fallbackCandidates) {
                cacheAudioMatch(spotifyId: track.id, videoId: best.id)
                return best.id
            }
        }

        throw SpotifyError.audioMatchNotFound(track.title)
    }

    private func cacheAudioMatch(spotifyId: String, videoId: String) {
        audioMatchCache[spotifyId] = videoId
        if audioMatchCache.count > 1200 {
            let keysToDrop = Array(audioMatchCache.keys.prefix(200))
            for k in keysToDrop { audioMatchCache.removeValue(forKey: k) }
        }
        if let data = try? JSONEncoder().encode(audioMatchCache) {
            try? data.write(to: audioCacheURL, options: .atomic)
        }
    }

    /// Pure deterministic scorer selecting the YouTube Music audio stream that best matches a Spotify track
    /// by title, artist, remix/cover/live variant fidelity, and exact duration.
    nonisolated static func pickBestYouTubeMatch(for spotifyTrack: Track, candidates: [Track]) -> Track? {
        guard !candidates.isEmpty else { return nil }

        let targetTitle = foldForMatching(spotifyTrack.title)
        let targetArtist = foldForMatching(spotifyTrack.artists.first?.name ?? "")
        let targetWords = Set(targetTitle.split(separator: " ").map(String.init))
        let targetDur = spotifyTrack.durationSeconds ?? 0

        let variantTags = ["remix", "cover", "live", "acoustic", "instrumental", "sped up", "slowed", "karaoke"]
        let targetVariants = Set(variantTags.filter { targetTitle.contains($0) })

        var bestTrack: Track?
        var bestScore = -Double.infinity

        for (index, candidate) in candidates.enumerated() {
            let candTitle = foldForMatching(candidate.title)
            let candArtist = foldForMatching(candidate.artistLine)
            let candWords = Set(candTitle.split(separator: " ").map(String.init))

            var score: Double = max(0, 12.0 - Double(index) * 1.2)

            // Title similarity
            if candTitle == targetTitle {
                score += 45
            } else if candTitle.contains(targetTitle) || targetTitle.contains(candTitle) {
                score += 28
            }
            if !targetWords.isEmpty {
                let overlap = Double(targetWords.intersection(candWords).count) / Double(targetWords.count)
                score += overlap * 26
            }

            // Artist match
            if !targetArtist.isEmpty {
                if candArtist.contains(targetArtist) || targetArtist.contains(candArtist) || candTitle.contains(targetArtist) {
                    score += 26
                }
            }

            // Variant fidelity (keep remixes/covers matched to remixes/covers, studio matched to studio)
            let candVariants = Set(variantTags.filter { candTitle.contains($0) })
            for tag in variantTags {
                let inTarget = targetVariants.contains(tag)
                let inCand = candVariants.contains(tag)
                if inTarget && inCand {
                    score += 18
                } else if inTarget != inCand {
                    score -= 22
                }
            }

            // Exact duration proximity
            if targetDur > 0, let candDur = candidate.durationSeconds, candDur > 0 {
                let diff = abs(candDur - targetDur)
                if diff <= 3 {
                    score += 36
                } else if diff <= 8 {
                    score += 22
                } else if diff <= 15 {
                    score += 8
                } else if diff > 35 {
                    score -= 32
                }
            }

            if score > bestScore {
                bestScore = score
                bestTrack = candidate
            }
        }

        return bestTrack ?? candidates.first
    }

    nonisolated static func foldForMatching(_ text: String) -> String {
        text
            .replacingOccurrences(of: "đ", with: "d")
            .replacingOccurrences(of: "Đ", with: "D")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
            .replacingOccurrences(of: #"[^\p{L}\p{N}\s]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Pure JSON Parsers (Unit-Testable)

    nonisolated static func parseTrack(
        _ dict: [String: Any],
        fallbackAlbum: (id: String, title: String, art: URL?)? = nil
    ) -> Track? {
        guard let rawTrackId = dict["id"] as? String, !rawTrackId.isEmpty,
              let title = dict["name"] as? String, !title.isEmpty else {
            return nil
        }

        let artists: [ArtistLink] = (dict["artists"] as? [[String: Any]] ?? []).compactMap { obj in
            guard let name = obj["name"] as? String, !name.isEmpty else { return nil }
            let id = (obj["id"] as? String).map { wrapId($0) }
            return ArtistLink(name: name, browseId: id)
        }

        let albumObj = dict["album"] as? [String: Any]
        let albumTitle = (albumObj?["name"] as? String) ?? fallbackAlbum?.title
        let albumId = (albumObj?["id"] as? String).map { wrapId($0) } ?? fallbackAlbum?.id
        let art = bestImageURL(from: albumObj?["images"] as? [[String: Any]] ?? []) ?? fallbackAlbum?.art

        let durationMs = dict["duration_ms"] as? Int
        let durationSec = durationMs.map { max(1, Int((Double($0) / 1000.0).rounded())) }
        let isExplicit = dict["explicit"] as? Bool ?? false

        return Track(
            id: wrapId(rawTrackId),
            title: title,
            artists: artists,
            albumTitle: albumTitle,
            albumId: albumId,
            durationSeconds: durationSec,
            thumbnailURL: art,
            isExplicit: isExplicit
        )
    }

    nonisolated static func parseAlbumCard(_ dict: [String: Any]) -> MediaCard? {
        guard let rawId = dict["id"] as? String, !rawId.isEmpty,
              let name = dict["name"] as? String, !name.isEmpty else {
            return nil
        }
        let artists = (dict["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }.joined(separator: ", ")
        let year = (dict["release_date"] as? String).map { String($0.prefix(4)) } ?? ""
        let subtitle = [artists, year].filter { !$0.isEmpty }.joined(separator: " • ")
        let art = bestImageURL(from: dict["images"] as? [[String: Any]] ?? [])
        let wrapped = wrapId(rawId)
        return MediaCard(
            id: "sp-album-\(rawId)",
            title: name,
            subtitle: subtitle.isEmpty ? "Đĩa nhạc Spotify" : subtitle,
            thumbnailURL: art,
            isRound: false,
            target: .album(id: wrapped)
        )
    }

    nonisolated static func parseArtistCard(_ dict: [String: Any]) -> MediaCard? {
        guard let rawId = dict["id"] as? String, !rawId.isEmpty,
              let name = dict["name"] as? String, !name.isEmpty else {
            return nil
        }
        let followers = (dict["followers"] as? [String: Any])?["total"] as? Int
        let subtitle = followers.map { formatFollowerCount($0) } ?? "Nghệ sĩ"
        let art = bestImageURL(from: dict["images"] as? [[String: Any]] ?? [])
        return MediaCard(
            id: "sp-artist-\(rawId)",
            title: name,
            subtitle: subtitle,
            thumbnailURL: art,
            isRound: true,
            target: .artist(id: wrapId(rawId))
        )
    }

    nonisolated static func parsePlaylistCard(_ dict: [String: Any]) -> MediaCard? {
        guard let rawId = dict["id"] as? String, !rawId.isEmpty,
              let name = dict["name"] as? String, !name.isEmpty else {
            return nil
        }
        let owner = (dict["owner"] as? [String: Any])?["display_name"] as? String ?? "Spotify"
        let count = (dict["tracks"] as? [String: Any])?["total"] as? Int
        let subtitle = count.map { "\(owner) • \($0) bài hát" } ?? owner
        let art = bestImageURL(from: dict["images"] as? [[String: Any]] ?? [])
        return MediaCard(
            id: "sp-pl-\(rawId)",
            title: name,
            subtitle: subtitle,
            thumbnailURL: art,
            isRound: false,
            target: .playlist(id: wrapId(rawId))
        )
    }

    nonisolated static func parseSearchResults(_ json: [String: Any]) -> SearchResults {
        let trackItems = (json["tracks"] as? [String: Any])?["items"] as? [[String: Any]] ?? []
        let albumItems = (json["albums"] as? [String: Any])?["items"] as? [[String: Any]] ?? []
        let artistItems = (json["artists"] as? [String: Any])?["items"] as? [[String: Any]] ?? []
        let playlistItems = (json["playlists"] as? [String: Any])?["items"] as? [[String: Any]] ?? []

        let songs = trackItems.compactMap { parseTrack($0) }
        let albums = albumItems.compactMap { parseAlbumCard($0) }
        let artists = artistItems.compactMap { parseArtistCard($0) }
        let playlists = playlistItems.compactMap { parsePlaylistCard($0) }

        let topResult: MediaCard? = artists.first ?? songs.first.map { track in
            MediaCard(
                id: "sp-top-\(track.id)",
                title: track.title,
                subtitle: "Bài hát • \(track.artistLine)",
                thumbnailURL: track.thumbnailURL,
                isRound: false,
                target: .song(track)
            )
        } ?? albums.first

        return SearchResults(
            topResult: topResult,
            songs: songs,
            albums: albums,
            artists: artists,
            playlists: playlists
        )
    }

    private nonisolated static func bestImageURL(from images: [[String: Any]]) -> URL? {
        guard !images.isEmpty else { return nil }
        // Spotify orders largest first (typically 640x640), ideal for Retina artwork
        for img in images {
            if let raw = img["url"] as? String, let url = URL(string: raw) {
                return url
            }
        }
        return nil
    }

    private nonisolated static func formatFollowerCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1f Tr người theo dõi", Double(count) / 1_000_000.0)
        } else if count >= 1_000 {
            return String(format: "%.1f N người theo dõi", Double(count) / 1_000.0)
        }
        return "\(count) người theo dõi"
    }

    // MARK: - Authenticated HTTP Layer

    private func validAccessToken(forceRefresh: Bool = false) async throws -> String {
        guard let current = session, current.hasValidAuth else {
            throw SpotifyError.notSignedIn
        }
        if !forceRefresh && !current.isExpired {
            return current.accessToken
        }
        let refreshed = try await SpotifyAuthManager.refreshSession(current)
        session = refreshed
        KeychainStore.saveSpotifySession(refreshed)
        return refreshed.accessToken
    }

    private func apiGet(path: String, query: [String: String] = [:]) async throws -> [String: Any] {
        var comps = URLComponents(string: "\(baseURL)\(path)")
        if !query.isEmpty {
            comps?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = comps?.url else {
            throw SpotifyError.invalidURL
        }
        return try await apiGetAbsolute(urlString: url.absoluteString)
    }

    private func apiGetAbsolute(urlString: String, retriedAuth: Bool = false) async throws -> [String: Any] {
        guard let url = URL(string: urlString) else {
            throw SpotifyError.invalidURL
        }
        let token = try await validAccessToken(forceRefresh: retriedAuth)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await urlSession.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        if status == 401 && !retriedAuth {
            return try await apiGetAbsolute(urlString: urlString, retriedAuth: true)
        }
        guard (200..<300).contains(status) else {
            let msg = (((try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? [String: Any])?["message"] as? String)
                ?? "HTTP \(status)"
            throw SpotifyError.httpError(status: status, message: msg)
        }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private func apiMutate(
        method: String,
        path: String,
        query: [String: String] = [:],
        retriedAuth: Bool = false
    ) async throws {
        var comps = URLComponents(string: "\(baseURL)\(path)")
        if !query.isEmpty {
            comps?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = comps?.url else {
            throw SpotifyError.invalidURL
        }
        let token = try await validAccessToken(forceRefresh: retriedAuth)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await urlSession.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        if status == 401 && !retriedAuth {
            try await apiMutate(method: method, path: path, query: query, retriedAuth: true)
            return
        }
        guard (200..<300).contains(status) else {
            let msg = (((try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? [String: Any])?["message"] as? String)
                ?? "HTTP \(status)"
            throw SpotifyError.httpError(status: status, message: msg)
        }
    }
}
