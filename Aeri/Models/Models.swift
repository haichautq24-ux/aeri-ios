import Foundation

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
        return joined.isEmpty ? "Unknown Artist" : joined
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
