import Foundation

/// Fetches word/line synced lyrics with Musixmatch prioritized first, falling back to
/// Better Lyrics proxy (`lyrics.aerimusic.app`), Unison, LRCLib, and YouTube Music plain lyrics.
actor LyricsService {
    static let shared = LyricsService()

    private static let musixmatchBaseURL = "https://apic-desktop.musixmatch.com/ws/1.1"
    private static let musixmatchAppId = "web-desktop-app-v1.0"
    private static let musixmatchUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    private static let lyricsProxyURL = "https://lyrics.aerimusic.app/v2/lyrics"
    private static let unisonURL = "https://unison.betterlyrics.org/lyrics"
    private static let lrclibSearchURL = "https://lrclib.net/api/search"
    // Exact User-Agent expected by `lyrics.aerimusic.app` (matches `ytm-rs/src/lyrics.rs:965`)
    private static let proxyUserAgent = "ytm-rs/0.5.0 (+https://github.com/grapedjuice/ytm-rs)"
    private static let lrclibUserAgent = "Vybe/1.0 (https://github.com/grapedjuice/ytm-rs)"

    private let http: URLSession
    private let mxmHTTP: URLSession
    private var cache: [String: LyricsResult] = [:]
    private var musixmatchToken: String?
    private var musixmatchTokenFetchedAt: Date = .distantPast

    init(http: URLSession? = nil) {
        if let http {
            self.http = http
            self.mxmHTTP = http
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 12
            self.http = URLSession(configuration: cfg)

            // Musixmatch binds anonymous tokens to session cookies (`AWSELB` / `x-mxm-user-id`)
            let mxmCfg = URLSessionConfiguration.ephemeral
            mxmCfg.timeoutIntervalForRequest = 10
            mxmCfg.httpShouldSetCookies = true
            mxmCfg.httpCookieAcceptPolicy = .always
            self.mxmHTTP = URLSession(configuration: mxmCfg)
        }
    }

    func fetchLyrics(for track: Track, resolvedDurationSeconds: Int? = nil) async -> LyricsResult? {
        let effectiveDuration = resolvedDurationSeconds ?? track.durationSeconds ?? 0
        let cacheKey = "\(track.id)-\(effectiveDuration)"
        if let cached = cache[cacheKey] {
            return cached
        }

        let cleanTitle = Self.cleanedTitle(track.title)
        let primaryArtist = track.artists.first?.name ?? track.artistLine

        // 1. Prioritize Musixmatch first (synced RichSync or Subtitle). Only fall back to other
        // providers if Musixmatch has no synced lyrics for this track.
        let mxmResult = await fetchFromMusixmatch(
            track: track,
            title: cleanTitle,
            artist: primaryArtist,
            durationSeconds: effectiveDuration
        )
        if let mxm = mxmResult, mxm.syncKind != .unsynced {
            cache[cacheKey] = mxm
            return mxm
        }

        // 2. Musixmatch did not have synced lyrics -> query fallback providers in parallel
        async let proxyResult = fetchFromBetterLyricsProxy(
            track: track,
            title: track.title,
            artist: primaryArtist,
            durationSeconds: effectiveDuration
        )
        async let unisonResult = fetchFromUnison(
            track: track,
            title: track.title,
            artist: primaryArtist,
            durationSeconds: effectiveDuration
        )
        async let lrclibResult = fetchFromLRCLib(
            track: track,
            title: cleanTitle,
            artist: primaryArtist,
            durationSeconds: effectiveDuration
        )
        async let ytPlain: String? = {
            guard !SpotifyClient.isSpotifyId(track.id) else { return nil }
            return try? await InnerTubeClient.shared.fetchYouTubePlainLyrics(videoId: track.id)
        }()

        var candidates: [LyricsResult] = [
            await proxyResult,
            await unisonResult,
            await lrclibResult
        ].compactMap { $0 }

        if let mxmPlain = mxmResult {
            candidates.append(mxmPlain)
        }
        if let plain = await ytPlain, let parsed = Self.parsePlain(plain, providerName: "YouTube Music") {
            candidates.append(parsed)
        }

        let ranked = candidates.sorted { lhs, rhs in
            Self.priorityScore(lhs) > Self.priorityScore(rhs)
        }

        if let best = ranked.first {
            cache[cacheKey] = best
            return best
        }
        return nil
    }

    /// Priority score: Musixmatch synced > other word-synced > other line-synced > Musixmatch plain > other plain.
    static func priorityScore(_ result: LyricsResult) -> Int {
        let isMXM = result.providerName.lowercased().contains("musixmatch")
        switch result.syncKind {
        case .word: return isMXM ? 100 : 80
        case .line: return isMXM ? 90 : 60
        case .unsynced: return isMXM ? 30 : 20
        }
    }

    private static func rank(_ kind: LyricsSyncKind) -> Int {
        switch kind {
        case .word: return 3
        case .line: return 2
        case .unsynced: return 1
        }
    }

    // MARK: - Musixmatch (Priority #1 Source)

    private func obtainMusixmatchToken(forceRefresh: Bool = false) async -> String? {
        if !forceRefresh,
           let token = musixmatchToken,
           !token.isEmpty,
           Date().timeIntervalSince(musixmatchTokenFetchedAt) < 600 {
            return token
        }

        var comps = URLComponents(string: "\(Self.musixmatchBaseURL)/token.get")
        comps?.queryItems = [
            URLQueryItem(name: "app_id", value: Self.musixmatchAppId),
            URLQueryItem(name: "t", value: "\(Int(Date().timeIntervalSince1970))")
        ]
        guard let url = comps?.url else { return nil }

        var req = URLRequest(url: url)
        req.setValue(Self.musixmatchUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.musixmatch.com", forHTTPHeaderField: "Origin")
        req.setValue("https://www.musixmatch.com/", forHTTPHeaderField: "Referer")

        guard let (data, resp) = try? await mxmHTTP.data(for: req),
              let status = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = root["message"] as? [String: Any],
              let body = message["body"] as? [String: Any],
              let token = body["user_token"] as? String,
              !token.isEmpty,
              !token.lowercased().contains("upgradeonly") else {
            return nil
        }

        musixmatchToken = token
        musixmatchTokenFetchedAt = Date()
        return token
    }

    private func fetchFromMusixmatch(
        track: Track,
        title: String,
        artist: String,
        durationSeconds: Int
    ) async -> LyricsResult? {
        guard !title.isEmpty else { return nil }
        let validArtist = Self.isValidArtist(artist) ? artist : ""

        guard let token = await obtainMusixmatchToken() else { return nil }

        // Attempt 1: strict duration match (±4s) so studio vs MV versions match exact timestamps
        if let result = await queryMusixmatchMacro(
            token: token,
            title: title,
            artist: validArtist,
            durationSeconds: durationSeconds,
            maxDeviation: 4,
            allowRetryWithFreshToken: true
        ), result.syncKind != .unsynced {
            return result
        }

        // Attempt 2: stripped punctuation & relaxed ±8s deviation for Vietnamese titles with `?`, `–`, etc.
        let stripped = Self.stripSearchPunctuation(title)
        if stripped != title || durationSeconds > 0 {
            if let fallback = await queryMusixmatchMacro(
                token: musixmatchToken ?? token,
                title: stripped,
                artist: validArtist,
                durationSeconds: durationSeconds,
                maxDeviation: 8,
                allowRetryWithFreshToken: false
            ) {
                return fallback
            }
        }
        return nil
    }

    private func queryMusixmatchMacro(
        token: String,
        title: String,
        artist: String,
        durationSeconds: Int,
        maxDeviation: Int,
        allowRetryWithFreshToken: Bool
    ) async -> LyricsResult? {
        var comps = URLComponents(string: "\(Self.musixmatchBaseURL)/macro.subtitles.get")
        var items = [
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "namespace", value: "lyrics_richsynched"),
            URLQueryItem(name: "subtitle_format", value: "mxm"),
            URLQueryItem(name: "app_id", value: Self.musixmatchAppId),
            URLQueryItem(name: "usertoken", value: token),
            URLQueryItem(name: "q_track", value: title)
        ]
        if !artist.isEmpty {
            items.append(URLQueryItem(name: "q_artist", value: artist))
        }
        if durationSeconds > 0 {
            items.append(URLQueryItem(name: "f_subtitle_length", value: "\(durationSeconds)"))
            items.append(URLQueryItem(name: "f_subtitle_length_max_deviation", value: "\(maxDeviation)"))
        }
        comps?.queryItems = items
        guard let url = comps?.url else { return nil }

        var req = URLRequest(url: url)
        req.setValue(Self.musixmatchUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.musixmatch.com", forHTTPHeaderField: "Origin")
        req.setValue("https://www.musixmatch.com/", forHTTPHeaderField: "Referer")

        guard let (data, resp) = try? await mxmHTTP.data(for: req),
              let status = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = root["message"] as? [String: Any] else {
            return nil
        }

        let headerCode = (message["header"] as? [String: Any])?["status_code"] as? Int ?? 200
        if headerCode == 401 && allowRetryWithFreshToken {
            if let fresh = await obtainMusixmatchToken(forceRefresh: true) {
                return await queryMusixmatchMacro(
                    token: fresh,
                    title: title,
                    artist: artist,
                    durationSeconds: durationSeconds,
                    maxDeviation: maxDeviation,
                    allowRetryWithFreshToken: false
                )
            }
            return nil
        }

        return Self.parseMusixmatchMacro(root, targetDurationSeconds: Double(durationSeconds))
    }

    /// Parses Musixmatch `macro.subtitles.get` JSON response (RichSync word-level > Subtitle line-level > Plain lyrics).
    static func parseMusixmatchMacro(_ root: [String: Any], targetDurationSeconds: Double = 0) -> LyricsResult? {
        guard let message = root["message"] as? [String: Any],
              let body = message["body"] as? [String: Any],
              let calls = body["macro_calls"] as? [String: Any] else {
            return nil
        }

        // Reject decoy/mismatched track durations > 12 s away when target duration is known
        if targetDurationSeconds > 0,
           let matcherCall = calls["matcher.track.get"] as? [String: Any],
           let matcherMsg = matcherCall["message"] as? [String: Any],
           let matcherBody = matcherMsg["body"] as? [String: Any],
           let trackObj = matcherBody["track"] as? [String: Any],
           let trackLen = (trackObj["track_length"] as? NSNumber)?.doubleValue,
           trackLen > 0,
           abs(trackLen - targetDurationSeconds) > 12.0 {
            return nil
        }

        // 1. Word-level RichSync (`track.richsync.get`)
        if let richCall = calls["track.richsync.get"] as? [String: Any],
           let richMsg = richCall["message"] as? [String: Any],
           let richBody = richMsg["body"] as? [String: Any],
           let richObj = richBody["richsync"] as? [String: Any],
           let richJsonStr = richObj["richsync_body"] as? String,
           !richJsonStr.isEmpty,
           let parsed = parseMusixmatchRichSync(richJsonStr) {
            return parsed
        }

        // 2. Line-level Subtitles (`track.subtitles.get`)
        if let subCall = calls["track.subtitles.get"] as? [String: Any],
           let subMsg = subCall["message"] as? [String: Any],
           let subBody = subMsg["body"] as? [String: Any],
           let subList = subBody["subtitle_list"] as? [[String: Any]],
           let firstSub = subList.first?["subtitle"] as? [String: Any],
           let subBodyStr = firstSub["subtitle_body"] as? String,
           !subBodyStr.isEmpty {
            if targetDurationSeconds > 0,
               let subLen = (firstSub["subtitle_length"] as? NSNumber)?.doubleValue,
               subLen > 0,
               abs(subLen - targetDurationSeconds) > 12.0 {
                // Skip mismatched-length subtitle so fallback provider can find exact version
            } else if let parsed = parseMusixmatchSubtitle(subBodyStr) {
                return parsed
            }
        }

        // 3. Plain lyrics fallback (`track.lyrics.get`)
        if let lyricsCall = calls["track.lyrics.get"] as? [String: Any],
           let lyricsMsg = lyricsCall["message"] as? [String: Any],
           let lyricsBody = lyricsMsg["body"] as? [String: Any],
           let lyricsObj = lyricsBody["lyrics"] as? [String: Any],
           let rawText = lyricsObj["lyrics_body"] as? String,
           !rawText.isEmpty {
            let cleaned = rawText
                .components(separatedBy: "*******")
                .first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if let parsed = parsePlain(cleaned, providerName: "Musixmatch") {
                return parsed
            }
        }

        return nil
    }

    /// Parses Musixmatch `richsync_body` JSON array (`[{ts, te, x, l: [{c, o}]}]`) into word-synced lines.
    static func parseMusixmatchRichSync(_ jsonString: String) -> LyricsResult? {
        guard let data = jsonString.data(using: .utf8),
              let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return nil
        }

        var lines: [LyricLine] = []
        for item in items {
            guard let ts = (item["ts"] as? NSNumber)?.doubleValue else { continue }
            let te = (item["te"] as? NSNumber)?.doubleValue ?? (ts + 3.0)
            let lineText = (item["x"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !lineText.isEmpty else { continue }

            let lineStartMs = max(0, Int((ts * 1000.0).rounded()))
            let lineEndMs = max(lineStartMs + 300, Int((te * 1000.0).rounded()))
            let lineDurMs = lineEndMs - lineStartMs

            var words: [LyricWord] = []
            if let segs = item["l"] as? [[String: Any]], !segs.isEmpty {
                // Group contiguous non-space chunks + trailing space into clean word spans
                for (i, seg) in segs.enumerated() {
                    let chunk = seg["c"] as? String ?? ""
                    guard !chunk.isEmpty else { continue }
                    let offsetSec = (seg["o"] as? NSNumber)?.doubleValue ?? 0
                    let wordStartMs = max(lineStartMs, Int(((ts + offsetSec) * 1000.0).rounded()))
                    let nextStartMs: Int
                    if i + 1 < segs.count, let nextOff = (segs[i + 1]["o"] as? NSNumber)?.doubleValue {
                        nextStartMs = Int(((ts + nextOff) * 1000.0).rounded())
                    } else {
                        nextStartMs = lineEndMs
                    }
                    let wordDurMs = max(80, nextStartMs - wordStartMs)
                    if chunk == " ", let last = words.last {
                        words[words.count - 1] = LyricWord(
                            id: last.id,
                            startMs: last.startMs,
                            durationMs: last.durationMs,
                            text: last.text + " ",
                            isBackground: last.isBackground
                        )
                    } else {
                        words.append(LyricWord(startMs: wordStartMs, durationMs: wordDurMs, text: chunk))
                    }
                }
            }

            let finalWords = words.isEmpty
                ? synthesizeWordTimings(for: LyricLine(startMs: lineStartMs, durationMs: lineDurMs, text: lineText))
                : words
            lines.append(LyricLine(startMs: lineStartMs, durationMs: lineDurMs, text: lineText, words: finalWords))
        }

        guard !lines.isEmpty else { return nil }
        return LyricsResult(
            providerName: "Musixmatch",
            syncKind: .word,
            lines: insertInstrumentalBreaks(into: lines)
        )
    }

    /// Parses Musixmatch `subtitle_body` (either `mxm` JSON array or standard LRC text).
    static func parseMusixmatchSubtitle(_ body: String) -> LyricsResult? {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("["),
           let data = trimmed.data(using: .utf8),
           let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            var rawEntries: [(ms: Int, text: String)] = []
            for item in items {
                guard let text = (item["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      let timeDict = item["time"] as? [String: Any],
                      let totalSec = (timeDict["total"] as? NSNumber)?.doubleValue else { continue }
                rawEntries.append((ms: max(0, Int((totalSec * 1000.0).rounded())), text: text))
            }
            let nonEmpty = rawEntries.filter { !$0.text.isEmpty }.sorted { $0.ms < $1.ms }
            guard !nonEmpty.isEmpty else { return nil }

            var lines: [LyricLine] = []
            for (idx, entry) in nonEmpty.enumerated() {
                let nextStart = idx + 1 < nonEmpty.count ? nonEmpty[idx + 1].ms : entry.ms + 4500
                let dur = max(400, nextStart - entry.ms)
                let base = LyricLine(startMs: entry.ms, durationMs: dur, text: entry.text)
                let words = synthesizeWordTimings(for: base)
                lines.append(LyricLine(startMs: entry.ms, durationMs: dur, text: entry.text, words: words))
            }
            return LyricsResult(
                providerName: "Musixmatch",
                syncKind: .line,
                lines: insertInstrumentalBreaks(into: lines)
            )
        }
        return parseLRC(trimmed, providerName: "Musixmatch")
    }

    // MARK: - Better Lyrics Proxy (SSE — mirrors `ytm-rs/src/lyrics.rs:from_stream`)

    private func fetchFromBetterLyricsProxy(
        track: Track,
        title: String,
        artist: String,
        durationSeconds: Int
    ) async -> LyricsResult? {
        guard let url = URL(string: Self.lyricsProxyURL) else { return nil }
        var formItems: [(String, String)] = [
            ("videoId", track.id)
        ]
        if !title.isEmpty {
            formItems.append(("song", title))
        }
        if Self.isValidArtist(artist) {
            formItems.append(("artist", artist))
        }
        if durationSeconds > 0 {
            formItems.append(("duration", "\(durationSeconds)"))
        }
        if let album = track.albumTitle, !album.isEmpty {
            formItems.append(("album", album))
        }
        formItems.append(("alwaysFetchMetadata", "false"))

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.proxyUserAgent, forHTTPHeaderField: "User-Agent")
        req.httpBody = Self.formEncode(formItems).data(using: .utf8)

        guard let (data, resp) = try? await http.data(for: req),
              let status = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
              let body = String(data: data, encoding: .utf8) else {
            return nil
        }

        return Self.parseBetterLyricsSSE(body, fallbackDurationMs: durationSeconds * 1000)
    }

    static func parseBetterLyricsSSE(_ body: String, fallbackDurationMs: Int = 0) -> LyricsResult? {
        let normalized = body.replacingOccurrences(of: "\r\n", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        var best: LyricsResult?

        for block in blocks {
            var eventName = ""
            var dataStr = ""
            for rawLine in block.components(separatedBy: "\n") {
                if rawLine.hasPrefix("event:") {
                    eventName = rawLine.dropFirst(6).trimmingCharacters(in: .whitespaces)
                } else if rawLine.hasPrefix("data:") {
                    dataStr += rawLine.dropFirst(5).trimmingCharacters(in: .whitespaces)
                }
            }
            guard !dataStr.isEmpty, dataStr != "[DONE]", eventName != "metadata", eventName != "error",
                  let jsonData = dataStr.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
                continue
            }

            for candidate in parseProxyEventCandidates(obj, fallbackDurationMs: fallbackDurationMs) {
                if best == nil || rank(candidate.syncKind) > rank(best!.syncKind) {
                    best = candidate
                }
            }
        }
        return best
    }

    private static func parseProxyEventCandidates(_ obj: [String: Any], fallbackDurationMs: Int) -> [LyricsResult] {
        let providerRaw = (obj["provider"] as? String) ?? ""
        let results = (obj["results"] as? [String: Any]) ?? obj
        var out: [LyricsResult] = []

        switch providerRaw {
        case "golyrics":
            if let raw = results["lyrics"] as? String, !raw.isEmpty {
                let ttml = extractJSONStringField(from: raw, key: "ttml") ?? raw
                if let parsed = parseTTML(ttml, providerName: "Better Lyrics", fallbackDurationMs: fallbackDurationMs) {
                    out.append(parsed)
                }
            }
        case "binimum":
            if let raw = results["lyrics"] as? String, !raw.isEmpty,
               let parsed = parseTTML(raw, providerName: "BiniLyrics", fallbackDurationMs: fallbackDurationMs) {
                out.append(parsed)
            }
        case "lrclib":
            if let synced = results["synced"] as? String, !synced.isEmpty,
               let parsed = parseLRC(synced, providerName: "LRCLib") {
                out.append(parsed)
            }
            if let plain = results["plain"] as? String, !plain.isEmpty,
               let parsed = parsePlain(plain, providerName: "LRCLib") {
                out.append(parsed)
            }
        case "kugou":
            if let raw = results["lyrics"] as? String,
               let lrc = extractJSONStringField(from: raw, key: "lyrics"),
               let parsed = parseLRC(lrc, providerName: "KuGou") {
                out.append(parsed)
            }
        default:
            let label = providerRaw.isEmpty ? "Better Lyrics" : providerRaw
            if let ttml = (results["ttml"] as? String) ?? (results["lyrics"] as? String),
               ttml.contains("<tt") || ttml.contains("<p ") {
                if let parsed = parseTTML(ttml, providerName: label, fallbackDurationMs: fallbackDurationMs) {
                    out.append(parsed)
                }
            } else if let lrc = (results["synced"] as? String) ?? (results["lrc"] as? String) ?? (results["syncedLyrics"] as? String) ?? (results["lyrics"] as? String) {
                if let synced = parseLRC(lrc, providerName: label) {
                    out.append(synced)
                } else if let plain = parsePlain(lrc, providerName: label) {
                    out.append(plain)
                }
            }
        }
        return out
    }

    private static func extractJSONStringField(from raw: String, key: String) -> String? {
        guard let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let value = dict[key] as? String, !value.isEmpty else {
            return nil
        }
        return value
    }

    // MARK: - Unison (`ytm-rs/src/lyrics.rs:from_unison`)

    private func fetchFromUnison(
        track: Track,
        title: String,
        artist: String,
        durationSeconds: Int
    ) async -> LyricsResult? {
        var comps = URLComponents(string: Self.unisonURL)
        var items = [
            URLQueryItem(name: "v", value: track.id),
            URLQueryItem(name: "song", value: title),
            URLQueryItem(name: "artist", value: artist),
            URLQueryItem(name: "duration", value: "\(durationSeconds)")
        ]
        if let album = track.albumTitle, !album.isEmpty {
            items.append(URLQueryItem(name: "album", value: album))
        }
        comps?.queryItems = items
        guard let url = comps?.url else { return nil }

        var req = URLRequest(url: url)
        req.setValue(Self.lrclibUserAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await http.data(for: req),
              let status = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = root["data"] as? [String: Any] else {
            return nil
        }

        return Self.parseUnisonData(payload, fallbackDurationMs: durationSeconds * 1000)
    }

    static func parseUnisonData(_ payload: [String: Any], fallbackDurationMs: Int = 0) -> LyricsResult? {
        if let format = payload["format"] as? String,
           let lyricsText = payload["lyrics"] as? String, !lyricsText.isEmpty {
            switch format.lowercased() {
            case "ttml":
                return parseTTML(lyricsText, providerName: "Unison", fallbackDurationMs: fallbackDurationMs)
            case "lrc", "elrc":
                return parseLRC(lyricsText, providerName: "Unison")
            case "plain":
                return parsePlain(lyricsText, providerName: "Unison")
            default:
                break
            }
        }
        if let ttml = payload["ttml"] as? String, let res = parseTTML(ttml, providerName: "Unison", fallbackDurationMs: fallbackDurationMs) {
            return res
        }
        if let lrc = payload["lrc"] as? String, let res = parseLRC(lrc, providerName: "Unison") {
            return res
        }
        if let plain = payload["plain"] as? String, let res = parsePlain(plain, providerName: "Unison") {
            return res
        }
        return nil
    }

    // MARK: - LRCLib (Duration-Strict + Vietnamese Diacritic-Aware Matching)

    private func fetchFromLRCLib(
        track: Track,
        title: String,
        artist: String,
        durationSeconds: Int
    ) async -> LyricsResult? {
        guard !title.isEmpty else { return nil }
        let validArtist = Self.isValidArtist(artist) ? artist : ""

        let primaryHits = await queryLRCLib(items: [
            URLQueryItem(name: "track_name", value: title)
        ] + (validArtist.isEmpty ? [] : [URLQueryItem(name: "artist_name", value: validArtist)]))

        if let best = Self.pickBestLRCLibHit(
            from: primaryHits,
            expectedTitle: title,
            expectedArtist: validArtist,
            targetDuration: Double(durationSeconds)
        ), best.syncKind != .unsynced {
            return best
        }

        // Punctuation-stripped + free-text fallback for Vietnamese titles (e.g. "Ai Là Người Thương Em?")
        let strippedTitle = Self.stripSearchPunctuation(title)
        let qValue = validArtist.isEmpty ? strippedTitle : "\(strippedTitle) \(validArtist)"
        let fallbackHits = await queryLRCLib(items: [URLQueryItem(name: "q", value: qValue)])

        let combinedHits = primaryHits + fallbackHits
        return Self.pickBestLRCLibHit(
            from: combinedHits,
            expectedTitle: title,
            expectedArtist: validArtist,
            targetDuration: Double(durationSeconds)
        )
    }

    private func queryLRCLib(items: [URLQueryItem]) async -> [[String: Any]] {
        var comps = URLComponents(string: Self.lrclibSearchURL)
        comps?.queryItems = items
        guard let url = comps?.url else { return [] }

        var req = URLRequest(url: url)
        req.setValue(Self.lrclibUserAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await http.data(for: req),
              let status = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
              let hits = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return hits
    }

    /// Scores LRCLib candidates by tight duration match + Vietnamese title/artist alignment so studio
    /// tracks never pick mismatched MV/remix LRC timestamps.
    static func pickBestLRCLibHit(
        from hits: [[String: Any]],
        expectedTitle: String,
        expectedArtist: String,
        targetDuration: Double
    ) -> LyricsResult? {
        guard !hits.isEmpty else { return nil }
        let usableHits = hits.filter { ($0["instrumental"] as? Bool) != true }
        let base = usableHits.isEmpty ? hits : usableHits

        let normTitle = foldVietnamese(expectedTitle)
        let normArtist = foldVietnamese(expectedArtist)

        func scoreHit(_ hit: [String: Any]) -> (synced: Bool, score: Double, durDiff: Double) {
            let hasSynced = (hit["syncedLyrics"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            let hitTitle = foldVietnamese(hit["trackName"] as? String ?? "")
            let hitArtist = foldVietnamese(hit["artistName"] as? String ?? "")
            let dur = (hit["duration"] as? NSNumber)?.doubleValue ?? 0
            let durDiff = (targetDuration > 0 && dur > 0) ? abs(dur - targetDuration) : 0

            var s: Double = 0
            if !normTitle.isEmpty {
                if hitTitle == normTitle { s += 40 }
                else if hitTitle.contains(normTitle) || normTitle.contains(hitTitle) { s += 24 }
            }
            if !normArtist.isEmpty {
                if hitArtist == normArtist { s += 30 }
                else if hitArtist.contains(normArtist) || normArtist.contains(hitArtist) { s += 18 }
            }
            if targetDuration > 0 && dur > 0 {
                if durDiff <= 2.5 { s += 50 }
                else if durDiff <= 5.0 { s += 32 }
                else if durDiff <= 8.0 { s += 14 }
                else if durDiff > 12.0 { s -= 60 }
            }
            return (hasSynced, s, durDiff)
        }

        let ranked = base.map { ($0, scoreHit($0)) }.sorted { lhs, rhs in
            if lhs.1.synced != rhs.1.synced { return lhs.1.synced }
            if abs(lhs.1.score - rhs.1.score) > 0.5 { return lhs.1.score > rhs.1.score }
            return lhs.1.durDiff < rhs.1.durDiff
        }

        // First pass: synced lyrics whose duration is within ±12 s of the playing stream
        for (hit, meta) in ranked where meta.synced {
            if targetDuration > 0 && meta.durDiff > 12.0 { continue }
            if let synced = hit["syncedLyrics"] as? String, !synced.isEmpty,
               let parsed = Self.parseLRC(synced, providerName: "LRCLib") {
                return parsed
            }
        }
        // Second pass: plain lyrics fallback
        for (hit, _) in ranked {
            if let plain = hit["plainLyrics"] as? String, !plain.isEmpty,
               let parsed = Self.parsePlain(plain, providerName: "LRCLib") {
                return parsed
            }
        }
        return nil
    }

    private static func foldVietnamese(_ text: String) -> String {
        let stripped = stripSearchPunctuation(text)
            .replacingOccurrences(of: "đ", with: "d")
            .replacingOccurrences(of: "Đ", with: "d")
        return stripped
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "vi_VN"))
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private static func isValidArtist(_ artist: String) -> Bool {
        let trimmed = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed != "Nghệ sĩ không rõ" && trimmed != "Unknown Artist"
    }

    private static func stripSearchPunctuation(_ text: String) -> String {
        let disallowed = CharacterSet(charactersIn: "?¿!¡\"'“”‘’()[]{}.,;:-–—")
        let cleaned = text.unicodeScalars.map { disallowed.contains($0) ? " " : String($0) }.joined()
        return cleaned.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: - Parsers (TTML, LRC with [offset:], Plain)

    static func parseTTML(_ xml: String, providerName: String, fallbackDurationMs: Int = 0) -> LyricsResult? {
        guard let data = xml.data(using: .utf8) else { return nil }
        let delegate = TTMLParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()

        var lines = delegate.lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !lines.isEmpty else { return nil }

        // Repair missing or zero `end` timestamps (`ytm-rs/src/lyrics.rs:1594`) and synthesize word spans for line-only TTML
        for i in lines.indices {
            let line = lines[i]
            let fixedDur: Int
            if line.durationMs <= 0 {
                let nextStart = (i + 1 < lines.count) ? lines[i + 1].startMs : max(fallbackDurationMs, line.startMs + 4500)
                fixedDur = max(500, nextStart - line.startMs)
            } else {
                fixedDur = line.durationMs
            }
            let words = line.words.isEmpty && (line.startMs > 0 || fixedDur > 0)
                ? synthesizeWordTimings(for: LyricLine(startMs: line.startMs, durationMs: fixedDur, text: line.text))
                : line.words
            lines[i] = LyricLine(id: line.id, startMs: line.startMs, durationMs: fixedDur, text: line.text, words: words)
        }

        let hasWordSync = delegate.lines.contains { line in line.words.contains { $0.durationMs > 0 } }
        let hasLineSync = lines.contains { $0.startMs > 0 }
        let sync: LyricsSyncKind = hasWordSync ? .word : (hasLineSync ? .line : .unsynced)
        let enriched = sync == .unsynced ? lines : insertInstrumentalBreaks(into: lines)
        return LyricsResult(providerName: providerName, syncKind: sync, lines: enriched)
    }

    static func parseLRC(_ lrc: String, providerName: String) -> LyricsResult? {
        var entries: [(ms: Int, text: String)] = []
        var offsetMs = 0

        let timePattern = #"\[(\d{1,2}):(\d{2})(?:[\.:](\d{1,3}))?\]"#
        let offsetPattern = #"\[offset:\s*([+-]?\d+)\s*\]"#
        guard let regex = try? NSRegularExpression(pattern: timePattern) else { return nil }
        let offsetRegex = try? NSRegularExpression(pattern: offsetPattern, options: [.caseInsensitive])

        for rawLine in lrc.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let nsLine = line as NSString

            // Honor standard LRC `[offset:+/-ms]` metadata tag (common on Vietnamese LRCLib uploads)
            if let offsetMatch = offsetRegex?.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length)),
               let parsedOffset = Int(nsLine.substring(with: offsetMatch.range(at: 1))) {
                offsetMs = parsedOffset
                continue
            }

            let matches = regex.matches(in: line, range: NSRange(location: 0, length: nsLine.length))
            guard !matches.isEmpty else { continue }

            let lastEnd = matches.last!.range.upperBound
            let lyricText = nsLine.substring(from: lastEnd).trimmingCharacters(in: .whitespaces)
            for match in matches {
                guard let m = Int(nsLine.substring(with: match.range(at: 1))),
                      let s = Int(nsLine.substring(with: match.range(at: 2))) else { continue }
                var msFrac = 0
                if match.range(at: 3).location != NSNotFound {
                    let fracStr = nsLine.substring(with: match.range(at: 3))
                    if let rawFrac = Int(fracStr) {
                        msFrac = fracStr.count == 2 ? rawFrac * 10 : (fracStr.count == 1 ? rawFrac * 100 : rawFrac)
                    }
                }
                // Standard LRC spec: positive offset shifts lyrics earlier (subtracted from timestamp)
                let adjustedMs = max(0, (m * 60 + s) * 1000 + msFrac - offsetMs)
                entries.append((ms: adjustedMs, text: lyricText))
            }
        }

        entries.sort { $0.ms < $1.ms }
        let nonEmpty = entries.filter { !$0.text.isEmpty }
        guard !nonEmpty.isEmpty else { return nil }

        var lines: [LyricLine] = []
        for (idx, item) in nonEmpty.enumerated() {
            let nextStart = idx + 1 < nonEmpty.count ? nonEmpty[idx + 1].ms : item.ms + 5000
            let dur = max(450, nextStart - item.ms)
            let baseLine = LyricLine(startMs: item.ms, durationMs: dur, text: item.text)
            let precomputedWords = synthesizeWordTimings(for: baseLine)
            lines.append(LyricLine(startMs: item.ms, durationMs: dur, text: item.text, words: precomputedWords))
        }
        return LyricsResult(providerName: providerName, syncKind: .line, lines: insertInstrumentalBreaks(into: lines))
    }

    /// Precomputes stable word timings tuned for both English and monosyllabic Vietnamese vocals:
    /// blends uniform syllable-beat pacing (55%) with character weight (45%) so short Vietnamese words
    /// stay locked to the actual vocal cadence instead of racing ahead.
    static func synthesizeWordTimings(for line: LyricLine) -> [LyricWord] {
        let tokens = line.text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard !tokens.isEmpty else { return [] }

        let totalChars = max(tokens.reduce(0) { $0 + max($1.count, 1) }, 1)
        let naturalSingMs = max(1200, min(line.durationMs, max(tokens.count * 440, totalChars * 95)))
        let activeWindowMs = max(450, min(line.durationMs, naturalSingMs))

        var cursorMs = line.startMs
        var words: [LyricWord] = []
        words.reserveCapacity(tokens.count)

        let uniformShare = 1.0 / Double(tokens.count)
        for (idx, token) in tokens.enumerated() {
            let charShare = Double(max(token.count, 1)) / Double(totalChars)
            let weight = 0.55 * uniformShare + 0.45 * charShare
            let wordDur = max(110, Int((Double(activeWindowMs) * weight).rounded()))
            let suffix = idx < tokens.count - 1 ? " " : ""
            words.append(
                LyricWord(
                    startMs: cursorMs,
                    durationMs: wordDur,
                    text: token + suffix,
                    isBackground: false
                )
            )
            cursorMs += wordDur
        }
        return words
    }

    /// Inserts instrumental dot-break lines for gaps > 5 s (`ytm-rs/src/lyrics.rs` & `karaoke.rs`).
    static func insertInstrumentalBreaks(into lines: [LyricLine]) -> [LyricLine] {
        guard !lines.isEmpty else { return lines }
        var out: [LyricLine] = []
        if let first = lines.first, first.startMs > 5000 {
            out.append(LyricLine(startMs: 0, durationMs: first.startMs, text: "", isInstrumental: true))
        }
        for (i, line) in lines.enumerated() {
            out.append(line)
            if i + 1 < lines.count {
                let next = lines[i + 1]
                let gapStart = line.words.isEmpty ? (line.startMs + min(line.durationMs, 4500)) : line.endMs
                let gap = next.startMs - gapStart
                if gap > 5000 {
                    out.append(LyricLine(startMs: gapStart, durationMs: gap, text: "", isInstrumental: true))
                }
            }
        }
        return out
    }

    static func parsePlain(_ text: String, providerName: String) -> LyricsResult? {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { LyricLine(startMs: 0, durationMs: 0, text: $0) }
        guard !lines.isEmpty else { return nil }
        return LyricsResult(providerName: providerName, syncKind: .unsynced, lines: lines)
    }

    static func parseTTMLTime(_ raw: String?) -> Int {
        guard let raw else { return 0 }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("ms"), let val = Double(trimmed.dropLast(2)) {
            return Int(val.rounded())
        }
        if trimmed.hasSuffix("s"), let val = Double(trimmed.dropLast(1)) {
            return Int((val * 1000).rounded())
        }
        let parts = trimmed.split(separator: ":")
        if parts.count == 3,
           let h = Double(parts[0]), let m = Double(parts[1]), let s = Double(parts[2]) {
            return Int(((h * 3600 + m * 60 + s) * 1000).rounded())
        }
        if parts.count == 2,
           let m = Double(parts[0]), let s = Double(parts[1]) {
            return Int(((m * 60 + s) * 1000).rounded())
        }
        if let s = Double(trimmed) {
            return Int((s * 1000).rounded())
        }
        return 0
    }

    private static func cleanedTitle(_ title: String) -> String {
        let patterns = [
            #"\s*[\(\[]\s*(official|lyric|audio|video|hd|4k|visualizer|remastered|mv|music video).*?[\)\]]"#,
            #"\s*[\(\[]\s*(feat\.?|ft\.?|cùng với).*?[\)\]]"#
        ]
        var cleaned = title
        for pat in patterns {
            if let rx = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]) {
                let range = NSRange(location: 0, length: (cleaned as NSString).length)
                cleaned = rx.stringByReplacingMatches(in: cleaned, range: range, withTemplate: "")
            }
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func formEncode(_ items: [(String, String)]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return items.map { k, v in
            let ek = k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k
            let ev = v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v
            return "\(ek)=\(ev)"
        }.joined(separator: "&")
    }
}

private final class TTMLParserDelegate: NSObject, XMLParserDelegate {
    var lines: [LyricLine] = []

    private var inParagraph = false
    private var pStartMs = 0
    private var pEndMs = 0
    private var pText = ""
    private var pWords: [LyricWord] = []

    private var inSpan = false
    private var spanStartMs = 0
    private var spanEndMs = 0
    private var spanIsBG = false
    private var spanText = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        let name = elementName.lowercased()
        if name == "p" {
            inParagraph = true
            pStartMs = LyricsService.parseTTMLTime(attributeDict["begin"])
            pEndMs = LyricsService.parseTTMLTime(attributeDict["end"])
            pText = ""
            pWords = []
        } else if name == "span" && inParagraph {
            let role = attributeDict["ttm:role"] ?? attributeDict["role"] ?? ""
            if role == "x-translation" || role == "x-roman" {
                return
            }
            inSpan = true
            spanStartMs = LyricsService.parseTTMLTime(attributeDict["begin"])
            spanEndMs = LyricsService.parseTTMLTime(attributeDict["end"])
            spanIsBG = (role == "x-bg")
            spanText = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inParagraph else { return }
        if inSpan {
            spanText += string
        } else {
            if string.contains(where: \.isWhitespace), let last = pWords.last, !last.text.hasSuffix(" ") {
                pWords[pWords.count - 1] = LyricWord(
                    id: last.id,
                    startMs: last.startMs,
                    durationMs: last.durationMs,
                    text: last.text + " ",
                    isBackground: last.isBackground
                )
            }
            pText += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = elementName.lowercased()
        if name == "span" && inSpan {
            let cleaned = spanText
            if !cleaned.isEmpty {
                let dur = max(0, spanEndMs - spanStartMs)
                if spanStartMs > 0 || dur > 0 {
                    pWords.append(LyricWord(startMs: spanStartMs, durationMs: dur, text: cleaned, isBackground: spanIsBG))
                }
                pText += cleaned
            }
            inSpan = false
            spanText = ""
        } else if name == "p" && inParagraph {
            let normalized = pText.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !normalized.isEmpty {
                let dur = pEndMs > pStartMs ? (pEndMs - pStartMs) : 0
                lines.append(LyricLine(startMs: pStartMs, durationMs: dur, text: normalized, words: pWords))
            }
            inParagraph = false
            pText = ""
            pWords = []
        }
    }
}
