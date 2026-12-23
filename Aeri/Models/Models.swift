import Foundation
import SwiftUI

struct ArtistLink: Identifiable, Hashable, Codable, Sendable {
    var id: String { browseId ?? name }
    let name: String
    let browseId: String?
}

struct AlbumLink: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let title: String
    let thumbnailURL: URL?

    var highResArtworkURL: URL? {
        guard let thumbnailURL else { return nil }
        return URL.sizedYouTubeThumbnail(thumbnailURL.absoluteString, size: 320)
    }
}

struct TrackCreditsInfo: Sendable {
    let artists: [ArtistLink]
    let album: AlbumLink?
    let yearOrMeta: String?
    let contributors: [String]
}

struct Track: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let title: String
    let artists: [ArtistLink]
    let albumTitle: String?
    let albumId: String?
    let durationSeconds: Int?
    let thumbnailURL: URL?
    let isExplicit: Bool

    init(
        id: String,
        title: String,
        artists: [ArtistLink] = [],
        albumTitle: String? = nil,
        albumId: String? = nil,
        durationSeconds: Int? = nil,
        thumbnailURL: URL? = nil,
        isExplicit: Bool = false
    ) {
        self.id = id
        self.title = title
        self.artists = artists
        self.albumTitle = albumTitle
        self.albumId = albumId
        self.durationSeconds = durationSeconds
        self.thumbnailURL = thumbnailURL
        self.isExplicit = isExplicit
    }

    var artistLine: String {
        let joined = artists.map(\.name).joined(separator: ", ")
        return joined.isEmpty ? "Nghệ sĩ không rõ" : joined
    }

    var highResArtworkURL: URL? {
        guard let thumbnailURL else { return nil }
        return URL.sizedYouTubeThumbnail(thumbnailURL.absoluteString, size: 600)
    }

    var formattedDuration: String {
        guard let durationSeconds, durationSeconds > 0 else { return "" }
        return Self.formatTime(Double(durationSeconds))
    }

    static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }
}

enum BrowseTarget: Hashable, Codable, Sendable {
    case song(Track)
    case album(id: String)
    case playlist(id: String)
    case artist(id: String)
    case mood(title: String, params: String)
    case autoPlaylist(id: String)
}

struct MediaCard: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let thumbnailURL: URL?
    let isRound: Bool
    let target: BrowseTarget

    var highResArtworkURL: URL? {
        guard let thumbnailURL else { return nil }
        return URL.sizedYouTubeThumbnail(thumbnailURL.absoluteString, size: 480)
    }
}

struct HomeChip: Identifiable, Hashable, Sendable {
    var id: String { "\(title)-\(params ?? "none")" }
    let title: String
    let params: String?
    let isSelected: Bool
}

struct MediaShelf: Identifiable, Sendable {
    let id: String
    let title: String
    let cards: [MediaCard]
    let tracks: [Track]
}

struct HomeFeed: Sendable {
    let chips: [HomeChip]
    let shelves: [MediaShelf]
    let continuation: String?

    init(chips: [HomeChip], shelves: [MediaShelf], continuation: String? = nil) {
        self.chips = chips
        self.shelves = shelves
        self.continuation = continuation
    }
}

