import CryptoKit
import Foundation

enum InnerTubeError: LocalizedError {
    case invalidURL
    case httpError(status: Int, message: String)
    case unplayable(status: String, reason: String)
    case noAudioStream
    case signInRequired
    case malformedResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid YouTube Music URL."
        case let .httpError(status, message):
            return message.isEmpty ? "HTTP error \(status)." : "HTTP \(status): \(message)"
        case let .unplayable(status, reason):
            return "\(status): \(reason)"
        case .noAudioStream:
            return "No playable iOS audio stream found for this track."
        case .signInRequired:
            return "Please sign in with Google to access this section."
        case .malformedResponse:
            return "Unexpected response from YouTube Music."
        }
    }
}

/// Direct Swift port of `ytm-rs`'s `ytmapi.rs`, `innertube.rs`, `webmusic.rs`, and `ytm.rs`.
actor InnerTubeClient {
    static let shared = InnerTubeClient()

    private static let musicOrigin = "https://music.youtube.com"
    private static let youtubeOrigin = "https://www.youtube.com"
    private static let fallbackWebVersion = "1.20261006.10.00"
    private static let consentCookie = "SOCS=CAISAiAD"
    private static let webUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36"

    // Exact client profiles mirrored from `ytm-rs/src/innertube.rs`
    private static let visionOSUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    private static let iosProducerUA = "com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"

    private struct WebConfig: Codable {
        let version: String
        let visitorData: String
        let fetchedAt: TimeInterval
    }

    private let http: URLSession
    private var webConfig: WebConfig?
    private var session: GoogleSession?
    private var contentLocale: ContentLocale = .vietnam

    func setContentLocale(_ locale: ContentLocale) {
        contentLocale = locale
    }

    init(http: URLSession? = nil) {
        if let http {
            self.http = http
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 15
            cfg.timeoutIntervalForResource = 30
            cfg.httpShouldSetCookies = false
            self.http = URLSession(configuration: cfg)
        }
        self.session = KeychainStore.loadSession()
        if let cached = UserDefaults.standard.data(forKey: "aeri.webConfig"),
           let decoded = try? JSONDecoder().decode(WebConfig.self, from: cached) {
            self.webConfig = decoded
        }
    }

    // MARK: - Session Management

    func currentSession() -> GoogleSession? {
        session
    }

    func setSession(_ newSession: GoogleSession?) {
        session = newSession
        if let newSession {
            KeychainStore.saveSession(newSession)
        } else {
            KeychainStore.deleteSession()
        }
    }

    func signOut() {
        setSession(nil)
    }

    /// Generates `SAPISIDHASH` authorization header exactly as `ytm-rs/src/webmusic.rs`.
    static func sapisidAuthorization(cookie: String, origin: String = musicOrigin, timestamp: Int = Int(Date().timeIntervalSince1970)) -> String? {
        let temp = GoogleSession(cookie: cookie)
        let schemes: [(String, String)] = [
            ("SAPISIDHASH", "SAPISID"),
            ("SAPISID1PHASH", "__Secure-1PAPISID"),
            ("SAPISID3PHASH", "__Secure-3PAPISID")
        ]
        var parts: [String] = []
        for (scheme, key) in schemes {
            guard let sid = temp.cookieValue(named: key) else { continue }
            let input = "\(timestamp) \(sid) \(origin)"
            let digest = Insecure.SHA1.hash(data: Data(input.utf8))
            let hex = digest.map { String(format: "%02x", $0) }.joined()
            parts.append("\(scheme) \(timestamp)_\(hex)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    // MARK: - Web Visitor & Client Version

    private func ensureWebConfig(forceRefresh: Bool = false) async -> WebConfig {
        let now = Date().timeIntervalSince1970
        if !forceRefresh, let cfg = webConfig, !cfg.visitorData.isEmpty, (now - cfg.fetchedAt) < 24 * 3600 {
            return cfg
        }
        if let fresh = try? await scrapeWebConfig() {
            webConfig = fresh
            if let data = try? JSONEncoder().encode(fresh) {
                UserDefaults.standard.set(data, forKey: "aeri.webConfig")
            }
            return fresh
        }
        return webConfig ?? WebConfig(version: Self.fallbackWebVersion, visitorData: "", fetchedAt: 0)
    }

    private func scrapeWebConfig() async throws -> WebConfig {
        guard let url = URL(string: Self.musicOrigin) else { throw InnerTubeError.invalidURL }
        var req = URLRequest(url: url)
        req.setValue(Self.webUA, forHTTPHeaderField: "User-Agent")
        req.setValue(Self.consentCookie, forHTTPHeaderField: "Cookie")

        let (data, response) = try await http.data(for: req)
        let html = String(decoding: data, as: UTF8.self)

        var visitorData: String?
        if let httpResp = response as? HTTPURLResponse,
           let setCookie = httpResp.value(forHTTPHeaderField: "Set-Cookie"),
           let range = setCookie.range(of: "__Secure-YEC=") {
            let tail = setCookie[range.upperBound...]
            let value = String(tail.prefix { $0 != ";" && $0 != "," })
            if !value.isEmpty { visitorData = value }
        }
        if visitorData == nil {
            visitorData = Self.extractBetween(html, start: "\"VISITOR_DATA\":\"", end: "\"")
        }
        let version = Self.extractBetween(html, start: "\"INNERTUBE_CLIENT_VERSION\":\"", end: "\"")
            ?? Self.extractBetween(html, start: "\"INNERTUBE_CONTEXT_CLIENT_VERSION\":\"", end: "\"")
            ?? Self.fallbackWebVersion

        return WebConfig(
            version: version,
            visitorData: visitorData ?? "",
            fetchedAt: Date().timeIntervalSince1970
        )
    }

    static func extractBetween(_ text: String, start: String, end: String) -> String? {
        guard let startRange = text.range(of: start) else { return nil }
        let rest = text[startRange.upperBound...]
        guard let endRange = rest.range(of: end) else { return nil }
        let value = String(rest[..<endRange.lowerBound])
        return value.isEmpty ? nil : value
    }

    // MARK: - Core WEB_REMIX Request

    func callWebRemix(endpoint: String, body: [String: Any], authenticated: Bool = true) async throws -> [String: Any] {
        do {
            return try await callWebRemixOnce(endpoint: endpoint, body: body, authenticated: authenticated, forceFreshConfig: false)
        } catch let InnerTubeError.httpError(status, _) where status == 400 || status == 403 {
            try? await Task.sleep(for: .milliseconds(500))
            return try await callWebRemixOnce(endpoint: endpoint, body: body, authenticated: authenticated, forceFreshConfig: status == 400)
        }
    }

    private func callWebRemixOnce(
        endpoint: String,
        body: [String: Any],
        authenticated: Bool,
        forceFreshConfig: Bool
    ) async throws -> [String: Any] {
        let cfg = await ensureWebConfig(forceRefresh: forceFreshConfig)
        let activeSession = authenticated ? session : nil
        let visitor = activeSession?.visitorData ?? cfg.visitorData

        guard let url = URL(string: "\(Self.musicOrigin)/youtubei/v1/\(endpoint)?prettyPrint=false") else {
            throw InnerTubeError.invalidURL
        }

        let hl = contentLocale.hl
        let gl = contentLocale.gl
        let tz = TimeZone.current

        var payload = body
        payload["context"] = [
            "client": [
                "clientName": "WEB_REMIX",
                "clientVersion": cfg.version,
                "platform": "DESKTOP",
                "originalUrl": Self.musicOrigin,
                "visitorData": visitor,
                "hl": hl,
                "gl": gl,
                "timeZone": tz.identifier,
                "utcOffsetMinutes": tz.secondsFromGMT() / 60
            ],
            "request": ["useSsl": true],
            "user": ["lockedSafetyMode": false]
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.webUA, forHTTPHeaderField: "User-Agent")
        req.setValue(Self.musicOrigin, forHTTPHeaderField: "Origin")
        req.setValue(Self.musicOrigin, forHTTPHeaderField: "X-Origin")
        req.setValue(Self.musicOrigin, forHTTPHeaderField: "Referer")
        req.setValue("67", forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue(cfg.version, forHTTPHeaderField: "X-YouTube-Client-Version")
        if !visitor.isEmpty {
            req.setValue(visitor, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }

        if let activeSession, let authHeader = Self.sapisidAuthorization(cookie: activeSession.cookie, origin: Self.musicOrigin) {
            req.setValue(activeSession.cookie, forHTTPHeaderField: "Cookie")
            req.setValue(authHeader, forHTTPHeaderField: "Authorization")
            req.setValue("0", forHTTPHeaderField: "X-Goog-AuthUser")
        } else {
            req.setValue(Self.consentCookie, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await http.data(for: req)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(statusCode) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?
                .dict("error")?.string("message") ?? ""
            throw InnerTubeError.httpError(status: statusCode, message: msg)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InnerTubeError.malformedResponse
        }
        return json
    }

    private static let fallbackYouTubeWebVersion = "2.20250601.00.00"

    /// Authenticated POST against regular YouTube (`www.youtube.com/youtubei/v1`, `clientName: WEB`)
    /// so we can extract the signed-in YouTube account avatar and full YouTube Watch History (`FEhistory`).
    private func callYouTubeWeb(endpoint: String, body: [String: Any], authenticated: Bool = true) async throws -> [String: Any] {
        guard let url = URL(string: "\(Self.youtubeOrigin)/youtubei/v1/\(endpoint)?prettyPrint=false") else {
            throw InnerTubeError.invalidURL
        }
        let activeSession = authenticated ? session : nil
        let hl = contentLocale.hl
        let gl = contentLocale.gl
        let tz = TimeZone.current

        var payload = body
        payload["context"] = [
            "client": [
                "clientName": "WEB",
                "clientVersion": Self.fallbackYouTubeWebVersion,
                "platform": "DESKTOP",
                "originalUrl": Self.youtubeOrigin,
                "hl": hl,
                "gl": gl,
                "timeZone": tz.identifier,
                "utcOffsetMinutes": tz.secondsFromGMT() / 60
            ],
            "request": ["useSsl": true],
            "user": ["lockedSafetyMode": false]
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.webUA, forHTTPHeaderField: "User-Agent")
        req.setValue(Self.youtubeOrigin, forHTTPHeaderField: "Origin")
        req.setValue(Self.youtubeOrigin, forHTTPHeaderField: "X-Origin")
        req.setValue("\(Self.youtubeOrigin)/", forHTTPHeaderField: "Referer")
        req.setValue("1", forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue(Self.fallbackYouTubeWebVersion, forHTTPHeaderField: "X-YouTube-Client-Version")

        if let activeSession, let authHeader = Self.sapisidAuthorization(cookie: activeSession.cookie, origin: Self.youtubeOrigin) {
            req.setValue(activeSession.cookie, forHTTPHeaderField: "Cookie")
            req.setValue(authHeader, forHTTPHeaderField: "Authorization")
            req.setValue("0", forHTTPHeaderField: "X-Goog-AuthUser")
        } else {
            req.setValue(Self.consentCookie, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await http.data(for: req)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(statusCode) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?
                .dict("error")?.string("message") ?? ""
            throw InnerTubeError.httpError(status: statusCode, message: msg)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InnerTubeError.malformedResponse
        }
        return json
    }

    // MARK: - Audio Stream Resolution (VISIONOS + HLS + IOS_PRODUCER)

    /// Resolves an iOS AVPlayer-compatible audio stream honoring the requested quality tier:
    /// - `.low`: HE-AAC itag 139 (~48 kbps, minimal data usage) -> fallback 140 -> HLS 234
    /// - `.medium`: AAC-LC itag 140 (~128 kbps) -> fallback HLS 234 -> 139
    /// - `.high`: HLS audio itag 234 (highest AAC stream) -> fallback 140 -> 139
    func resolvePlayableStream(videoId: String, quality: AudioQuality = .high) async throws -> StreamSource {
        let cfg = await ensureWebConfig()
        do {
            let resp = try await fetchPlayer(videoId: videoId, visitorData: cfg.visitorData, client: .visionOS)
            if let stream = await pickStream(from: resp, userAgent: Self.visionOSUA, quality: quality) {
                return stream
            }
        } catch {
            // Fall through to IOS_PRODUCER (Made for Kids / region edge cases)
        }

        let producerResp = try await fetchPlayer(videoId: videoId, visitorData: cfg.visitorData, client: .iosProducer)
        if let stream = await pickStream(from: producerResp, userAgent: Self.iosProducerUA, quality: quality) {
            return stream
        }
        throw InnerTubeError.noAudioStream
    }

    private func pickStream(from resp: [String: Any], userAgent: String, quality: AudioQuality) async -> StreamSource? {
        switch quality {
        case .low:
            if let aacLow = pickAACStream(from: resp, userAgent: userAgent, preferredItags: [139, 140]) {
                return aacLow
            }
            return await pickHLSStream(from: resp, userAgent: userAgent)
        case .medium:
            if let aacMed = pickAACStream(from: resp, userAgent: userAgent, preferredItags: [140, 139]) {
                return aacMed
            }
            return await pickHLSStream(from: resp, userAgent: userAgent)
        case .high:
            if let hls = await pickHLSStream(from: resp, userAgent: userAgent) {
                return hls
            }
            return pickAACStream(from: resp, userAgent: userAgent, preferredItags: [140, 139])
        }
    }

    /// Resolves a direct downloadable AAC (.m4a) URL (itag 140 preferred, 139 fallback).
    func resolveDownloadableAAC(videoId: String) async throws -> StreamSource {
        let cfg = await ensureWebConfig()
        if let resp = try? await fetchPlayer(videoId: videoId, visitorData: cfg.visitorData, client: .visionOS),
           let aac = pickAACStream(from: resp, userAgent: Self.visionOSUA) {
            return aac
        }
        let producerResp = try await fetchPlayer(videoId: videoId, visitorData: cfg.visitorData, client: .iosProducer)
        if let aac = pickAACStream(from: producerResp, userAgent: Self.iosProducerUA) {
            return aac
        }
        throw InnerTubeError.noAudioStream
    }

    private enum PlayerClient {
        case visionOS
        case iosProducer

        var name: String {
            switch self {
            case .visionOS: return "VISIONOS"
            case .iosProducer: return "IOS_PRODUCER"
            }
        }

        var id: String {
            switch self {
            case .visionOS: return "101"
            case .iosProducer: return "92"
            }
        }

        var version: String {
            switch self {
            case .visionOS: return "1.02"
            case .iosProducer: return "0.147.945"
            }
        }

        var userAgent: String {
            switch self {
            case .visionOS: return InnerTubeClient.visionOSUA
            case .iosProducer: return InnerTubeClient.iosProducerUA
            }
        }

        var model: String {
            switch self {
            case .visionOS: return "RealityDevice17,1"
            case .iosProducer: return "iPhone16,2"
            }
        }

        var osName: String {
            switch self {
            case .visionOS: return "visionOS"
            case .iosProducer: return "iPhone"
            }
        }

        var osVersion: String {
            switch self {
            case .visionOS: return "26.5.23O471"
            case .iosProducer: return "18.3.2.22D82"
            }
        }
    }

    private func fetchPlayer(videoId: String, visitorData: String, client: PlayerClient) async throws -> [String: Any] {
        guard let url = URL(string: "\(Self.youtubeOrigin)/youtubei/v1/player?prettyPrint=false") else {
            throw InnerTubeError.invalidURL
        }
        let body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": client.name,
                    "clientVersion": client.version,
                    "deviceMake": "Apple",
                    "deviceModel": client.model,
                    "userAgent": client.userAgent,
                    "osName": client.osName,
                    "osVersion": client.osVersion,
                    "hl": "en",
                    "gl": "US",
                    "visitorData": visitorData
                ]
            ],
            "videoId": videoId,
            "contentCheckOk": true,
            "racyCheckOk": true
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(client.id, forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue(client.version, forHTTPHeaderField: "X-YouTube-Client-Version")
        req.setValue(Self.youtubeOrigin, forHTTPHeaderField: "Origin")
        if !visitorData.isEmpty {
            req.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }

        let (data, response) = try await http.data(for: req)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(statusCode) else {
            throw InnerTubeError.httpError(status: statusCode, message: "Player request failed")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InnerTubeError.malformedResponse
        }
        let playability = json.dict("playabilityStatus")
        let status = playability?.string("status") ?? "UNPLAYABLE"
        guard status == "OK" else {
            let reason = playability?.string("reason") ?? "Unavailable"
            throw InnerTubeError.unplayable(status: status, reason: reason)
        }
        return json
    }

    private func pickHLSStream(from resp: [String: Any], userAgent: String) async -> StreamSource? {
        guard let masterString = resp.dict("streamingData")?.string("hlsManifestUrl"),
              let masterURL = URL(string: masterString) else {
            return nil
        }

        let formats = resp.dict("streamingData")?.array("adaptiveFormats") ?? []
        let aac140 = Self.pickOriginalFormat(formats: formats, itag: 140)
        let originalTrackId = aac140?.dict("audioTrack")?.string("id")
        let durationMs = Double(aac140?.string("approxDurationMs") ?? "") ?? Double(resp.dict("videoDetails")?.string("lengthSeconds") ?? "").map { $0 * 1000 }

        var req = URLRequest(url: masterURL)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let (data, _) = try? await http.data(for: req),
           let masterText = String(data: data, encoding: .utf8),
           let audioMediaURI = Self.parseHLSAudioPlaylist(master: masterText, group: "234", preferredTrackId: originalTrackId),
           let mediaURL = URL(string: audioMediaURI) {
            return StreamSource(
                url: mediaURL,
                isHLS: true,
                itag: 234,
                durationSeconds: durationMs.map { $0 / 1000.0 },
                userAgent: userAgent
            )
        }

        return StreamSource(
            url: masterURL,
            isHLS: true,
            itag: 234,
            durationSeconds: durationMs.map { $0 / 1000.0 },
            userAgent: userAgent
        )
    }

    private func pickAACStream(from resp: [String: Any], userAgent: String, preferredItags: [Int] = [140, 139]) -> StreamSource? {
        let formats = resp.dict("streamingData")?.array("adaptiveFormats") ?? []
        for itag in preferredItags {
            if let fmt = Self.pickOriginalFormat(formats: formats, itag: itag),
               let urlStr = fmt.string("url"),
               let url = URL(string: urlStr) {
                let durMs = Double(fmt.string("approxDurationMs") ?? "")
                return StreamSource(
                    url: url,
                    isHLS: false,
                    itag: itag,
                    durationSeconds: durMs.map { $0 / 1000.0 },
                    userAgent: userAgent
                )
            }
        }
        return nil
    }

    /// Mirrors `ytm-rs/src/innertube.rs:audio_format` to avoid dubbed tracks on multi-language videos.
    static func pickOriginalFormat(formats: [[String: Any]], itag: Int) -> [String: Any]? {
        let matches = formats.filter { $0.int("itag") == itag }
        if let original = matches.first(where: { fmt in
            guard let xtags = fmt.string("xtags") else { return false }
            return isOriginalXtags(xtags)
        }) {
            return original
        }
        if let defaultTrack = matches.first(where: { $0.dict("audioTrack")?.bool("audioIsDefault") == true }) {
            return defaultTrack
        }
        return matches.first
    }

    static func isOriginalXtags(_ xtags: String) -> Bool {
        var b64 = xtags
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 { b64 += String(repeating: "=", count: 4 - rem) }
        guard let raw = Data(base64Encoded: b64) else { return false }
        let needle = Data([0x05]) + Data("acont".utf8) + Data([0x12, 0x08]) + Data("original".utf8)
        return raw.range(of: needle) != nil
    }

    /// Mirrors `ytm-rs/src/innertube.rs:hls_audio_playlist`.
    static func parseHLSAudioPlaylist(master: String, group: String, preferredTrackId: String?) -> String? {
        let groupMarker = "GROUP-ID=\"\(group)\""
        let lines = master
            .components(separatedBy: .newlines)
            .filter { $0.hasPrefix("#EXT-X-MEDIA:") && $0.contains("TYPE=AUDIO") && $0.contains(groupMarker) && $0.contains("URI=\"") }

        let chosen: String?
        if let preferredTrackId {
            let marker = "YT-EXT-AUDIO-CONTENT-ID=\"\(preferredTrackId)\""
            chosen = lines.first(where: { $0.contains(marker) }) ?? lines.first
        } else {
            chosen = lines.first
        }
        guard let chosen, let uri = extractBetween(chosen, start: "URI=\"", end: "\"") else { return nil }
        return uri
    }

    // MARK: - Home Feed

    func fetchHome(params: String? = nil) async throws -> HomeFeed {
        var body: [String: Any] = ["browseId": "FEmusic_home"]
        if let params { body["params"] = params }
        let json = try await callWebRemix(endpoint: "browse", body: body, authenticated: true)
        return Self.parseHome(json)
    }

    /// Loads additional Home shelves via InnerTube continuation token (`ytm-rs/src/ytm.rs:home_more`).
    func fetchHomeMore(continuation token: String) async throws -> HomeFeed {
        let json = try await callWebRemix(endpoint: "browse", body: ["continuation": token], authenticated: true)
        let sec = json.dict("continuationContents")?.dict("sectionListContinuation")
        let shelves = Self.parseShelves(sec?.array("contents") ?? [])
        let nextToken = Self.extractContinuationToken(from: sec)
        return HomeFeed(chips: [], shelves: shelves, continuation: nextToken)
    }

    /// Lightweight single-endpoint song search used by RecommendationEngine for genre Mixes.
    func searchSongsOnly(query: String) async throws -> [Track] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let json = try await callWebRemix(
            endpoint: "search",
            body: ["query": trimmed, "params": "EgWKAQIIAWoQEAMQBBAJEAoQBRAREBAQFQ%3D%3D"],
            authenticated: true
        )
        return Self.extractSearchRows(json).compactMap { Self.parseListItemTrack($0) }
    }

    func fetchExplore() async throws -> HomeFeed {
        let json = try await callWebRemix(endpoint: "browse", body: ["browseId": "FEmusic_explore"], authenticated: true)
        return Self.parseHome(json)
    }

    /// Charts for the selected country (`FEmusic_charts`), mirroring `ytm-rs/src/ytm.rs:charts`,
    /// prioritizing audio song charts ahead of music-video-only playlists.
    func fetchCharts() async throws -> ChartsResult {
        let body: [String: Any] = [
            "browseId": "FEmusic_charts",
            "params": "sgYPRkVtdXNpY19leHBsb3Jl",
            "formData": ["selectedValues": [contentLocale.gl]]
        ]
        let json = try await callWebRemix(endpoint: "browse", body: body, authenticated: false)
        let sections = json
            .dict("contents")?
            .dict("singleColumnBrowseResultsRenderer")?
            .array("tabs")
            .first?
            .dict("tabRenderer")?
            .dict("content")?
            .dict("sectionListRenderer")?
            .array("contents") ?? []

        var playlists: [MediaCard] = []
        var topTracks: [Track] = []
        for section in sections {
            for entry in section.dict("musicCarouselShelfRenderer")?.array("contents") ?? [] {
                if let twoRow = entry.dict("musicTwoRowItemRenderer"),
                   let card = Self.parseTwoRowCard(twoRow) {
                    if case .playlist = card.target {
                        playlists.append(card)
                    }
                } else if let track = Self.parseListItemTrack(entry), topTracks.count < 80 {
                    topTracks.append(track)
                }
            }
        }
        return ChartsResult(
            playlists: Self.prioritizeSongPlaylistsOverVideos(playlists),
            topTracks: RecommendationEngine.deduplicateTracks(topTracks)
        )
    }

    /// Reorders chart/featured playlists so audio song & top-hit playlists appear ahead of music-video-only charts.
    static func prioritizeSongPlaylistsOverVideos(_ cards: [MediaCard]) -> [MediaCard] {
        let indexed = Array(cards.enumerated())
        return indexed.sorted { lhs, rhs in
            let lScore = playlistSongPriorityScore(lhs.element)
            let rScore = playlistSongPriorityScore(rhs.element)
            if lScore != rScore { return lScore > rScore }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private static func playlistSongPriorityScore(_ card: MediaCard) -> Int {
        let text = "\(card.title) \(card.subtitle)".lowercased()
        let isVideoOnly = text.contains("video")
        let isSongChart = text.contains("bài hát") || text.contains("song") || text.contains("hit") || text.contains("trending") || text.contains("thịnh hành") || text.contains("bxh")
        if isSongChart && !isVideoOnly { return 2 }
        if !isVideoOnly { return 1 }
        return 0
    }

    /// Builds rich Top Trending song playlists & expanded trending track list prioritizing actual trending audio songs
    /// (not just trending music videos).
    func fetchFeaturedTrendingBundle() async -> FeaturedTrendingBundle {
        let locale = contentLocale
        async let chartsTask = try? fetchCharts()

        let songQueries = locale.trendingSongQueries
        let globalQuery = locale.globalTrendingQuery

        var regionalTrendingSongs: [Track] = []
        var globalTrendingSongs: [Track] = []

        await withTaskGroup(of: (Bool, [Track]).self) { group in
            for q in songQueries {
                group.addTask {
                    let tracks = (try? await self.searchSongsOnly(query: q)) ?? []
                    return (false, tracks)
                }
            }
            group.addTask {
                let tracks = (try? await self.searchSongsOnly(query: globalQuery)) ?? []
                return (true, tracks)
            }
            for await (isGlobal, tracks) in group {
                if isGlobal {
                    globalTrendingSongs.append(contentsOf: tracks)
                } else {
                    regionalTrendingSongs.append(contentsOf: tracks)
                }
            }
        }

        let charts = await chartsTask
        let chartTracks = charts?.topTracks ?? []

        // Prioritize real trending audio songs first, enriched with official Chart top tracks
        let combinedTrending = RecommendationEngine.deduplicateTracks(regionalTrendingSongs + chartTracks + globalTrendingSongs)
        let regionalMixTracks = Array(RecommendationEngine.deduplicateTracks(regionalTrendingSongs + chartTracks).prefix(45))
        let globalMixTracks = Array(RecommendationEngine.deduplicateTracks(globalTrendingSongs + chartTracks).prefix(35))

        var featured: [AutoPlaylist] = []
        if !regionalMixTracks.isEmpty {
            featured.append(
                AutoPlaylist(
                    id: "featured-top-trending-\(locale.rawValue)",
                    title: "Top Trending Hiện Nay",
                    subtitle: "BXH bài hát thịnh hành nhất hiện tại • \(regionalMixTracks.count) bài hát",
                    genre: locale == .vietnam ? .vpop : .popInternational,
                    seedLabel: "Ưu tiên các bài hát đang thuộc top trending hiện nay",
                    tracks: regionalMixTracks
                )
            )
        }
        if !globalMixTracks.isEmpty {
            let regionalIds = Set(regionalMixTracks.prefix(15).map(\.id))
            let distinctGlobal = globalMixTracks.filter { !regionalIds.contains($0.id) }
            let finalGlobal = distinctGlobal.count >= 12 ? distinctGlobal : globalMixTracks
            featured.append(
                AutoPlaylist(
                    id: "featured-global-trending",
                    title: "Thịnh Hành Toàn Cầu",
                    subtitle: "Top bài hát viral & bảng xếp hạng quốc tế • \(finalGlobal.count) bài hát",
                    genre: .popInternational,
                    seedLabel: "Các ca khúc đang dẫn đầu xu hướng toàn cầu",
                    tracks: finalGlobal
                )
            )
        }

        return FeaturedTrendingBundle(
            featuredPlaylists: featured,
            chartPlaylists: charts?.playlists ?? [],
            trendingTracks: Array(combinedTrending.prefix(60))
        )
    }

    /// Moods & genres with their YouTube stripe colors (`FEmusic_moods_and_genres`).
    func fetchMoodGroups() async throws -> [MoodGroup] {
        let json = try await callWebRemix(endpoint: "browse", body: ["browseId": "FEmusic_moods_and_genres"], authenticated: true)
        let sections = json
            .dict("contents")?
            .dict("singleColumnBrowseResultsRenderer")?
            .array("tabs")
            .first?
            .dict("tabRenderer")?
            .dict("content")?
            .dict("sectionListRenderer")?
            .array("contents") ?? []

        return sections.compactMap { section in
            guard let grid = section.dict("gridRenderer"),
                  let title = Self.runsText(grid.dict("header")?.dict("gridHeaderRenderer")?.dict("title")) else {
                return nil
            }
            let moods: [MoodItem] = grid.array("items").compactMap { item in
                guard let btn = item.dict("musicNavigationButtonRenderer"),
                      let label = Self.runsText(btn.dict("buttonText")),
                      let params = btn.dict("clickCommand")?.dict("browseEndpoint")?.string("params") else {
                    return nil
                }
                let rawColor = (btn.dict("solid")?["leftStripeColor"] as? NSNumber)?.uint32Value ?? 0
                return MoodItem(title: label, params: params, stripeARGB: rawColor)
            }
            return moods.isEmpty ? nil : MoodGroup(title: title, moods: moods)
        }
    }

    func fetchMoodDetail(params: String, fallbackTitle: String) async throws -> MoodCategoryDetail {
        let json = try await callWebRemix(
            endpoint: "browse",
            body: ["browseId": "FEmusic_moods_and_genres_category", "params": params],
            authenticated: true
        )
        let title = Self.runsText(json.dict("header")?.dict("musicHeaderRenderer")?.dict("title")) ?? fallbackTitle
        let sections = json
            .dict("contents")?
            .dict("singleColumnBrowseResultsRenderer")?
            .array("tabs")
            .first?
            .dict("tabRenderer")?
            .dict("content")?
            .dict("sectionListRenderer")?
            .array("contents") ?? []
        return MoodCategoryDetail(title: title, shelves: Self.parseShelves(sections))
    }

    func fetchNewAlbums() async throws -> [MediaCard] {
        let json = try await callWebRemix(endpoint: "browse", body: ["browseId": "FEmusic_new_releases_albums"], authenticated: true)
        return Self.parseGridCards(in: json)
    }

    static func parseHome(_ json: [String: Any]) -> HomeFeed {
        let sectionList = json
            .dict("contents")?
            .dict("singleColumnBrowseResultsRenderer")?
            .array("tabs")
            .first?
            .dict("tabRenderer")?
            .dict("content")?
            .dict("sectionListRenderer")

        let chipDicts = sectionList?
            .dict("header")?
            .dict("chipCloudRenderer")?
            .array("chips") ?? []

        let chips: [HomeChip] = chipDicts.compactMap { item in
            guard let renderer = item.dict("chipCloudChipRenderer"),
                  let title = runsText(renderer.dict("text")) else { return nil }
            let selected = renderer.bool("isSelected") ?? false
            let endpoint = selected ? renderer.dict("onDeselectedCommand") : renderer.dict("navigationEndpoint")
            let params = endpoint?.dict("browseEndpoint")?.string("params")
            return HomeChip(title: title, params: params, isSelected: selected)
        }

        let shelves = parseShelves(sectionList?.array("contents") ?? [])
        let nextToken = extractContinuationToken(from: sectionList)
        return HomeFeed(chips: chips, shelves: shelves, continuation: nextToken)
    }

    private static func extractContinuationToken(from sectionList: [String: Any]?) -> String? {
        sectionList?
            .array("continuations")
            .first?
            .dict("nextContinuationData")?
            .string("continuation")
    }

    // MARK: - Search

    func search(query: String) async throws -> SearchResults {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return SearchResults() }

        async let leadJSON = callWebRemix(endpoint: "search", body: ["query": trimmed], authenticated: true)
        async let songsJSON = callWebRemix(
            endpoint: "search",
            body: ["query": trimmed, "params": "EgWKAQIIAWoQEAMQBBAJEAoQBRAREBAQFQ%3D%3D"],
            authenticated: true
        )
        async let albumsJSON = callWebRemix(
            endpoint: "search",
            body: ["query": trimmed, "params": "EgWKAQIYAWoQEAMQBBAJEAoQBRAREBAQFQ%3D%3D"],
            authenticated: true
        )
        async let artistsJSON = callWebRemix(
            endpoint: "search",
            body: ["query": trimmed, "params": "EgWKAQIgAWoQEAMQBBAJEAoQBRAREBAQFQ%3D%3D"],
            authenticated: true
        )
        async let playlistsJSON = callWebRemix(
            endpoint: "search",
            body: ["query": trimmed, "params": "EgeKAQQoAEABahIQAxAEEAkQDhAKEAUQERAQEBU%3D"],
            authenticated: true
        )

        var result = SearchResults()
        if let lead = try? await leadJSON {
            result.topResult = Self.parseTopSearchResult(lead)
        }
        if let songs = try? await songsJSON {
            result.songs = Self.extractSearchRows(songs).compactMap { Self.parseListItemTrack($0) }
        }
        if let albums = try? await albumsJSON {
            result.albums = Self.extractSearchRows(albums).compactMap { Self.parseListItemCard($0) }
        }
        if let artists = try? await artistsJSON {
            result.artists = Self.extractSearchRows(artists).compactMap { Self.parseListItemCard($0) }
        }
        if let playlists = try? await playlistsJSON {
            result.playlists = Self.extractSearchRows(playlists).compactMap { Self.parseListItemCard($0) }
        }
        return result
    }

    /// Live search suggestions while typing (`ytm-rs/src/ytm.rs:suggestions`):
    /// returns query completions + direct playable song/artist/album hits.
    func fetchSearchSuggestions(input: String) async throws -> (queries: [String], cards: [MediaCard]) {
        let json = try await callWebRemix(
            endpoint: "music/get_search_suggestions",
            body: ["input": input],
            authenticated: true
        )
        return Self.parseSearchSuggestions(json)
    }

    static func parseSearchSuggestions(_ json: [String: Any]) -> (queries: [String], cards: [MediaCard]) {
        var items: [[String: Any]] = []
        for section in json.array("contents") {
            items.append(contentsOf: section.dict("searchSuggestionsSectionRenderer")?.array("contents") ?? [])
            for child in section.dict("sectionListRenderer")?.array("contents") ?? [] {
                items.append(contentsOf: child.dict("musicShelfRenderer")?.array("contents") ?? [])
            }
        }

        var queries: [String] = []
        var seenQueries = Set<String>()
        var cards: [MediaCard] = []

        for item in items {
            if let past = item.dict("historySuggestionRenderer"),
               let q = runsText(past.dict("suggestion")),
               seenQueries.insert(q.lowercased()).inserted {
                queries.append(q)
                continue
            }
            if let sugg = item.dict("searchSuggestionRenderer"),
               let q = runsText(sugg.dict("suggestion")),
               seenQueries.insert(q.lowercased()).inserted {
                queries.append(q)
                continue
            }
            if item.dict("musicResponsiveListItemRenderer") != nil {
                if let card = parseListItemCard(item) {
                    cards.append(card)
                } else if let track = parseListItemTrack(item) {
                    let card = MediaCard(
                        id: "sugg-song-\(track.id)",
                        title: track.title,
                        subtitle: track.artistLine,
                        thumbnailURL: track.thumbnailURL,
                        isRound: false,
                        target: .song(track)
                    )
                    cards.append(card)
                }
            }
        }
        return (queries, cards)
    }

    // MARK: - Collection (Album / Playlist / Liked Music)

    func fetchCollection(id: String, isAlbum: Bool) async throws -> CollectionDetail {
        let browseId: String
        if isAlbum {
            browseId = id
        } else if id.hasPrefix("VL") || id.hasPrefix("FEmusic") {
            browseId = id
        } else {
            browseId = "VL\(id)"
        }
        let json = try await callWebRemix(endpoint: "browse", body: ["browseId": browseId], authenticated: true)
        return Self.parseCollection(json, fallbackId: id, isAlbum: isAlbum)
    }

    // MARK: - Artist (with up to 50 top songs via full songs endpoint + artist song search)

    func fetchArtist(id: String) async throws -> ArtistDetail {
        let json = try await callWebRemix(endpoint: "browse", body: ["browseId": id], authenticated: true)
        let base = Self.parseArtist(json, id: id)
        var expandedSongs = base.topSongs

        // 1. Follow YouTube Music's "See all songs" bottomEndpoint (`VLOLAK...` / `MPAD...`) for up to 50 top songs
        if expandedSongs.count < 50, let songsEndpoint = Self.extractArtistSongsEndpoint(from: json) {
            var body: [String: Any] = ["browseId": songsEndpoint.browseId]
            if let params = songsEndpoint.params, !params.isEmpty {
                body["params"] = params
            }
            if let songsJson = try? await callWebRemix(endpoint: "browse", body: body, authenticated: true) {
                let shelf = Self.findDict(in: songsJson, key: "musicPlaylistShelfRenderer")
                    ?? Self.findDict(in: songsJson, key: "musicShelfRenderer")
                let fetched = (shelf?.array("contents") ?? []).compactMap {
                    Self.parseListItemTrack($0, fallbackArtwork: base.thumbnailURL)
                }
                expandedSongs = RecommendationEngine.deduplicateTracks(expandedSongs + fetched)
            }
        }

        // 2. Top up to 50 songs via artist song searches when the artist page exposes fewer than 50 tracks
        if expandedSongs.count < 50 && !base.name.isEmpty && base.name != "Artist" {
            async let primarySearch = (try? await searchSongsOnly(query: base.name)) ?? []
            async let secondarySearch = (try? await searchSongsOnly(query: "\(base.name) top songs hits")) ?? []
            let firstHits = await primarySearch
            let secondHits = await secondarySearch
            let searched = RecommendationEngine.deduplicateTracks(firstHits + secondHits)
            let normArtist = base.name.lowercased()
            let exactArtist = searched.filter { $0.artistLine.lowercased().contains(normArtist) }
            let others = searched.filter { !$0.artistLine.lowercased().contains(normArtist) }
            expandedSongs = RecommendationEngine.deduplicateTracks(expandedSongs + exactArtist + others)
        }

        return ArtistDetail(
            id: base.id,
            name: base.name,
            description: base.description,
            subscribers: base.subscribers,
            thumbnailURL: base.thumbnailURL,
            topSongs: Array(expandedSongs.prefix(50)),
            shelves: base.shelves
        )
    }

    static func extractArtistSongsEndpoint(from json: [String: Any]) -> (browseId: String, params: String?)? {
        let contents = json
            .dict("contents")?
            .dict("singleColumnBrowseResultsRenderer")?
            .array("tabs")
            .first?
            .dict("tabRenderer")?
            .dict("content")?
            .dict("sectionListRenderer")?
            .array("contents") ?? []

        for item in contents {
            guard let shelf = item.dict("musicShelfRenderer"),
                  let browse = shelf.dict("bottomEndpoint")?.dict("browseEndpoint")
                    ?? shelf.dict("title")?.array("runs").first?.dict("navigationEndpoint")?.dict("browseEndpoint"),
                  let browseId = browse.string("browseId"), !browseId.isEmpty else {
                continue
            }
            return (browseId: browseId, params: browse.string("params"))
        }
        return nil
    }

    // MARK: - Library & YouTube Account Sync (Signed-In)

    /// Fetches the signed-in YouTube account name & avatar URL, querying regular YouTube (`WEB`)
    /// first and falling back to YouTube Music (`WEB_REMIX`).
    func fetchAccountInfo() async throws -> (name: String?, avatarURL: URL?) {
        guard session != nil else { throw InnerTubeError.signInRequired }

        async let ytWebJSON = try? callYouTubeWeb(endpoint: "account/account_menu", body: [:], authenticated: true)
        async let ytmJSON = try? callWebRemix(endpoint: "account/account_menu", body: [:], authenticated: true)

        let ytInfo = (await ytWebJSON).flatMap { Self.parseAccountMenu($0) }
        let ytmInfo = (await ytmJSON).flatMap { Self.parseAccountMenu($0) }

        let name = ytInfo?.name ?? ytmInfo?.name
        let avatar = ytInfo?.avatarURL ?? ytmInfo?.avatarURL
        return (name, avatar)
    }

    static func parseAccountMenu(_ json: [String: Any]) -> (name: String?, avatarURL: URL?)? {
        guard let header = Self.findDict(in: json, key: "activeAccountHeaderRenderer") else {
            return nil
        }
        let name = Self.runsText(header.dict("accountName"))
        let thumb = Self.bestThumbnail(in: header.dict("accountPhoto"))
        let normalizedAvatar = thumb.flatMap { URL.sizedYouTubeAvatar($0.absoluteString, size: 256) ?? $0 }
        return (name, normalizedAvatar)
    }

    /// Fetches the signed-in YouTube account's Watch History (`FEhistory` on `www.youtube.com`)
    /// merged with YouTube Music listening history (`FEmusic_history`), filtering out non-music videos
    /// so watch history powers accurate music recommendations immediately after login.
    func fetchAccountHistory() async throws -> [Track] {
        guard session != nil else { throw InnerTubeError.signInRequired }

        async let watchHistoryTask: [Track] = (try? await fetchYouTubeWatchHistory()) ?? []
        async let musicHistoryTask: [Track] = (try? await fetchYouTubeMusicHistory()) ?? []

        let ytWatchTracks = await watchHistoryTask
        let ytmTracks = await musicHistoryTask

        // Interleave YouTube Music history & YouTube Watch History music tracks (deduplicated, newest first)
        return RecommendationEngine.deduplicateTracks(ytWatchTracks + ytmTracks)
    }

    /// Extracts music videos / songs from regular YouTube Watch History (`browseId: FEhistory`).
    func fetchYouTubeWatchHistory() async throws -> [Track] {
        guard session != nil else { throw InnerTubeError.signInRequired }
        let json = try await callYouTubeWeb(
            endpoint: "browse",
            body: ["browseId": "FEhistory"],
            authenticated: true
        )
        return Self.parseYouTubeWatchHistory(json)
    }

    private func fetchYouTubeMusicHistory() async throws -> [Track] {
        let json = try await callWebRemix(
            endpoint: "browse",
            body: ["browseId": "FEmusic_history", "params": "oggECgIIAQ%3D%3D"],
            authenticated: true
        )
        let sections = json
            .dict("contents")?
            .dict("singleColumnBrowseResultsRenderer")?
            .array("tabs")
            .first?
            .dict("tabRenderer")?
            .dict("content")?
            .dict("sectionListRenderer")?
            .array("contents") ?? []

        var seen = Set<String>()
        var tracks: [Track] = []
        for section in sections {
            for item in section.dict("musicShelfRenderer")?.array("contents") ?? [] {
                if let track = Self.parseListItemTrack(item), seen.insert(track.id).inserted {
                    tracks.append(track)
                }
            }
        }
        return tracks
    }

    /// Parses `videoRenderer` and `lockupViewModel` entries from YouTube Watch History (`FEhistory`),
    /// retaining songs and music videos while filtering out vlogs, podcasts, shorts, and gaming clips.
    static func parseYouTubeWatchHistory(_ json: [String: Any]) -> [Track] {
        var collected: [Track] = []
        var seen = Set<String>()

        func walk(_ value: Any) {
            if let dict = value as? [String: Any] {
                if let vr = dict["videoRenderer"] as? [String: Any],
                   let track = parseWatchVideoRenderer(vr),
                   seen.insert(track.id).inserted {
                    collected.append(track)
                    return
                }
                if let lockup = dict["lockupViewModel"] as? [String: Any],
                   let track = parseWatchLockupViewModel(lockup),
                   seen.insert(track.id).inserted {
                    collected.append(track)
                    return
                }
                for (_, v) in dict {
                    walk(v)
                }
            } else if let arr = value as? [Any] {
                for item in arr {
                    walk(item)
                }
            }
        }

        walk(json)
        return collected
    }

    private static func parseWatchVideoRenderer(_ vr: [String: Any]) -> Track? {
        guard let videoId = vr.string("videoId"), !videoId.isEmpty,
              let rawTitle = runsText(vr.dict("title")), !rawTitle.isEmpty else {
            return nil
        }
        let durationSec = parseDuration(runsText(vr.dict("lengthText")))
        let rawChannel = runsText(vr.dict("ownerText"))
            ?? runsText(vr.dict("longBylineText"))
            ?? runsText(vr.dict("shortBylineText"))
            ?? ""
        let channelBrowseId = vr.dict("ownerText")?.array("runs").first?
            .dict("navigationEndpoint")?.dict("browseEndpoint")?.string("browseId")
            ?? vr.dict("longBylineText")?.array("runs").first?
            .dict("navigationEndpoint")?.dict("browseEndpoint")?.string("browseId")

        guard isLikelyMusicWatchHistoryItem(title: rawTitle, channel: rawChannel, durationSeconds: durationSec) else {
            return nil
        }

        let cleanedArtist = cleanYouTubeChannelAsArtist(rawChannel)
        let artists = cleanedArtist.isEmpty ? [] : [ArtistLink(name: cleanedArtist, browseId: channelBrowseId)]
        let thumb = bestThumbnail(in: vr.dict("thumbnail"))
        return Track(
            id: videoId,
            title: rawTitle,
            artists: artists,
            durationSeconds: durationSec,
            thumbnailURL: thumb
        )
    }

    private static func parseWatchLockupViewModel(_ lockup: [String: Any]) -> Track? {
        guard let videoId = lockup.string("contentId"), videoId.count == 11 else { return nil }
        let meta = lockup.dict("metadata")?.dict("lockupMetadataViewModel")
        guard let rawTitle = meta?.dict("title")?.string("content"), !rawTitle.isEmpty else { return nil }

        let metaRows = meta?.dict("metadata")?.dict("contentMetadataViewModel")?.array("metadataRows") ?? []
        let rawChannel = metaRows.first?.array("metadataParts").first?.dict("text")?.string("content") ?? ""

        // Extract duration overlay text if present (e.g. "4:12")
        let badgeText = findDict(in: lockup, key: "thumbnailBadgeViewModel")?.string("text")
        let durationSec = parseDuration(badgeText)

        guard isLikelyMusicWatchHistoryItem(title: rawTitle, channel: rawChannel, durationSeconds: durationSec) else {
            return nil
        }

        let cleanedArtist = cleanYouTubeChannelAsArtist(rawChannel)
        let artists = cleanedArtist.isEmpty ? [] : [ArtistLink(name: cleanedArtist, browseId: nil)]
        let thumb = findDict(in: lockup, key: "thumbnailViewModel")?.dict("image")?.array("sources").last?.string("url")
            .flatMap { URL.normalizedHTTPS($0) }
            ?? URL(string: "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg")

        return Track(
            id: videoId,
            title: rawTitle,
            artists: artists,
            durationSeconds: durationSec,
            thumbnailURL: thumb
        )
    }

    static func cleanYouTubeChannelAsArtist(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in [" - Topic", " - Chủ đề", " Official", "VEVO"] {
            if name.hasSuffix(suffix) && name.count > suffix.count + 1 {
                name = String(name.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return name
    }

    /// Distinguishes music/song videos in a user's regular YouTube Watch History from vlogs, podcasts,
    /// gameplay, news, and Shorts so watch-history recommendations stay laser-focused on music.
    static func isLikelyMusicWatchHistoryItem(title: String, channel: String, durationSeconds: Int?) -> Bool {
        let lowerTitle = title.lowercased()
        let lowerChannel = channel.lowercased()
        let combined = "\(lowerTitle) \(lowerChannel)"

        // Reject obvious non-music YouTube watch content (shorts, long podcasts, gameplay, reviews, vlogs)
        if let dur = durationSeconds {
            if dur < 75 || dur > 660 { return false }
        }
        let nonMusicCues = [
            "gameplay", "walkthrough", "playthrough", "let's play", "podcast", "unboxing",
            "review ", "đánh giá", "hướng dẫn", "tutorial", "vlog", "reaction", "highlights",
            "highlight", "tin tức", "thời sự", "bóng đá", "football", "trailer", "phim ",
            "tập ", "episode", "livestream", "stream ", "shorts", "#shorts", "hài ", "comedy",
            "mukbang", "asmr eating", "coding", "lập trình", "chứng khoán", "crypto"
        ]
        if nonMusicCues.contains(where: { combined.contains($0) }) {
            return false
        }

        // Strong positive music cues from YouTube channels or titles
        let musicChannelCues = [
            "- topic", "- chủ đề", "vevo", "music", "records", "entertainment", "official",
            "âm nhạc", "studio", "soundtrack", "band", "singer", "ca sĩ", "audio", "lyrics"
        ]
        if musicChannelCues.contains(where: { lowerChannel.contains($0) }) {
            return true
        }

        let musicTitleCues = [
            "official mv", "official music video", "official video", "official audio",
            "lyric video", "lyrics", "lời bài hát", "mv ", "(mv)", "[mv]", "ost",
            "acoustic", "live session", "live performance", "ballad", "cover",
            "feat.", "ft.", "cùng với", "prod.", "single", "album", " | ", " - "
        ]
        if musicTitleCues.contains(where: { lowerTitle.contains($0) }) {
            return true
        }

        // Fallback: standard song length (2m–6m30s) whose title/channel matches known music genre heuristics
        if let dur = durationSeconds, (120...390).contains(dur) {
            let probe = Track(id: "probe", title: title, artists: [ArtistLink(name: channel, browseId: nil)])
            let detected = ListeningHistoryStore.detectGenres(for: probe)
            return detected.contains { $0 != .popInternational }
        }
        return false
    }

    func fetchLikedSongs() async throws -> CollectionDetail {
        guard session != nil else { throw InnerTubeError.signInRequired }
        return try await fetchCollection(id: "VLLM", isAlbum: false)
    }

    func fetchSavedPlaylists() async throws -> [MediaCard] {
        guard session != nil else { throw InnerTubeError.signInRequired }
        let json = try await callWebRemix(
            endpoint: "browse",
            body: ["continuation": "4qmFsgIrEhdGRW11c2ljX2xpa2VkX3BsYXlsaXN0cxoQZ2dNR0tnUUlBQkFCb0FZQg%3D%3D"],
            authenticated: true
        )
        return Self.parseGridCards(in: json)
    }

    func fetchSavedAlbums() async throws -> [MediaCard] {
        guard session != nil else { throw InnerTubeError.signInRequired }
        let json = try await callWebRemix(
            endpoint: "browse",
            body: ["continuation": "4qmFsgIoEhRGRW11c2ljX2xpa2VkX2FsYnVtcxoQZ2dNR0tnUUlBQkFCb0FZQg%3D%3D"],
            authenticated: true
        )
        return Self.parseGridCards(in: json)
    }

    func fetchSubscribedArtists() async throws -> [MediaCard] {
        guard session != nil else { throw InnerTubeError.signInRequired }
        let json = try await callWebRemix(
            endpoint: "browse",
            body: ["browseId": "FEmusic_library_corpus_artists"],
            authenticated: true
        )
        let sections = json
            .dict("contents")?
            .dict("singleColumnBrowseResultsRenderer")?
            .array("tabs")
            .first?
            .dict("tabRenderer")?
            .dict("content")?
            .dict("sectionListRenderer")?
            .array("contents") ?? []
        let rows = sections.compactMap { $0.dict("musicShelfRenderer")?.array("contents") }.flatMap { $0 }
        return rows.compactMap { Self.parseListItemCard($0) }
    }

    // MARK: - Radio / Autoplay & Like

    func fetchRadio(videoId: String, limit: Int = 35) async throws -> [Track] {
        let body: [String: Any] = [
            "playlistId": "RDAMVM\(videoId)",
            "params": "wAEB8gECeAE%3D",
            "enablePersistentPlaylistPanel": true,
            "isAudioOnly": true,
            "tunerSettingValue": "AUTOMIX_SETTING_NORMAL"
        ]
        let json = try await callWebRemix(endpoint: "next", body: body, authenticated: true)
        let items = json
            .dict("contents")?
            .dict("singleColumnMusicWatchNextResultsRenderer")?
            .dict("tabbedRenderer")?
            .dict("watchNextTabbedResultsRenderer")?
            .array("tabs")
            .first?
            .dict("tabRenderer")?
            .dict("content")?
            .dict("musicQueueRenderer")?
            .dict("content")?
            .dict("playlistPanelRenderer")?
            .array("contents") ?? []

        let parsed: [Track] = items.compactMap { item in
            let primary = item
                .dict("playlistPanelVideoWrapperRenderer")?
                .dict("primaryRenderer")?
                .dict("playlistPanelVideoRenderer")
            guard let renderer = primary ?? item.dict("playlistPanelVideoRenderer"),
                  let id = renderer.string("videoId"),
                  let title = Self.runsText(renderer.dict("title")) else { return nil }
            let longByline = renderer.dict("longBylineText")
            let linkedArtists = Self.extractArtistLinks(from: longByline)
            let albumLink = Self.extractAlbumLink(from: longByline)
            let byline = Self.runsText(renderer.dict("shortBylineText")) ?? Self.runsText(longByline) ?? ""
            let fallbackArtist = byline.components(separatedBy: "•").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let artists: [ArtistLink] = !linkedArtists.isEmpty
                ? linkedArtists
                : (fallbackArtist.isEmpty ? [] : [ArtistLink(name: fallbackArtist, browseId: nil)])
            let duration = Self.parseDuration(Self.runsText(renderer.dict("lengthText")))
            let thumb = Self.bestThumbnail(in: renderer.dict("thumbnail"))
            return Track(
                id: id,
                title: title,
                artists: artists,
                albumTitle: albumLink?.name,
                albumId: albumLink?.browseId,
                durationSeconds: duration,
                thumbnailURL: thumb
            )
        }
        return Array(parsed.prefix(limit))
    }

    func setLike(videoId: String, liked: Bool) async throws {
        guard session != nil else { throw InnerTubeError.signInRequired }
        let endpoint = liked ? "like/like" : "like/removelike"
        _ = try await callWebRemix(endpoint: endpoint, body: ["target": ["videoId": videoId]], authenticated: true)
    }

    func setDislike(videoId: String, disliked: Bool) async throws {
        guard session != nil else { throw InnerTubeError.signInRequired }
        let endpoint = disliked ? "like/dislike" : "like/removelike"
        _ = try await callWebRemix(endpoint: endpoint, body: ["target": ["videoId": videoId]], authenticated: true)
    }

    /// Saves or removes a playlist/album in the signed-in YouTube Music library (`ytm-rs/src/ytm.rs:save_collection`).
    func saveCollection(id: String, isAlbum: Bool, save: Bool) async throws {
        guard session != nil else { throw InnerTubeError.signInRequired }
        var targetPlaylistId = id.hasPrefix("VL") ? String(id.dropFirst(2)) : id

        if isAlbum && !targetPlaylistId.hasPrefix("OLAK") {
            let page = try await callWebRemix(endpoint: "browse", body: ["browseId": id], authenticated: true)
            if let found = Self.findStringValue(in: page, key: "playlistId", prefix: "OLAK") {
                targetPlaylistId = found
            }
        }

        let endpoint = save ? "like/like" : "like/removelike"
        _ = try await callWebRemix(
            endpoint: endpoint,
            body: ["target": ["playlistId": targetPlaylistId]],
            authenticated: true
        )
    }

    /// Fetches Spotify-style Up Next candidates combining YouTube Music radio + artist/version search.
    /// Explicitly preserves remixes, covers, live, and acoustic editions.
    func fetchSpotifyStyleUpNext(seed: Track, limit: Int = 35) async -> (radio: [Track], related: [Track]) {
        async let radioTask = (try? await fetchRadio(videoId: seed.id, limit: limit)) ?? []
        async let relatedTask = fetchRelatedUpNextTracks(for: seed)
        return (await radioTask, await relatedTask)
    }

    /// Fetches a fresh batch for infinite playback when a playlist or queue nears its end:
    /// combines Radio + artist/remix/cover search + genre-matched tracks matching the genres listened to before.
    func fetchInfiniteContinuation(
        seed: Track,
        dominantGenres: [MusicGenre],
        iteration: Int,
        limit: Int = 35
    ) async -> (radio: [Track], related: [Track], genreTracks: [Track]) {
        async let radioTask = (try? await fetchRadio(videoId: seed.id, limit: limit)) ?? []
        async let relatedTask = fetchRelatedUpNextTracks(for: seed)
        async let genreTask = fetchGenreContinuationTracks(genres: dominantGenres, iteration: iteration)
        return (await radioTask, await relatedTask, await genreTask)
    }

    private func fetchGenreContinuationTracks(genres: [MusicGenre], iteration: Int) async -> [Track] {
        let activeGenres = genres.isEmpty ? [.vpop] : genres
        let primaryGenre = activeGenres[iteration % activeGenres.count]
        let queries = primaryGenre.infiniteQueries
        let query = queries.isEmpty ? primaryGenre.searchQuery : queries[(iteration / max(activeGenres.count, 1)) % queries.count]
        var collected = (try? await searchSongsOnly(query: query)) ?? []

        // Also pull a second genre query when user listens across 2 genres in the playlist
        if activeGenres.count > 1 {
            let secondGenre = activeGenres[(iteration + 1) % activeGenres.count]
            let secondQueries = secondGenre.infiniteQueries
            let secondQuery = secondQueries.isEmpty ? secondGenre.searchQuery : secondQueries[iteration % secondQueries.count]
            if let more = try? await searchSongsOnly(query: secondQuery) {
                collected.append(contentsOf: more.prefix(14))
            }
        }
        return collected
    }

    private func fetchRelatedUpNextTracks(for seed: Track) async -> [Track] {
        let primaryArtist = seed.artists.first?.name ?? ""
        let genres = ListeningHistoryStore.detectGenres(for: seed)
        var collected: [Track] = []

        if !primaryArtist.isEmpty && primaryArtist != "Nghệ sĩ không rõ" && primaryArtist != "Unknown Artist" {
            // Artist tracks + remix/cover versions of the seed/artist (never filtered out)
            if let artistSongs = try? await searchSongsOnly(query: "\(primaryArtist) \(seed.title)") {
                collected.append(contentsOf: artistSongs)
            }
            if let moreArtist = try? await searchSongsOnly(query: "\(primaryArtist) remix cover") {
                collected.append(contentsOf: moreArtist.prefix(8))
            }
        } else if let genre = genres.first {
            if let genreSongs = try? await searchSongsOnly(query: genre.searchQuery) {
                collected.append(contentsOf: genreSongs.prefix(12))
            }
        }
        return collected
    }

    private static func findStringValue(in node: Any, key: String, prefix: String) -> String? {
        if let dict = node as? [String: Any] {
            if let val = dict[key] as? String, val.hasPrefix(prefix) {
                return val
            }
            for child in dict.values {
                if let found = findStringValue(in: child, key: key, prefix: prefix) {
                    return found
                }
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                if let found = findStringValue(in: item, key: key, prefix: prefix) {
                    return found
                }
            }
        }
        return nil
    }

    /// Resolves full artists (with browseIds), album link, and metadata for the currently playing track
    /// so NowPlayingView can open a rich Apple Music-style Credits & Navigation sheet.
    func fetchTrackCredits(for track: Track) async -> TrackCreditsInfo {
        var resolvedArtists = track.artists
        var resolvedAlbum: AlbumLink? = {
            if let aid = track.albumId, !aid.isEmpty, let atitle = track.albumTitle, !atitle.isEmpty {
                return AlbumLink(id: aid, title: atitle, thumbnailURL: track.thumbnailURL)
            }
            return nil
        }()
        var yearMeta: String?

        if let nextJson = try? await callWebRemix(
            endpoint: "next",
            body: ["videoId": track.id, "isAudioOnly": true],
            authenticated: true
        ) {
            let parsed = Self.parseTrackCreditsFromNext(nextJson, fallbackTrack: track)
            if !parsed.artists.isEmpty {
                resolvedArtists = parsed.artists
            }
            if let album = parsed.album {
                resolvedAlbum = album
            }
            yearMeta = parsed.yearOrMeta
        }

        // Enrich via Search when album link or any artist browseId is still missing
        let missingArtistId = resolvedArtists.isEmpty || resolvedArtists.contains { $0.browseId == nil }
        if missingArtistId || resolvedAlbum == nil {
            let query = "\(track.title) \(track.artistLine)".trimmingCharacters(in: .whitespacesAndNewlines)
            if let searchRes = try? await search(query: query) {
                if let matched = searchRes.songs.first(where: { $0.id == track.id }) ?? searchRes.songs.first {
                    if !matched.artists.isEmpty, matched.artists.contains(where: { $0.browseId != nil }) {
                        resolvedArtists = Self.mergeArtistLinks(primary: resolvedArtists, supplemental: matched.artists)
                    }
                    if resolvedAlbum == nil,
                       let aid = matched.albumId, !aid.isEmpty,
                       let atitle = matched.albumTitle, !atitle.isEmpty {
                        resolvedAlbum = AlbumLink(id: aid, title: atitle, thumbnailURL: matched.thumbnailURL ?? track.thumbnailURL)
                    }
                }
                if resolvedAlbum == nil,
                   let firstAlbumCard = searchRes.albums.first,
                   case let .album(aid) = firstAlbumCard.target {
                    resolvedAlbum = AlbumLink(id: aid, title: firstAlbumCard.title, thumbnailURL: firstAlbumCard.thumbnailURL ?? track.thumbnailURL)
                }
            }
        }

        return TrackCreditsInfo(
            artists: resolvedArtists,
            album: resolvedAlbum,
            yearOrMeta: yearMeta,
            contributors: []
        )
    }

    /// Resolves an artist's YouTube Music browseId (`UC...`) by name when a track lacked a direct artist link.
    func resolveArtistBrowseId(named name: String) async -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "Nghệ sĩ không rõ", trimmed != "Unknown Artist" else { return nil }
        guard let res = try? await search(query: trimmed) else { return nil }
        if let top = res.topResult, case let .artist(id) = top.target {
            return id
        }
        if let first = res.artists.first, case let .artist(id) = first.target {
            return id
        }
        return nil
    }

    static func parseTrackCreditsFromNext(_ json: [String: Any], fallbackTrack: Track) -> TrackCreditsInfo {
        let items = json
            .dict("contents")?
            .dict("singleColumnMusicWatchNextResultsRenderer")?
            .dict("tabbedRenderer")?
            .dict("watchNextTabbedResultsRenderer")?
            .array("tabs")
            .first?
            .dict("tabRenderer")?
            .dict("content")?
            .dict("musicQueueRenderer")?
            .dict("content")?
            .dict("playlistPanelRenderer")?
            .array("contents") ?? []

        let matchRenderer: [String: Any]? = items.compactMap { item in
            item.dict("playlistPanelVideoWrapperRenderer")?
                .dict("primaryRenderer")?
                .dict("playlistPanelVideoRenderer")
                ?? item.dict("playlistPanelVideoRenderer")
        }.first(where: { $0.string("videoId") == fallbackTrack.id })
            ?? items.first.flatMap {
                $0.dict("playlistPanelVideoWrapperRenderer")?
                    .dict("primaryRenderer")?
                    .dict("playlistPanelVideoRenderer")
                    ?? $0.dict("playlistPanelVideoRenderer")
            }

        guard let renderer = matchRenderer else {
            return TrackCreditsInfo(artists: fallbackTrack.artists, album: nil, yearOrMeta: nil, contributors: [])
        }

        let longByline = renderer.dict("longBylineText")
        let artists = extractArtistLinks(from: longByline)
        let mergedArtists = mergeArtistLinks(primary: artists, supplemental: fallbackTrack.artists)

        let thumb = bestThumbnail(in: renderer.dict("thumbnail")) ?? fallbackTrack.thumbnailURL
        let albumFromByline: AlbumLink? = extractAlbumLink(from: longByline).flatMap { link in
            guard let aid = link.browseId, !aid.isEmpty else { return nil }
            return AlbumLink(id: aid, title: link.name, thumbnailURL: thumb)
        }

        // Extract 4-digit release year if present in longByline runs
        var yearMeta: String?
        for run in longByline?.array("runs") ?? [] {
            if let text = run.string("text")?.trimmingCharacters(in: .whitespacesAndNewlines),
               text.count == 4, Int(text) != nil, text.hasPrefix("19") || text.hasPrefix("20") {
                yearMeta = text
                break
            }
        }

        return TrackCreditsInfo(
            artists: mergedArtists,
            album: albumFromByline,
            yearOrMeta: yearMeta,
            contributors: []
        )
    }

    private static func mergeArtistLinks(primary: [ArtistLink], supplemental: [ArtistLink]) -> [ArtistLink] {
        var out: [ArtistLink] = []
        var seenNames = Set<String>()

        for artist in primary + supplemental {
            let key = artist.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !key.isEmpty, key != "nghệ sĩ không rõ", key != "unknown artist" else { continue }
            if let existingIdx = out.firstIndex(where: { $0.name.lowercased() == key }) {
                if out[existingIdx].browseId == nil, let newId = artist.browseId {
                    out[existingIdx] = ArtistLink(name: out[existingIdx].name, browseId: newId)
                }
            } else if seenNames.insert(key).inserted {
                out.append(artist)
            }
        }
        return out
    }

    func fetchYouTubePlainLyrics(videoId: String) async throws -> String? {
        let watch = try await callWebRemix(endpoint: "next", body: ["videoId": videoId], authenticated: false)
        let tabs = watch
            .dict("contents")?
            .dict("singleColumnMusicWatchNextResultsRenderer")?
            .dict("tabbedRenderer")?
            .dict("watchNextTabbedResultsRenderer")?
            .array("tabs") ?? []

        guard let lyricsBrowseId = tabs.compactMap({
            $0.dict("tabRenderer")?.dict("endpoint")?.dict("browseEndpoint")?.string("browseId")
        }).first(where: { $0.hasPrefix("MPLY") }) else {
            return nil
        }

        let page = try await callWebRemix(endpoint: "browse", body: ["browseId": lyricsBrowseId], authenticated: false)
        let contents = page.dict("contents")?.dict("sectionListRenderer")?.array("contents") ?? []
        let text = contents.compactMap {
            Self.runsText($0.dict("musicDescriptionShelfRenderer")?.dict("description"))
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    // MARK: - JSON Parsing Helpers

    private static func parseShelves(_ contents: [[String: Any]]) -> [MediaShelf] {
        var shelves: [MediaShelf] = []
        for (idx, item) in contents.enumerated() {
            if let carousel = item.dict("musicCarouselShelfRenderer") {
                let header = carousel.dict("header")?.dict("musicCarouselShelfBasicHeaderRenderer")
                let title = runsText(header?.dict("title")) ?? "Recommended"
                var cards: [MediaCard] = []
                var tracks: [Track] = []
                for entry in carousel.array("contents") {
                    if let twoRow = entry.dict("musicTwoRowItemRenderer"),
                       let card = parseTwoRowCard(twoRow) {
                        cards.append(card)
                    } else if let track = parseListItemTrack(entry) {
                        tracks.append(track)
                    }
                }
                if !cards.isEmpty || !tracks.isEmpty {
                    shelves.append(MediaShelf(id: "\(idx)-\(title)", title: title, cards: cards, tracks: tracks))
                }
            } else if let shelf = item.dict("musicShelfRenderer") {
                let title = runsText(shelf.dict("title")) ?? "Songs"
                let tracks = shelf.array("contents").compactMap { parseListItemTrack($0) }
                if !tracks.isEmpty {
                    shelves.append(MediaShelf(id: "\(idx)-\(title)", title: title, cards: [], tracks: tracks))
                }
            }
        }
        return shelves
    }

    private static func parseTwoRowCard(_ renderer: [String: Any]) -> MediaCard? {
        guard let title = runsText(renderer.dict("title")) else { return nil }
        let subtitle = runsText(renderer.dict("subtitle")) ?? ""
        let thumb = bestThumbnail(in: renderer.dict("thumbnailRenderer")?.dict("musicThumbnailRenderer")?.dict("thumbnail"))
        let nav = renderer.dict("navigationEndpoint") ?? renderer.dict("title")?.array("runs").first?.dict("navigationEndpoint")

        if let videoId = nav?.dict("watchEndpoint")?.string("videoId") {
            let artists = extractArtistLinks(from: renderer.dict("subtitle"))
            let track = Track(id: videoId, title: title, artists: artists, thumbnailURL: thumb)
            return MediaCard(id: "song-\(videoId)", title: title, subtitle: subtitle, thumbnailURL: thumb, isRound: false, target: .song(track))
        }
        guard let target = parseBrowseTarget(nav) else { return nil }
        let isRound: Bool
        let cardId: String
        switch target {
        case let .artist(id):
            isRound = true
            cardId = "artist-\(id)"
        case let .album(id):
            isRound = false
            cardId = "album-\(id)"
        case let .playlist(id):
            isRound = false
            cardId = "playlist-\(id)"
        case let .song(track):
            isRound = false
            cardId = "song-\(track.id)"
        case let .mood(_, params):
            isRound = false
            cardId = "mood-\(params)"
        case let .autoPlaylist(id):
            isRound = false
            cardId = "auto-\(id)"
        }
        return MediaCard(id: cardId, title: title, subtitle: subtitle, thumbnailURL: thumb, isRound: isRound, target: target)
    }

    private static func parseTopSearchResult(_ json: [String: Any]) -> MediaCard? {
        let tabs = json.dict("contents")?.dict("tabbedSearchResultsRenderer")?.array("tabs") ?? []
        let tab = tabs.first(where: { $0.dict("tabRenderer")?.bool("selected") == true }) ?? tabs.first
        let sections = tab?.dict("tabRenderer")?.dict("content")?.dict("sectionListRenderer")?.array("contents") ?? []
        for section in sections {
            guard let card = section.dict("musicCardShelfRenderer"),
                  let title = runsText(card.dict("title")) else { continue }
            let subtitle = runsText(card.dict("subtitle")) ?? ""
            let thumb = bestThumbnail(in: card.dict("thumbnail")?.dict("musicThumbnailRenderer")?.dict("thumbnail"))
            let nav = card.dict("title")?.array("runs").first?.dict("navigationEndpoint") ?? card.dict("onTap")
            if let videoId = nav?.dict("watchEndpoint")?.string("videoId") {
                let track = Track(
                    id: videoId,
                    title: title,
                    artists: extractArtistLinks(from: card.dict("subtitle")),
                    durationSeconds: extractDuration(from: card.dict("subtitle")),
                    thumbnailURL: thumb
                )
                return MediaCard(id: "top-\(videoId)", title: title, subtitle: subtitle, thumbnailURL: thumb, isRound: false, target: .song(track))
            }
            if let target = parseBrowseTarget(nav) {
                let isRound: Bool
                if case .artist = target { isRound = true } else { isRound = false }
                return MediaCard(id: "top-\(title)", title: title, subtitle: subtitle, thumbnailURL: thumb, isRound: isRound, target: target)
            }
        }
        return nil
    }

    private static func extractSearchRows(_ json: [String: Any]) -> [[String: Any]] {
        let tabs = json.dict("contents")?.dict("tabbedSearchResultsRenderer")?.array("tabs") ?? []
        let tab = tabs.first(where: { $0.dict("tabRenderer")?.bool("selected") == true }) ?? tabs.first
        let sections = tab?.dict("tabRenderer")?.dict("content")?.dict("sectionListRenderer")?.array("contents") ?? []
        return sections.compactMap { $0.dict("musicShelfRenderer")?.array("contents") }.flatMap { $0 }
    }

    private static func parseListItemTrack(_ wrapper: [String: Any], fallbackArtwork: URL? = nil, fallbackAlbum: (String, String)? = nil) -> Track? {
        guard let item = wrapper.dict("musicResponsiveListItemRenderer") else { return nil }
        let videoId = item.dict("playlistItemData")?.string("videoId")
            ?? item.dict("overlay")?.dict("musicItemThumbnailOverlayRenderer")?.dict("content")?.dict("musicPlayButtonRenderer")?.dict("playNavigationEndpoint")?.dict("watchEndpoint")?.string("videoId")
            ?? item.array("flexColumns").first?.dict("musicResponsiveListItemFlexColumnRenderer")?.dict("text")?.array("runs").first?.dict("navigationEndpoint")?.dict("watchEndpoint")?.string("videoId")

        guard let videoId, !videoId.isEmpty else { return nil }

        let flex = item.array("flexColumns")
        let titleText = flex.first?.dict("musicResponsiveListItemFlexColumnRenderer")?.dict("text")
        guard let title = runsText(titleText), !title.isEmpty else { return nil }

        let secondText = flex.count > 1 ? flex[1].dict("musicResponsiveListItemFlexColumnRenderer")?.dict("text") : nil
        let thirdText = flex.count > 2 ? flex[2].dict("musicResponsiveListItemFlexColumnRenderer")?.dict("text") : nil

        var artists = extractArtistLinks(from: secondText)
        if artists.isEmpty, let rawSub = runsText(secondText) {
            let firstChunk = rawSub.components(separatedBy: "•").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !firstChunk.isEmpty && parseDuration(firstChunk) == nil {
                artists = [ArtistLink(name: firstChunk, browseId: nil)]
            }
        }

        let albumLink = extractAlbumLink(from: secondText) ?? extractAlbumLink(from: thirdText)
        let fixedDur = item.array("fixedColumns").first?.dict("musicResponsiveListItemFixedColumnRenderer")?.dict("text")
        let duration = extractDuration(from: fixedDur) ?? extractDuration(from: secondText)
        let thumb = bestThumbnail(in: item.dict("thumbnail")?.dict("musicThumbnailRenderer")?.dict("thumbnail")) ?? fallbackArtwork
        let explicit = item.array("badges").contains {
            $0.dict("musicInlineBadgeRenderer")?.dict("icon")?.string("iconType") == "MUSIC_EXPLICIT_BADGE"
        }

        return Track(
            id: videoId,
            title: title,
            artists: artists,
            albumTitle: albumLink?.name ?? fallbackAlbum?.0,
            albumId: albumLink?.browseId ?? fallbackAlbum?.1,
            durationSeconds: duration,
            thumbnailURL: thumb,
            isExplicit: explicit
        )
    }

    private static func parseListItemCard(_ wrapper: [String: Any]) -> MediaCard? {
        guard let item = wrapper.dict("musicResponsiveListItemRenderer") else { return nil }
        guard let target = parseBrowseTarget(item.dict("navigationEndpoint")) else { return nil }
        let flex = item.array("flexColumns")
        guard let title = runsText(flex.first?.dict("musicResponsiveListItemFlexColumnRenderer")?.dict("text")) else { return nil }
        let subtitle = flex.count > 1 ? (runsText(flex[1].dict("musicResponsiveListItemFlexColumnRenderer")?.dict("text")) ?? "") : ""
        let thumb = bestThumbnail(in: item.dict("thumbnail")?.dict("musicThumbnailRenderer")?.dict("thumbnail"))
        let isRound: Bool
        let id: String
        switch target {
        case let .artist(b): isRound = true; id = "artist-\(b)"
        case let .album(b): isRound = false; id = "album-\(b)"
        case let .playlist(b): isRound = false; id = "playlist-\(b)"
        case let .song(t): isRound = false; id = "song-\(t.id)"
        case let .mood(_, p): isRound = false; id = "mood-\(p)"
        case let .autoPlaylist(p): isRound = false; id = "auto-\(p)"
        }
        return MediaCard(id: id, title: title, subtitle: subtitle, thumbnailURL: thumb, isRound: isRound, target: target)
    }

    private static func parseCollection(_ json: [String: Any], fallbackId: String, isAlbum: Bool) -> CollectionDetail {
        let header = findDict(in: json, key: "musicResponsiveHeaderRenderer")
            ?? findDict(in: json, key: "musicDetailHeaderRenderer")
            ?? findDict(in: json, key: "musicEditablePlaylistDetailHeaderRenderer")?.dict("header")?.dict("musicResponsiveHeaderRenderer")

        let title = runsText(header?.dict("title")) ?? (isAlbum ? "Album" : "Playlist")
        let sub1 = runsText(header?.dict("subtitle")) ?? ""
        let sub2 = runsText(header?.dict("secondSubtitle")) ?? ""
        let subtitle = [sub1, sub2].filter { !$0.isEmpty }.joined(separator: " • ")
        let description = runsText(header?.dict("description")?.dict("musicDescriptionShelfRenderer")?.dict("description"))
            ?? runsText(header?.dict("description"))
        let artwork = bestThumbnail(in: header?.dict("thumbnail")?.dict("musicThumbnailRenderer")?.dict("thumbnail"))
            ?? bestThumbnail(in: header?.dict("thumbnail")?.dict("croppedSquareThumbnailRenderer")?.dict("thumbnail"))

        let shelf = findDict(in: json, key: "musicPlaylistShelfRenderer")
            ?? findDict(in: json, key: "musicShelfRenderer")
        let fallbackAlbum: (String, String)? = isAlbum ? (title, fallbackId) : nil
        let tracks = (shelf?.array("contents") ?? []).compactMap {
            parseListItemTrack($0, fallbackArtwork: artwork, fallbackAlbum: fallbackAlbum)
        }

        return CollectionDetail(
            id: fallbackId,
            title: title,
            subtitle: subtitle,
            description: description,
            thumbnailURL: artwork,
            tracks: tracks,
            isAlbum: isAlbum
        )
    }

    private static func parseArtist(_ json: [String: Any], id: String) -> ArtistDetail {
        let header = json.dict("header")?.dict("musicImmersiveHeaderRenderer")
            ?? json.dict("header")?.dict("musicVisualHeaderRenderer")
        let name = runsText(header?.dict("title")) ?? "Artist"
        let description = runsText(header?.dict("description"))
        let subscribers = runsText(header?.dict("subscriptionButton")?.dict("subscribeButtonRenderer")?.dict("subscriberCountText"))
        let thumb = bestThumbnail(in: header?.dict("thumbnail")?.dict("musicThumbnailRenderer")?.dict("thumbnail"))
            ?? bestThumbnail(in: header?.dict("foregroundThumbnail")?.dict("musicThumbnailRenderer")?.dict("thumbnail"))

        let contents = json
            .dict("contents")?
            .dict("singleColumnBrowseResultsRenderer")?
            .array("tabs")
            .first?
            .dict("tabRenderer")?
            .dict("content")?
            .dict("sectionListRenderer")?
            .array("contents") ?? []

        let allShelves = parseShelves(contents)
        let topSongs = allShelves.first(where: { !$0.tracks.isEmpty })?.tracks ?? []
        let cardShelves = allShelves.filter { !$0.cards.isEmpty }

        return ArtistDetail(
            id: id,
            name: name,
            description: description,
            subscribers: subscribers,
            thumbnailURL: thumb,
            topSongs: topSongs,
            shelves: cardShelves
        )
    }

    private static func parseGridCards(in json: [String: Any]) -> [MediaCard] {
        var items: [[String: Any]] = []
        if let grid = findDict(in: json, key: "gridContinuation") {
            items = grid.array("items")
        } else if let grid = findDict(in: json, key: "gridRenderer") {
            items = grid.array("items")
        }
        return items.compactMap { item in
            guard let twoRow = item.dict("musicTwoRowItemRenderer") else { return nil }
            return parseTwoRowCard(twoRow)
        }
    }

    private static func parseBrowseTarget(_ nav: [String: Any]?) -> BrowseTarget? {
        guard let browse = nav?.dict("browseEndpoint"),
              let id = browse.string("browseId"), !id.isEmpty else { return nil }
        let pageType = browse
            .dict("browseEndpointContextSupportedConfigs")?
            .dict("browseEndpointContextMusicConfig")?
            .string("pageType")

        switch pageType {
        case "MUSIC_PAGE_TYPE_ARTIST", "MUSIC_PAGE_TYPE_USER_CHANNEL":
            return .artist(id: id)
        case "MUSIC_PAGE_TYPE_ALBUM", "MUSIC_PAGE_TYPE_AUDIOBOOK":
            return .album(id: id)
        case "MUSIC_PAGE_TYPE_PLAYLIST":
            return .playlist(id: id)
        default:
            if id.hasPrefix("MPRE") { return .album(id: id) }
            if id.hasPrefix("UC") { return .artist(id: id) }
            if id.hasPrefix("VL") || id.hasPrefix("PL") || id.hasPrefix("RD") { return .playlist(id: id) }
            return nil
        }
    }

    private static func extractArtistLinks(from textDict: [String: Any]?) -> [ArtistLink] {
        guard let runs = textDict?.array("runs") else { return [] }
        var links: [ArtistLink] = []
        for run in runs {
            guard let name = run.string("text")?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty, name != "•", name != "&", name != "," else { continue }
            let browse = run.dict("navigationEndpoint")?.dict("browseEndpoint")
            let pageType = browse?
                .dict("browseEndpointContextSupportedConfigs")?
                .dict("browseEndpointContextMusicConfig")?
                .string("pageType")
            if pageType == "MUSIC_PAGE_TYPE_ARTIST" || pageType == "MUSIC_PAGE_TYPE_USER_CHANNEL" {
                links.append(ArtistLink(name: name, browseId: browse?.string("browseId")))
            }
        }
        return links
    }

    private static func extractAlbumLink(from textDict: [String: Any]?) -> ArtistLink? {
        guard let runs = textDict?.array("runs") else { return nil }
        for run in runs {
            guard let name = run.string("text")?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { continue }
            let browse = run.dict("navigationEndpoint")?.dict("browseEndpoint")
            let pageType = browse?
                .dict("browseEndpointContextSupportedConfigs")?
                .dict("browseEndpointContextMusicConfig")?
                .string("pageType")
            if pageType == "MUSIC_PAGE_TYPE_ALBUM" {
                return ArtistLink(name: name, browseId: browse?.string("browseId"))
            }
        }
        return nil
    }

    private static func extractDuration(from textDict: [String: Any]?) -> Int? {
        guard let runs = textDict?.array("runs") else { return nil }
        for run in runs.reversed() {
            if let s = run.string("text"), let sec = parseDuration(s) {
                return sec
            }
        }
        return nil
    }

    static func parseDuration(_ text: String?) -> Int? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawParts = trimmed.split(separator: ":")
        let parts = rawParts.compactMap { Int($0) }
        guard rawParts.count == parts.count, parts.count == 2 || parts.count == 3 else { return nil }
        if parts.count == 2 {
            return parts[0] * 60 + parts[1]
        }
        return parts[0] * 3600 + parts[1] * 60 + parts[2]
    }

    static func runsText(_ dict: [String: Any]?) -> String? {
        guard let dict else { return nil }
        if let simple = dict.string("simpleText"), !simple.isEmpty { return simple }
        let runs = dict.array("runs")
        let joined = runs.compactMap { $0.string("text") }.joined()
        return joined.isEmpty ? nil : joined
    }

    private static func bestThumbnail(in thumbDict: [String: Any]?) -> URL? {
        guard let list = thumbDict?.array("thumbnails"), !list.isEmpty else { return nil }
        let best = list.max { ($0.int("width") ?? 0) < ($1.int("width") ?? 0) } ?? list.last
        guard var str = best?.string("url"), !str.isEmpty else { return nil }
        if str.hasPrefix("//") {
            str = "https:" + str
        }
        return URL(string: str)
    }

    private static func findDict(in value: Any, key: String) -> [String: Any]? {
        if let dict = value as? [String: Any] {
            if let found = dict[key] as? [String: Any] { return found }
            for (_, v) in dict {
                if let found = findDict(in: v, key: key) { return found }
            }
        } else if let arr = value as? [Any] {
            for item in arr {
                if let found = findDict(in: item, key: key) { return found }
            }
        }
        return nil
    }
}

// MARK: - Lightweight JSON Accessors

private extension Dictionary where Key == String, Value == Any {
    func dict(_ key: String) -> [String: Any]? { self[key] as? [String: Any] }
    func array(_ key: String) -> [[String: Any]] { self[key] as? [[String: Any]] ?? [] }
    func string(_ key: String) -> String? { self[key] as? String }
    func bool(_ key: String) -> Bool? { self[key] as? Bool }
    func int(_ key: String) -> Int? {
        if let i = self[key] as? Int { return i }
        if let s = self[key] as? String { return Int(s) }
        return nil
    }
}
