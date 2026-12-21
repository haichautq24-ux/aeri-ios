import XCTest
@testable import Aeri

final class CoreParserTests: XCTestCase {
    func testSAPISIDHashFormat() {
        let cookie = "SID=abc; SAPISID=test_sapisid_value; __Secure-1PAPISID=p1_val"
        let header = InnerTubeClient.sapisidAuthorization(
            cookie: cookie,
            origin: "https://music.youtube.com",
            timestamp: 1_700_000_000
        )
        XCTAssertNotNil(header)
        XCTAssertTrue(header?.contains("SAPISIDHASH 1700000000_") == true)
        XCTAssertTrue(header?.contains("SAPISID1PHASH 1700000000_") == true)
    }

    func testHLSAudioPlaylistPicksOriginalTrack() {
        let master = """
        #EXTM3U
        #EXT-X-MEDIA:URI="https://m/234/ar",TYPE=AUDIO,GROUP-ID="234",LANGUAGE="ar",YT-EXT-AUDIO-CONTENT-ID="ar.3",DEFAULT=NO
        #EXT-X-MEDIA:URI="https://m/234/en",TYPE=AUDIO,GROUP-ID="234",LANGUAGE="en-US",YT-EXT-AUDIO-CONTENT-ID="en-US.4",DEFAULT=NO
        """
        let picked = InnerTubeClient.parseHLSAudioPlaylist(master: master, group: "234", preferredTrackId: "en-US.4")
        XCTAssertEqual(picked, "https://m/234/en")
    }

    func testOriginalXtagsDetection() {
        let dubbed = "Cg8KBWFjb250EgZkdWJiZWQKCgoEbGFuZxICYXI"
        let original = "ChEKBWFjb250EghvcmlnaW5hbAoNCgRsYW5nEgVlbi1VUw"
        XCTAssertTrue(InnerTubeClient.isOriginalXtags(original))
        XCTAssertFalse(InnerTubeClient.isOriginalXtags(dubbed))
        XCTAssertFalse(InnerTubeClient.isOriginalXtags("not-valid-base64!!!"))
    }

    func testDurationParser() {
        XCTAssertEqual(InnerTubeClient.parseDuration("3:45"), 225)
        XCTAssertEqual(InnerTubeClient.parseDuration("1:02:03"), 3723)
        XCTAssertNil(InnerTubeClient.parseDuration("12:xx:34"))
        XCTAssertNil(InnerTubeClient.parseDuration("Album"))
    }

    func testTTMLWordSyncParser() {
        let xml = """
        <tt xmlns="http://www.w3.org/ns/ttml">
          <body><div>
            <p begin="00:01.000" end="00:04.000">
              <span begin="00:01.000" end="00:02.000">Hello </span>
              <span begin="00:02.000" end="00:04.000">world</span>
            </p>
          </div></body>
        </tt>
        """
        let parsed = LyricsService.parseTTML(xml, providerName: "Better Lyrics")
        XCTAssertEqual(parsed?.syncKind, .word)
        XCTAssertEqual(parsed?.lines.count, 1)
        XCTAssertEqual(parsed?.lines.first?.text, "Hello world")
        XCTAssertEqual(parsed?.lines.first?.words.count, 2)
        XCTAssertEqual(parsed?.lines.first?.words.first?.startMs, 1000)
    }

    func testLRCParser() {
        let lrc = """
        [00:10.50]First line
        [00:15.25]Second line
        """
        let parsed = LyricsService.parseLRC(lrc, providerName: "LRCLib")
        XCTAssertEqual(parsed?.syncKind, .line)
        XCTAssertEqual(parsed?.lines.count, 3)
        XCTAssertTrue(parsed?.lines.first?.isInstrumental == true)
        XCTAssertEqual(parsed?.lines[1].startMs, 10_500)
        XCTAssertEqual(parsed?.lines.last?.startMs, 15_250)
    }