enum MusicGenre: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case vpop = "V-Pop"
    case ballad = "Ballad"
    case rapHipHop = "Rap & Hip-Hop"
    case animeOST = "Anime & Game OST"
    case kpop = "K-Pop"
    case chillLofi = "Chill & Lo-Fi"
    case indieAcoustic = "Indie & Acoustic"
    case popInternational = "Pop Quốc Tế"
    case edmRemix = "EDM & Remix"
    case rock = "Rock"

    var id: String { rawValue }

    var mixTitle: String {
        "\(rawValue) Mix"
    }

    var searchQuery: String {
        switch self {
        case .vpop: return "V-Pop nhạc trẻ Việt Nam thịnh hành"
        case .ballad: return "Nhạc Ballad Việt Nam buồn lãng mạn hay nhất"
        case .rapHipHop: return "Rap Việt Hip-Hop thịnh hành"
        case .animeOST: return "Anime Game OST soundtrack Persona J-Pop"
        case .kpop: return "K-Pop top hits"
        case .chillLofi: return "Nhạc Chill Lo-Fi thư giãn nhẹ nhàng"
        case .indieAcoustic: return "Nhạc Indie Acoustic Việt Nam"
        case .popInternational: return "Top Pop hits international"
        case .edmRemix: return "EDM Remix dance energy"
        case .rock: return "Rock Alternative top songs"
        }
    }

    /// Rotated genre search queries used for expanded Mixes and infinite genre-matched autoplay.
    var infiniteQueries: [String] {
        switch self {
        case .vpop:
            return [
                "BXH nhạc trẻ V-Pop thịnh hành nhất hiện nay",
                "Top bài hát V-Pop hot trend mới nhất",
                "Nhạc trẻ Việt Nam hay nhất remix cover"
            ]
        case .ballad:
            return [
                "Nhạc Ballad Việt Nam buồn hay nhất thịnh hành",
                "Top bài hát Ballad tâm trạng gây nghiện",
                "Ballad Việt Nam acoustic cover sâu lắng"
            ]
        case .rapHipHop:
            return [
                "Rap Việt Hip-Hop hot trend thịnh hành",
                "Top bài Rap Việt hay nhất hiện nay",
                "Hip-Hop Rap melodic trap hits"
            ]
        case .animeOST:
            return [
                "Anime OST J-Pop opening ending top hits",
                "Persona Game soundtrack J-Rock anime songs",
                "Japanese Pop Anime trending songs"
            ]
        case .kpop:
            return [
                "K-Pop top trending songs hits",
                "K-Pop viral hits chart songs",
                "K-Pop best tracks new releases"
            ]
        case .chillLofi:
            return [
                "Nhạc Chill Việt Nam nhẹ nhàng thư giãn",
                "Lo-Fi Chill beats songs relaxing",
                "Nhạc chill đêm khuya buồn nhẹ nhàng"
            ]
        case .indieAcoustic:
            return [
                "Nhạc Indie Việt Nam hay nhất thịnh hành",
                "Acoustic Việt Nam nhẹ nhàng sâu lắng",
                "Indie Pop Acoustic chill songs"
            ]
        case .popInternational:
            return [
                "Top Global Pop trending songs hits",
                "Billboard Top Pop viral songs",
                "International Pop hits remix cover"
            ]
        case .edmRemix:
            return [
                "Nhạc Remix hot trend TikTok Việt Nam",
                "EDM Vinahouse Remix sôi động thịnh hành",
                "Electronic Dance Remix top hits"
            ]
        case .rock:
            return [
                "Rock Alternative top hits songs",
                "Pop Rock Indie Rock trending tracks",
                "Classic & Modern Rock best songs"
            ]
        }
    }

    var gradientColors: [Color] {
        switch self {
        case .vpop: return [Color(red: 0.96, green: 0.18, blue: 0.34), Color(red: 0.99, green: 0.48, blue: 0.24)]
        case .ballad: return [Color(red: 0.72, green: 0.16, blue: 0.44), Color(red: 0.36, green: 0.18, blue: 0.66)]
        case .rapHipHop: return [Color(red: 0.92, green: 0.44, blue: 0.10), Color(red: 0.56, green: 0.12, blue: 0.16)]
        case .animeOST: return [Color(red: 0.08, green: 0.48, blue: 0.92), Color(red: 0.10, green: 0.76, blue: 0.88)]
        case .kpop: return [Color(red: 0.62, green: 0.22, blue: 0.94), Color(red: 0.96, green: 0.26, blue: 0.56)]
        case .chillLofi: return [Color(red: 0.10, green: 0.56, blue: 0.62), Color(red: 0.18, green: 0.30, blue: 0.64)]
        case .indieAcoustic: return [Color(red: 0.14, green: 0.66, blue: 0.44), Color(red: 0.08, green: 0.38, blue: 0.42)]
        case .popInternational: return [Color(red: 0.92, green: 0.22, blue: 0.54), Color(red: 0.34, green: 0.42, blue: 0.94)]
        case .edmRemix: return [Color(red: 0.12, green: 0.76, blue: 0.82), Color(red: 0.52, green: 0.18, blue: 0.88)]
        case .rock: return [Color(red: 0.78, green: 0.14, blue: 0.18), Color(red: 0.24, green: 0.20, blue: 0.28)]
        }
    }

    var symbolName: String {
        switch self {
        case .vpop: return "sparkles"
        case .ballad: return "heart.fill"
        case .rapHipHop: return "flame.fill"
        case .animeOST: return "gamecontroller.fill"
        case .kpop: return "star.fill"
        case .chillLofi: return "moon.stars.fill"
        case .indieAcoustic: return "guitars.fill"
        case .popInternational: return "music.note"
        case .edmRemix: return "waveform.path.ecg"
        case .rock: return "bolt.fill"
        }
    }
}

