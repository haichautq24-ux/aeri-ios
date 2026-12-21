import Foundation

/// Ports `ytm-rs/src/lyrics.rs`: fetches word/line synced lyrics from Better Lyrics proxy,
/// Unison, LRCLib, and YouTube Music's own plain lyrics tab.
actor LyricsService {
    static let shared = LyricsService()

    private static let lyricsProxyURL = "https://lyrics.aerimusic.app/v2/lyrics"
    private static let unisonURL = "https://unison.betterlyrics.org/lyrics"
    private static let lrclibSearchURL = "https://lrclib.net/api/search"
    private static let userAgent = "Aeri-iOS/1.0 (https://github.com/grapedjuice/ytm-rs)"

    private let http: URLSession
    private var cache: [String: LyricsResult] = [:]

    init(http: URLSession? = nil) {
        if let http {
            self.http = http
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 12
            self.http = URLSession(configuration: cfg)
        }
    }

    func fetchLyrics(for track: Track) async -> LyricsResult? {
        if let cached = cache[track.id] {
            return cached
        }

        let cleanTitle = Self.cleanedTitle(track.title)
        let primaryArtist = track.artists.first?.name ?? track.artistLine

        async let proxyResult = fetchFromBetterLyricsProxy(track: track, title: cleanTitle, artist: primaryArtist)
        async let unisonResult = fetchFromUnison(track: track, title: cleanTitle, artist: primaryArtist)
        async let lrclibResult = fetchFromLRCLib(track: track, title: cleanTitle, artist: primaryArtist)
        async let ytPlain = try? InnerTubeClient.shared.fetchYouTubePlainLyrics(videoId: track.id)

        let candidates: [LyricsResult] = [
            await proxyResult,
            await unisonResult,
            await lrclibResult,
            (await ytPlain).flatMap { Self.parsePlain($0, providerName: "YouTube Music") }
        ].compactMap { $0 }

        // Prefer word-synced > line-synced > unsynced
        let ranked = candidates.sorted { lhs, rhs in
            Self.rank(lhs.syncKind) > Self.rank(rhs.syncKind)
        }

        if let best = ranked.first {
            cache[track.id] = best
            return best
        }
        return nil
    }

    private static func rank(_ kind: LyricsSyncKind) -> Int {
        switch kind {
        case .word: return 3
        case .line: return 2
        case .unsynced: return 1
        }
    }

    // MARK: - Better Lyrics Proxy (SSE)

    private func fetchFromBetterLyricsProxy(track: Track, title: String, artist: String) async -> LyricsResult? {
        guard let url = URL(string: Self.lyricsProxyURL) else { return nil }
        var formItems: [(String, String)] = [
            ("song", title),
            ("artist", artist),
            ("videoId", track.id)
        ]
        if let album = track.albumTitle, !album.isEmpty {
            formItems.append(("album", album))
        }
        if let dur = track.durationSeconds, dur > 0 {
            formItems.append(("duration", "\(dur)"))
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        req.httpBody = Self.formEncode(formItems).data(using: .utf8)

        guard let (data, resp) = try? await http.data(for: req),
              let status = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
              let body = String(data: data, encoding: .utf8) else {
            return nil
        }

        var best: LyricsResult?
        for rawLine in body.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("data:") else { continue }
            let jsonPart = trimmed.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let jsonData = jsonPart.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
                continue
            }
            if let parsed = Self.parseProxyEvent(obj) {
                if best == nil || Self.rank(parsed.syncKind) > Self.rank(best!.syncKind) {
                    best = parsed
                }
            }
        }
        return best
    }

    private static func parseProxyEvent(_ obj: [String: Any]) -> LyricsResult? {
        let provider = (obj["provider"] as? String) ?? "Better Lyrics"
        if let ttml = obj["ttml"] as? String ?? (obj["lyrics"] as? String),
           ttml.contains("<tt") || ttml.contains("<p ") {
            return parseTTML(ttml, providerName: provider)
        }
        if let lrc = obj["lrc"] as? String ?? (obj["syncedLyrics"] as? String) ?? (obj["lyrics"] as? String) {
            if let synced = parseLRC(lrc, providerName: provider) {
                return synced
            }
            return parsePlain(lrc, providerName: provider)
        }
        return nil
    }

    // MARK: - Unison

    private func fetchFromUnison(track: Track, title: String, artist: String) async -> LyricsResult? {
        var comps = URLComponents(string: Self.unisonURL)
        var items = [
            URLQueryItem(name: "v", value: track.id),
            URLQueryItem(name: "song", value: title),
            URLQueryItem(name: "artist", value: artist),
            URLQueryItem(name: "duration", value: "\(track.durationSeconds ?? 0)")
        ]
        if let album = track.albumTitle, !album.isEmpty {
            items.append(URLQueryItem(name: "album", value: album))
        }
        comps?.queryItems = items
        guard let url = comps?.url else { return nil }

        var req = URLRequest(url: url)
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await http.data(for: req),
              let status = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = root["data"] as? [String: Any] else {
            return nil
        }

        if let ttml = payload["ttml"] as? String, let res = Self.parseTTML(ttml, providerName: "Unison") {
            return res
        }
        if let lrc = payload["lrc"] as? String, let res = Self.parseLRC(lrc, providerName: "Unison") {
            return res
        }
        if let plain = payload["plain"] as? String, let res = Self.parsePlain(plain, providerName: "Unison") {
            return res
        }
        return nil
    }

    // MARK: - LRCLib

    private func fetchFromLRCLib(track: Track, title: String, artist: String) async -> LyricsResult? {
        guard !title.isEmpty else { return nil }
        var comps = URLComponents(string: Self.lrclibSearchURL)
        var items = [URLQueryItem(name: "track_name", value: title)]
        if !artist.isEmpty && artist != "Unknown Artist" {
            items.append(URLQueryItem(name: "artist_name", value: artist))
        }
        comps?.queryItems = items
        guard let url = comps?.url else { return nil }

        var req = URLRequest(url: url)
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await http.data(for: req),
              let status = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
              let hits = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              !hits.isEmpty else {
            return nil
        }

        let targetDur = Double(track.durationSeconds ?? 0)
        let matching = hits.filter { hit in
            guard targetDur > 0, let dur = hit["duration"] as? Double else { return true }
            return abs(dur - targetDur) <= 5.0
        }
        let pool = matching.isEmpty ? hits : matching

        // Prefer synced over plain, closest duration first
        let sorted = pool.sorted { a, b in
            let aSynced = (a["syncedLyrics"] as? String)?.isEmpty == false
            let bSynced = (b["syncedLyrics"] as? String)?.isEmpty == false
            if aSynced != bSynced { return aSynced }
            let aDiff = abs(((a["duration"] as? Double) ?? targetDur) - targetDur)
            let bDiff = abs(((b["duration"] as? Double) ?? targetDur) - targetDur)
            return aDiff < bDiff
        }

        for hit in sorted {
            if let synced = hit["syncedLyrics"] as? String, !synced.isEmpty,
               let parsed = Self.parseLRC(synced, providerName: "LRCLib") {
                return parsed
            }
            if let plain = hit["plainLyrics"] as? String, !plain.isEmpty,
               let parsed = Self.parsePlain(plain, providerName: "LRCLib") {
                return parsed
            }
        }
        return nil
    }

    // MARK: - Parsers (TTML, LRC, Plain)

    static func parseTTML(_ xml: String, providerName: String) -> LyricsResult? {
        guard let data = xml.data(using: .utf8) else { return nil }
        let delegate = TTMLParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()

        let lines = delegate.lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !lines.isEmpty else { return nil }
        let hasWordSync = lines.contains { line in line.words.contains { $0.durationMs > 0 } }
        let hasLineSync = lines.contains { $0.startMs > 0 }
        let sync: LyricsSyncKind = hasWordSync ? .word : (hasLineSync ? .line : .unsynced)
        let enriched = sync == .unsynced ? lines : insertInstrumentalBreaks(into: lines)
        return LyricsResult(providerName: providerName, syncKind: sync, lines: enriched)
    }

    static func parseLRC(_ lrc: String, providerName: String) -> LyricsResult? {
        var entries: [(ms: Int, text: String)] = []
        let pattern = #"\[(\d{1,2}):(\d{2})(?:[\.:](\d{1,3}))?\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }

        for rawLine in lrc.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let nsLine = line as NSString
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
                entries.append((ms: (m * 60 + s) * 1000 + msFrac, text: lyricText))
            }
        }

        entries.sort { $0.ms < $1.ms }
        let nonEmpty = entries.filter { !$0.text.isEmpty }
        guard !nonEmpty.isEmpty else { return nil }

        var lines: [LyricLine] = []
        for (idx, item) in nonEmpty.enumerated() {
            let nextStart = idx + 1 < nonEmpty.count ? nonEmpty[idx + 1].ms : item.ms + 5000
            let dur = max(500, nextStart - item.ms)
            let baseLine = LyricLine(startMs: item.ms, durationMs: dur, text: item.text)
            let precomputedWords = synthesizeWordTimings(for: baseLine)
            lines.append(LyricLine(startMs: item.ms, durationMs: dur, text: item.text, words: precomputedWords))
        }
        return LyricsResult(providerName: providerName, syncKind: .line, lines: insertInstrumentalBreaks(into: lines))
    }

    /// Precomputes stable character-weighted word timings once per LRC line so 120fps rendering
    /// performs zero per-frame allocations and keeps SwiftUI view identities completely stable.
    static func synthesizeWordTimings(for line: LyricLine) -> [LyricWord] {
        let tokens = line.text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard !tokens.isEmpty else { return [] }

        let totalChars = max(tokens.reduce(0) { $0 + max($1.count, 1) }, 1)
        let naturalSingMs = max(1400, min(line.durationMs, totalChars * 95))
        let activeWindowMs = max(500, min(line.durationMs, naturalSingMs))

        var cursorMs = line.startMs
        var words: [LyricWord] = []
        words.reserveCapacity(tokens.count)

        for (idx, token) in tokens.enumerated() {
            let weight = Double(max(token.count, 1)) / Double(totalChars)
            let wordDur = max(120, Int((Double(activeWindowMs) * weight).rounded()))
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
            #"\s*[\(\[]\s*(official|lyric|audio|video|hd|4k|visualizer|remastered).*?[\)\]]"#,
            #"\s*[\(\[]\s*(feat\.?|ft\.?).*?[\)\]]"#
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
                let dur = max(500, pEndMs - pStartMs)
                lines.append(LyricLine(startMs: pStartMs, durationMs: dur, text: normalized, words: pWords))
            }
            inParagraph = false
            pText = ""
            pWords = []
        }
    }
}