    func testEQPresetsHaveTenBandsAndVietnamLocale() {
        for preset in EQPreset.allCases {
            XCTAssertEqual(preset.gains.count, 10)
        }
        XCTAssertEqual(ContentLocale.vietnam.hl, "vi")
        XCTAssertEqual(ContentLocale.vietnam.gl, "VN")
    }

    func testArtProcessorPaletteAndGreyscaleGuard() {
        let grey = Array(repeating: (Float(60), Float(60), Float(60)), count: 256)
        let greyResult = ArtProcessor.analysePalette(grey)
        XCTAssertEqual(greyResult.colourfulness, 0.0, accuracy: 0.01)

        let cyan = Array(repeating: (Float(30), Float(180), Float(240)), count: 256)
        let cyanResult = ArtProcessor.analysePalette(cyan)
        XCTAssertGreaterThan(cyanResult.colourfulness, 0.5)
        XCTAssertGreaterThan(cyanResult.accent.2, cyanResult.accent.0)
    }

    func testInstrumentalBreakInsertedForLongGap() {
        let lines = [
            LyricLine(startMs: 1000, durationMs: 2000, text: "Line 1"),
            LyricLine(startMs: 12_000, durationMs: 2000, text: "Line 2")
        ]
        let enriched = LyricsService.insertInstrumentalBreaks(into: lines)
        XCTAssertEqual(enriched.count, 3)
        XCTAssertTrue(enriched[1].isInstrumental)
    }

    func testGenreDetectionAndDeduplication() {
        let balladTrack = Track(id: "v1", title: "Anh Sai Đường, Em Nhầm Hướng", artists: [ArtistLink(name: "Quân A.P", browseId: nil)])
        let balladGenres = ListeningHistoryStore.detectGenres(for: balladTrack)
        XCTAssertTrue(balladGenres.contains(.vpop))
        XCTAssertTrue(balladGenres.contains(.ballad))

        let personaTrack = Track(id: "p1", title: "It's Going Down Now", artists: [ArtistLink(name: "ATLUS Sound Team", browseId: nil)], albumTitle: "Persona 3 Reload OST")
        XCTAssertTrue(ListeningHistoryStore.detectGenres(for: personaTrack).contains(.animeOST))

        let deduped = RecommendationEngine.deduplicateTracks([balladTrack, personaTrack, balladTrack])
        XCTAssertEqual(deduped.count, 2)
    }

    func testSynthesizeWordTimingsForLineSyncedLyrics() {
        let line = LyricLine(startMs: 10_000, durationMs: 4000, text: "Anh sai đường em nhầm hướng")
        let words = LyricsView.synthesizeWordTimings(for: line)
        XCTAssertEqual(words.count, 6)
        XCTAssertEqual(words.first?.startMs, 10_000)
        XCTAssertTrue(words.first?.text.hasSuffix(" ") == true)
        XCTAssertTrue(words.last?.text.hasSuffix(" ") == false)
    }