struct HistoryEntry: Identifiable, Codable, Hashable, Sendable {
    var id: String { track.id }
    let track: Track
    var playCount: Int
    var lastPlayedAt: Date
    var totalListenedSeconds: Double
    var genres: [MusicGenre]
}

struct AutoPlaylist: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let genre: MusicGenre?
    let seedLabel: String
    let tracks: [Track]

    var coverURLs: [URL] {
        Array(tracks.compactMap { $0.highResArtworkURL ?? $0.thumbnailURL }.prefix(4))
    }

    var gradientColors: [Color] {
        genre?.gradientColors ?? [Color(red: 0.22, green: 0.48, blue: 0.92), Color(red: 0.62, green: 0.20, blue: 0.82)]
    }
}

struct SavedPlaylistRecord: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let thumbnailURL: URL?
    let isAlbum: Bool
    let isAutoMix: Bool
    let tracks: [Track]
    let savedAt: Date

    init(
        id: String,
        title: String,
        subtitle: String,
        thumbnailURL: URL?,
        isAlbum: Bool,
        isAutoMix: Bool,
        tracks: [Track],
        savedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.thumbnailURL = thumbnailURL
        self.isAlbum = isAlbum
        self.isAutoMix = isAutoMix
        self.tracks = tracks
        self.savedAt = savedAt
    }

    var highResArtworkURL: URL? {
        if let thumbnailURL {
            return URL.sizedYouTubeThumbnail(thumbnailURL.absoluteString, size: 480)
        }
        return tracks.first?.highResArtworkURL ?? tracks.first?.thumbnailURL
    }

    var coverURLs: [URL] {
        Array(tracks.compactMap { $0.highResArtworkURL ?? $0.thumbnailURL }.prefix(4))
    }

    var browseTarget: BrowseTarget {
        if isAutoMix { return .autoPlaylist(id: id) }
        return isAlbum ? .album(id: id) : .playlist(id: id)
    }

    var typeBadge: String {
        if isAutoMix { return "Mix" }
        return isAlbum ? "Đĩa nhạc" : "Danh sách phát"
    }

    func toAutoPlaylist() -> AutoPlaylist {
        AutoPlaylist(
            id: id,
            title: title,
            subtitle: subtitle,
            genre: nil,
            seedLabel: subtitle.isEmpty ? "Danh sách phát đã lưu" : subtitle,
            tracks: tracks
        )
    }
}

enum RecentPlayedItem: Identifiable, Codable, Hashable, Sendable {
    case track(Track)
    case playlist(SavedPlaylistRecord)

    var id: String {
        switch self {
        case let .track(t): return "track-\(t.id)"
        case let .playlist(p): return "playlist-\(p.id)"
        }
    }
}

enum AudioQuality: String, CaseIterable, Identifiable, Codable, Sendable {
    case low = "Thấp"
    case medium = "Trung bình"
    case high = "Cao"

    var id: String { rawValue }

