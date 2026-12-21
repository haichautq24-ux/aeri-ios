import Foundation
import SwiftUI

struct ArtistLink: Identifiable, Hashable, Codable, Sendable {
    var id: String { browseId ?? name }
    let name: String
    let browseId: String?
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
    case aeriGlass = "Aeri Glass"
    case appleMusic = "Apple Music"
    case oledDark = "OLED Đen Tuyền"

    var id: String { rawValue }
}

enum AccentPreset: String, CaseIterable, Identifiable, Codable {
    case cover = "Theo bìa đĩa (Aeri)"
    case applePink = "Hồng Apple Music"
    case aeriCoral = "Đỏ Aeri"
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
    /// Mirrors `ytm-rs/src/model.rs:sized` so artwork is crisp without pulling massive originals.
    static func sizedYouTubeThumbnail(_ raw: String, size: Int) -> URL? {
        if (raw.contains("googleusercontent.com") || raw.contains("ggpht.com")),
           let eqIndex = raw.lastIndex(of: "=") {
            let prefix = String(raw[..<eqIndex])
            return URL(string: "\(prefix)=w\(size)-h\(size)-l90-rj")
        }
        return URL(string: raw)
    }
}