    func testParseSearchSuggestionsExtractsQueries() {
        let sample: [String: Any] = [
            "contents": [
                [
                    "searchSuggestionsSectionRenderer": [
                        "contents": [
                            [
                                "searchSuggestionRenderer": [
                                    "suggestion": ["runs": [["text": "anh sai đường"]]]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let parsed = InnerTubeClient.parseSearchSuggestions(sample)
        XCTAssertEqual(parsed.queries, ["anh sai đường"])
    }

    func testCrossPlaylistAllocationEliminatesOverlap() {
        let sharedPool = (1...16).map { Track(id: "t\($0)", title: "Song \($0)") }
        let c1 = RecommendationEngine.PlaylistCandidate(
            id: "vpop", title: "V-Pop Mix", genre: .vpop,
            seedLabel: "", fallbackSubtitle: "", pool: sharedPool
        )
        let c2 = RecommendationEngine.PlaylistCandidate(
            id: "ballad", title: "Ballad Mix", genre: .ballad,
            seedLabel: "", fallbackSubtitle: "", pool: sharedPool
        )

        let playlists = RecommendationEngine.allocateDistinctPlaylists(candidates: [c1, c2], targetCount: 8, minCount: 6)
        XCTAssertEqual(playlists.count, 2)
        let ids1 = Set(playlists[0].tracks.map(\.id))
        let ids2 = Set(playlists[1].tracks.map(\.id))
        XCTAssertEqual(ids1.count, 8)
        XCTAssertEqual(ids2.count, 8)
        XCTAssertTrue(ids1.isDisjoint(with: ids2), "Playlists should have zero overlap when enough distinct tracks exist")
    }

    func testSearchHistoryDedupAndCap() {
        let t1 = Track(id: "s1", title: "One")
        let t2 = Track(id: "s2", title: "Two")
        let t3 = Track(id: "s3", title: "Three")

        var list: [Track] = []
        list = SearchHistoryStore.updatedHistory(list, with: t1, maxCount: 2)
        list = SearchHistoryStore.updatedHistory(list, with: t2, maxCount: 2)
        list = SearchHistoryStore.updatedHistory(list, with: t1, maxCount: 2)
        XCTAssertEqual(list.map(\.id), ["s1", "s2"])

        list = SearchHistoryStore.updatedHistory(list, with: t3, maxCount: 2)
        XCTAssertEqual(list.map(\.id), ["s3", "s1"])
    }

    func testDataSaverForcesLowQualityOnCellular() {
        XCTAssertEqual(
            SettingsStore.resolveEffectiveQuality(preferred: .high, dataSaverEnabled: false, isOnCellular: true),
            .high
        )
        XCTAssertEqual(
            SettingsStore.resolveEffectiveQuality(preferred: .high, dataSaverEnabled: true, isOnCellular: false),
            .high
        )
        XCTAssertEqual(
            SettingsStore.resolveEffectiveQuality(preferred: .high, dataSaverEnabled: true, isOnCellular: true),
            .low
        )
        XCTAssertEqual(
            SettingsStore.resolveEffectiveQuality(preferred: .medium, dataSaverEnabled: true, isOnCellular: true),
            .low
        )
    }

    func testSpotifyNextTrackRankerKeepsRemixesCoversAndSpacesArtists() {
        let seed = Track(
            id: "seed",
            title: "Ai Là Người Thương Em?",
            artists: [ArtistLink(name: "Quân A.P", browseId: nil)]
        )
        let sameArtist1 = Track(id: "q1", title: "Bông Hoa Đẹp Nhất", artists: [ArtistLink(name: "Quân A.P", browseId: nil)])
        let sameArtist2 = Track(id: "q2", title: "Lời Xin Lỗi Vụng Về", artists: [ArtistLink(name: "Quân A.P", browseId: nil)])
        let remixTrack = Track(id: "rmx1", title: "Ai Là Người Thương Em (Remix)", artists: [ArtistLink(name: "DJ Vinahouse", browseId: nil)])
        let coverTrack = Track(id: "cov1", title: "Bông Hoa Đẹp Nhất (Acoustic Cover)", artists: [ArtistLink(name: "Hương Ly", browseId: nil)])
        let otherBallad = Track(id: "b1", title: "Hơn Cả Yêu", artists: [ArtistLink(name: "Đức Phúc", browseId: nil)])

        let ranked = RecommendationEngine.rankSpotifyNextTracks(
            seed: seed,
            radioCandidates: [sameArtist1, sameArtist2, remixTrack, otherBallad],
            relatedCandidates: [coverTrack, otherBallad],
            limit: 10
        )

        let ids = Set(ranked.map(\.id))
        XCTAssertTrue(ids.contains("rmx1"), "Remixes must NOT be filtered out")
        XCTAssertTrue(ids.contains("cov1"), "Covers must NOT be filtered out")
        XCTAssertEqual(ranked.count, 5)
        // First upcoming track after seed should space away from Quân A.P
        XCTAssertNotEqual(ranked.first?.artists.first?.name, "Quân A.P")
    }
}