    var detailDescription: String {
        switch self {
        case .low: return "HE-AAC ~48 kbps • Tiết kiệm dữ liệu tối đa"
        case .medium: return "AAC ~128 kbps • Cân bằng chất lượng & dung lượng"
        case .high: return "AAC HLS ~256 kbps • Âm thanh rõ nét nhất"
        }
    }

    var badgeLabel: String {
        switch self {
        case .low: return "AAC · THẤP"
        case .medium: return "AAC · TB"
        case .high: return "AAC · CAO"
        }
    }
}

struct PersonalizedTrackShelf: Identifiable, Sendable {
    let id: String
    let title: String
    let subtitle: String?
    let tracks: [Track]
}

struct MoodItem: Identifiable, Hashable, Sendable {
    var id: String { "\(title)-\(params)" }
    let title: String
    let params: String
    /// ARGB 32-bit color from YouTube Music `leftStripeColor`.
    let stripeARGB: UInt32

    var stripeColor: Color {
        guard stripeARGB != 0 else { return Color.accentColor }
        let r = Double((stripeARGB >> 16) & 0xFF) / 255.0
        let g = Double((stripeARGB >> 8) & 0xFF) / 255.0
        let b = Double(stripeARGB & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}

struct MoodGroup: Identifiable, Sendable {
    var id: String { title }
    let title: String
    let moods: [MoodItem]
}

struct ChartsResult: Sendable {
    let playlists: [MediaCard]
    let topTracks: [Track]
}

struct FeaturedTrendingBundle: Sendable {
    let featuredPlaylists: [AutoPlaylist]
    let chartPlaylists: [MediaCard]
    let trendingTracks: [Track]
}

struct MoodCategoryDetail: Sendable {
    let title: String
    let shelves: [MediaShelf]
}

struct SearchResults: Sendable {
    var topResult: MediaCard?
    var songs: [Track] = []
    var albums: [MediaCard] = []
    var artists: [MediaCard] = []
    var playlists: [MediaCard] = []

    var isEmpty: Bool {
        topResult == nil && songs.isEmpty && albums.isEmpty && artists.isEmpty && playlists.isEmpty
    }
}

struct SearchSuggestionsResult: Sendable {
    var queries: [String] = []
    var directCards: [MediaCard] = []
    var instantSongs: [Track] = []

    var isEmpty: Bool {
        queries.isEmpty && directCards.isEmpty && instantSongs.isEmpty
    }
}

struct CollectionDetail: Sendable {
    let id: String
    let title: String
    let subtitle: String
    let description: String?
    let thumbnailURL: URL?
    let tracks: [Track]
    let isAlbum: Bool

    var highResArtworkURL: URL? {
        guard let thumbnailURL else { return nil }
        return URL.sizedYouTubeThumbnail(thumbnailURL.absoluteString, size: 600)
    }
}

struct ArtistDetail: Sendable {
    let id: String
    let name: String
    let description: String?
    let subscribers: String?
    let thumbnailURL: URL?
    let topSongs: [Track]
    let shelves: [MediaShelf]

    var highResArtworkURL: URL? {
        guard let thumbnailURL else { return nil }
        return URL.sizedYouTubeThumbnail(thumbnailURL.absoluteString, size: 800)
    }
}

struct StreamSource: Sendable {
    let url: URL
    let isHLS: Bool
    let itag: Int
    let durationSeconds: Double?
    let userAgent: String
}

struct LyricWord: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    let startMs: Int
    let durationMs: Int
    let text: String
    let isBackground: Bool

    init(id: UUID = UUID(), startMs: Int, durationMs: Int, text: String, isBackground: Bool = false) {
        self.id = id
        self.startMs = startMs
        self.durationMs = durationMs
        self.text = text
        self.isBackground = isBackground
    }

    var endMs: Int { startMs + durationMs }
}

struct LyricLine: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    let startMs: Int
    let durationMs: Int
    let text: String
    let words: [LyricWord]
    let isInstrumental: Bool

    init(
        id: UUID = UUID(),
        startMs: Int,
        durationMs: Int,
        text: String,
        words: [LyricWord] = [],
        isInstrumental: Bool = false
    ) {
        self.id = id
        self.startMs = startMs
        self.durationMs = durationMs
        self.text = text
        self.words = words
        self.isInstrumental = isInstrumental
    }

    var endMs: Int { startMs + durationMs }
}

enum LyricsSyncKind: String, Codable, Sendable {
    case word
    case line
    case unsynced
}

struct LyricsResult: Codable, Sendable {
    let providerName: String
    let syncKind: LyricsSyncKind
    let lines: [LyricLine]
}

enum RepeatMode: String, CaseIterable, Sendable {
    case off
    case all
    case one

    var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }

    var symbolName: String {
        switch self {
        case .off, .all: return "repeat"
        case .one: return "repeat.1"
        }
    }

    var vietnameseLabel: String {
        switch self {
        case .off: return "Tắt lặp lại"
        case .all: return "Lặp toàn bộ"
        case .one: return "Lặp 1 bài"
        }
    }
}

struct GoogleSession: Codable, Sendable {
    var cookie: String
    var visitorData: String?
    var accountName: String?
    var accountAvatarURL: URL?

    func cookieValue(named name: String) -> String? {
        for pair in cookie.split(separator: ";") {
            let trimmed = pair.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix(name + "=") {
                let value = String(trimmed.dropFirst(name.count + 1))
                if !value.isEmpty { return value }
            }
        }
        return nil
    }

    var hasAuthCookie: Bool {
        cookieValue(named: "SAPISID") != nil || cookieValue(named: "__Secure-1PAPISID") != nil
    }
}

struct DownloadedTrack: Identifiable, Codable, Hashable, Sendable {
    var id: String { track.id }
    let track: Track
    let fileName: String
    let fileSizeBytes: Int64
    let downloadedAt: Date
}

enum AppThemeStyle: String, CaseIterable, Identifiable, Codable {
    case aeriGlass = "Vybe Glass"
    case appleMusic = "Apple Music"
    case oledDark = "OLED Đen Tuyền"

    var id: String { rawValue }
}

enum AccentPreset: String, CaseIterable, Identifiable, Codable {
    case cover = "Theo bìa đĩa"
    case applePink = "Hồng Apple Music"
    case aeriCoral = "Đỏ San Hô"
    case oceanBlue = "Xanh Đại Dương"
    case violet = "Tím Neon"
    case emerald = "Xanh Ngọc"
    case amber = "Vàng Hổ Phách"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .cover: return Color(red: 1.000, green: 0.188, blue: 0.282) // `theme.rs:20` RED fallback
        case .applePink: return Color(red: 0.980, green: 0.345, blue: 0.416) // `apple-music.json` #fa586a
        case .aeriCoral: return Color(red: 1.000, green: 0.306, blue: 0.271)
        case .oceanBlue: return Color(red: 0.231, green: 0.510, blue: 0.965)
        case .violet: return Color(red: 0.659, green: 0.333, blue: 0.969)
        case .emerald: return Color(red: 0.063, green: 0.725, blue: 0.506)
        case .amber: return Color(red: 0.961, green: 0.620, blue: 0.043)
        }
    }
}

enum ContentLocale: String, CaseIterable, Identifiable, Codable {
    case vietnam = "vi_VN"
    case unitedStates = "en_US"
    case japan = "ja_JP"
    case korea = "ko_KR"

    var id: String { rawValue }

    var hl: String {
        String(rawValue.prefix(2))
    }

    var gl: String {
        String(rawValue.suffix(2))
    }

    var displayName: String {
        switch self {
        case .vietnam: return "Tiếng Việt (Việt Nam)"
        case .unitedStates: return "English (United States)"
        case .japan: return "日本語 (日本)"
        case .korea: return "한국어 (대한민국)"
        }
    }

    /// Region-specific audio-song queries prioritizing actual Top Trending songs (not video-only charts).
    var trendingSongQueries: [String] {
        switch self {
        case .vietnam:
            return [
                "BXH nhạc Việt thịnh hành nhất hiện nay",
                "Top bài hát hot trend Việt Nam mới nhất",
                "V-Pop hit thịnh hành top trending"
            ]
        case .unitedStates:
            return [
                "Top trending songs right now hits",
                "Billboard Hot 100 top songs",
                "Viral trending pop hip hop songs"
            ]
        case .japan:
            return [
                "J-Pop top trending songs Japan hits",
                "Oricon Billboard Japan top songs",
                "Japan viral trending hits"
            ]
        case .korea:
            return [
                "Melon K-Pop top trending songs Korea",
                "Korea top 100 chart songs",
                "K-Pop viral hits right now"
            ]
        }
    }

    var globalTrendingQuery: String {
        "Global Top 50 trending songs viral hits"
    }
}

enum LyricsFontScale: String, CaseIterable, Identifiable, Codable {
    case small = "Nhỏ"
    case medium = "Vừa"
    case large = "Lớn"

    var id: String { rawValue }

    var activeSize: CGFloat {
        switch self {
        case .small: return 22
        case .medium: return 27
        case .large: return 32
        }
    }

    var inactiveSize: CGFloat {
        activeSize - 2
    }
}

enum EQPreset: String, CaseIterable, Identifiable, Codable {
    case flat = "Phẳng"
    case bassBoost = "Tăng Bass"
    case pop = "Pop"
    case rock = "Rock"
    case vocal = "Giọng hát"
    case acoustic = "Acoustic"
    case lofi = "Lo-Fi"

    var id: String { rawValue }

    var gains: [Double] {
        switch self {
        case .flat: return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .bassBoost: return [6, 5, 4, 2, 0, 0, 0, 1, 1, 2]
        case .pop: return [-1, 2, 4, 3, 1, -1, 1, 2, 3, 2]
        case .rock: return [4, 3, 1, -1, -2, 0, 2, 4, 4, 3]
        case .vocal: return [-2, -2, -1, 2, 4, 5, 4, 2, 0, -1]
        case .acoustic: return [2, 2, 1, 0, 1, 1, 2, 3, 2, 1]
        case .lofi: return [3, 2, 1, 0, -1, -2, -3, -4, -5, -6]
        }
    }
}

extension URL {
    static func normalizedHTTPS(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("//") {
            return URL(string: "https:\(trimmed)")
        }
        return URL(string: trimmed)
    }

    /// Mirrors `ytm-rs/src/model.rs:sized` so artwork is crisp without pulling massive originals.
    static func sizedYouTubeThumbnail(_ raw: String, size: Int) -> URL? {
        let cleaned = raw.hasPrefix("//") ? "https:\(raw)" : raw
        if (cleaned.contains("googleusercontent.com") || cleaned.contains("ggpht.com")),
           let eqIndex = cleaned.lastIndex(of: "=") {
            let prefix = String(cleaned[..<eqIndex])
            return URL(string: "\(prefix)=w\(size)-h\(size)-l90-rj")
        }
        return normalizedHTTPS(cleaned)
    }

    /// Preserves Google/YouTube account avatar URL compatibility (`=s<size>-c`) without breaking signed avatar paths.
    static func sizedYouTubeAvatar(_ raw: String, size: Int = 256) -> URL? {
        let cleaned = raw.hasPrefix("//") ? "https:\(raw)" : raw
        guard !cleaned.isEmpty else { return nil }
        if (cleaned.contains("googleusercontent.com") || cleaned.contains("ggpht.com")),
           let eqIndex = cleaned.lastIndex(of: "=") {
            let prefix = String(cleaned[..<eqIndex])
            let suffix = String(cleaned[cleaned.index(after: eqIndex)...])
            // Keep signed/query URLs intact; upgrade standard `=s88-c...` size tags cleanly
            if suffix.hasPrefix("s") || suffix.hasPrefix("w") {
                return URL(string: "\(prefix)=s\(size)-c-k-c0x00ffffff-no-rj")
            }
        }
        return normalizedHTTPS(cleaned)
    }
}
