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

    func testAudioQualityAndCellularDataSaver() {
        XCTAssertEqual(
            SettingsStore.resolvedAudioQuality(preferred: .high, dataSaverEnabled: false, isCellular: true),
            .high
        )
        XCTAssertEqual(
            SettingsStore.resolvedAudioQuality(preferred: .high, dataSaverEnabled: true, isCellular: false),
            .high
        )
        XCTAssertEqual(
            SettingsStore.resolvedAudioQuality(preferred: .medium, dataSaverEnabled: true, isCellular: true),
            .low
        )
        XCTAssertEqual(
            SettingsStore.resolvedAudioQuality(preferred: .low, dataSaverEnabled: false, isCellular: false),
            .low
        )
    }

    func testSpotifyStyleUpNextKeepsRemixesAndCovers() {
        let seed = Track(id: "orig1", title: "Ai Là Người Thương Em?", artists: [ArtistLink(name: "Quân A.P", browseId: nil)])
        let radio = [
            Track(id: "r1", title: "Bông Hoa Đẹp Nhất", artists: [ArtistLink(name: "Quân A.P", browseId: nil)]),
            Track(id: "r2", title: "Anh Sai Đường", artists: [ArtistLink(name: "Quân A.P", browseId: nil)]),
            Track(id: "r3", title: "Một Đời", artists: [ArtistLink(name: "14 Casper", browseId: nil)])
        ]
        let related = [
            Track(id: "rmx1", title: "Ai Là Người Thương Em? (Remix)", artists: [ArtistLink(name: "DJ Mix", browseId: nil)]),
            Track(id: "cov1", title: "Ai Là Người Thương Em? (Acoustic Cover)", artists: [ArtistLink(name: "Cover Artist", browseId: nil)])
        ]

        let queue = RecommendationEngine.buildSpotifyStyleQueue(
            seed: seed,
            radioTracks: radio,
            relatedTracks: related,
            limit: 10
        )
        let ids = Set(queue.map(\.id))
        XCTAssertFalse(ids.contains("orig1"))
        XCTAssertTrue(ids.contains("rmx1"), "Remix must not be filtered out")
        XCTAssertTrue(ids.contains("cov1"), "Cover must not be filtered out")
        XCTAssertEqual(queue.count, 5)
    }

    func testContextAwareRecentItemsAndSavedPlaylistsToggle() {
        let track = Track(id: "t1", title: "Standalone Song")
        let playlist = SavedPlaylistRecord(
            id: "PL123",
            title: "V-Pop Hits",
            subtitle: "Playlist",
            thumbnailURL: nil,
            isAlbum: false,
            isAutoMix: false,
            tracks: [track]
        )

        var recents: [RecentPlayedItem] = []
        recents = ListeningHistoryStore.updatedRecentItems(recents, with: .playlist(playlist))
        recents = ListeningHistoryStore.updatedRecentItems(recents, with: .track(track))
        recents = ListeningHistoryStore.updatedRecentItems(recents, with: .playlist(playlist))
        XCTAssertEqual(recents.count, 2)
        if case let .playlist(top) = recents.first {
            XCTAssertEqual(top.id, "PL123")
        } else {
            XCTFail("Expected playlist at top of recents")
        }

        let (afterSave, savedNow) = SavedPlaylistsStore.toggled([], record: playlist)
        XCTAssertTrue(savedNow)
        XCTAssertEqual(afterSave.count, 1)
        let (afterUnsave, savedAfter) = SavedPlaylistsStore.toggled(afterSave, record: playlist)
        XCTAssertFalse(savedAfter)
        XCTAssertTrue(afterUnsave.isEmpty)
    }

    func testBetterLyricsSSEAndUnisonParsing() {
        let sse = """
        event: provider
        data: {"provider":"lrclib","results":{"synced":"[00:05.00]Line one\\n[00:10.00]Line two"}}

        event: done
        data: [DONE]
        """
        let sseParsed = LyricsService.parseBetterLyricsSSE(sse)
        XCTAssertEqual(sseParsed?.providerName, "LRCLib")
        XCTAssertEqual(sseParsed?.syncKind, .line)
        XCTAssertEqual(sseParsed?.lines.count, 2)

        let unisonPayload: [String: Any] = [
            "format": "lrc",
            "lyrics": "[00:02.00]Xin chào\n[00:06.00]Thế giới"
        ]
        let unisonParsed = LyricsService.parseUnisonData(unisonPayload)
        XCTAssertEqual(unisonParsed?.providerName, "Unison")
        XCTAssertEqual(unisonParsed?.syncKind, .line)
        XCTAssertEqual(unisonParsed?.lines.count, 2)
    }

    func testParseTrackCreditsFromNextExtractsArtistsAlbumAndYear() {
        let fallback = Track(id: "vid123", title: "Ai Là Người Thương Em?")
        let sampleNext: [String: Any] = [
            "contents": [
                "singleColumnMusicWatchNextResultsRenderer": [
                    "tabbedRenderer": [
                        "watchNextTabbedResultsRenderer": [
                            "tabs": [
                                [
                                    "tabRenderer": [
                                        "content": [
                                            "musicQueueRenderer": [
                                                "content": [
                                                    "playlistPanelRenderer": [
                                                        "contents": [
                                                            [
                                                                "playlistPanelVideoRenderer": [
                                                                    "videoId": "vid123",
                                                                    "longBylineText": [
                                                                        "runs": [
                                                                            [
                                                                                "text": "Quân A.P",
                                                                                "navigationEndpoint": [
                                                                                    "browseEndpoint": [
                                                                                        "browseId": "UCquanap",
                                                                                        "browseEndpointContextSupportedConfigs": [
                                                                                            "browseEndpointContextMusicConfig": [
                                                                                                "pageType": "MUSIC_PAGE_TYPE_ARTIST"
                                                                                            ]
                                                                                        ]
                                                                                    ]
                                                                                ]
                                                                            ],
                                                                            ["text": " • "],
                                                                            [
                                                                                "text": "Ai Là Người Thương Em (Single)",
                                                                                "navigationEndpoint": [
                                                                                    "browseEndpoint": [
                                                                                        "browseId": "MPREb_album1",
                                                                                        "browseEndpointContextSupportedConfigs": [
                                                                                            "browseEndpointContextMusicConfig": [
                                                                                                "pageType": "MUSIC_PAGE_TYPE_ALBUM"
                                                                                            ]
                                                                                        ]
                                                                                    ]
                                                                                ]
                                                                            ],
                                                                            ["text": " • "],
                                                                            ["text": "2019"]
                                                                        ]
                                                                    ]
                                                                ]
                                                            ]
                                                        ]
                                                    ]
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]

        let credits = InnerTubeClient.parseTrackCreditsFromNext(sampleNext, fallbackTrack: fallback)
        XCTAssertEqual(credits.artists.count, 1)
        XCTAssertEqual(credits.artists.first?.name, "Quân A.P")
        XCTAssertEqual(credits.artists.first?.browseId, "UCquanap")
        XCTAssertEqual(credits.album?.id, "MPREb_album1")
        XCTAssertEqual(credits.album?.title, "Ai Là Người Thương Em (Single)")
        XCTAssertEqual(credits.yearOrMeta, "2019")
    }

    func testPrioritizeSongPlaylistsOverVideoCharts() {
        let videoCard = MediaCard(
            id: "v1",
            title: "20 video thịnh hành tại Việt Nam",
            subtitle: "Bảng xếp hạng video",
            thumbnailURL: nil,
            isRound: false,
            target: .playlist(id: "PLvideo")
        )
        let songCard = MediaCard(
            id: "s1",
            title: "Top 100 bài hát thịnh hành Việt Nam",
            subtitle: "Bảng xếp hạng bài hát",
            thumbnailURL: nil,
            isRound: false,
            target: .playlist(id: "PLsong")
        )
        let ordered = InnerTubeClient.prioritizeSongPlaylistsOverVideos([videoCard, songCard])
        XCTAssertEqual(ordered.first?.id, "s1")
        XCTAssertEqual(ordered.last?.id, "v1")
    }

    func testInfiniteGenreAwareNextBatchMatchesPreviousGenreAndNeverStalls() {
        let ballad1 = Track(id: "b1", title: "Anh Sai Đường, Em Nhầm Hướng", artists: [ArtistLink(name: "Quân A.P", browseId: nil)])
        let ballad2 = Track(id: "b2", title: "Lời Hứa Năm 18", artists: [ArtistLink(name: "Hà Nhi", browseId: nil)])
        let genres = RecommendationEngine.dominantGenres(for: [ballad1, ballad2], limit: 2)
        XCTAssertTrue(genres.contains(.ballad))

        let rockTrack = Track(id: "rk1", title: "Rock Anthem", artists: [ArtistLink(name: "Rock Band", browseId: nil)])
        let balladNext = Track(id: "b3", title: "Một Đời Buồn Lãng Mạn", artists: [ArtistLink(name: "Khắc Việt", browseId: nil)])
        let remixCover = Track(id: "rmx1", title: "Anh Sai Đường (Remix Cover)", artists: [ArtistLink(name: "DJ Mix", browseId: nil)])

        let batch = RecommendationEngine.buildInfiniteNextBatch(
            seed: ballad2,
            dominantGenres: genres,
            radioTracks: [ballad1],
            relatedTracks: [remixCover],
            genreTracks: [rockTrack, balladNext],
            existingQueueIds: ["b1", "b2"],
            recentTrackIds: ["b1"],
            limit: 10
        )
        XCTAssertFalse(batch.isEmpty)
        XCTAssertEqual(batch.first?.id, "b3", "Genre-matched ballad should be prioritized first")
        XCTAssertTrue(batch.contains { $0.id == "rmx1" }, "Remix/cover should remain included")

        // Fallback test: even when every candidate was already in queue, infinite batch still returns non-empty continuation
        let fallbackBatch = RecommendationEngine.buildInfiniteNextBatch(
            seed: ballad2,
            dominantGenres: genres,
            radioTracks: [balladNext],
            relatedTracks: [],
            genreTracks: [],
            existingQueueIds: ["b1", "b2", "b3"],
            recentTrackIds: ["b1", "b2", "b3"],
            limit: 5
        )
        XCTAssertFalse(fallbackBatch.isEmpty, "Infinite autoplay must never stall")
    }

    func testMusixmatchRichSyncSubtitlePriorityAndLRCOffset() {
        // 1. Musixmatch RichSync word-level parsing
        let richBody = """
        [{"ts":1.0,"te":3.5,"x":"Ai là người","l":[{"c":"Ai","o":0.0},{"c":" ","o":0.4},{"c":"là","o":0.5},{"c":" ","o":1.0},{"c":"người","o":1.1}]}]
        """
        let mxmMacro: [String: Any] = [
            "message": [
                "body": [
                    "macro_calls": [
                        "track.richsync.get": [
                            "message": [
                                "body": [
                                    "richsync": ["richsync_body": richBody]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let mxmParsed = LyricsService.parseMusixmatchMacro(mxmMacro, targetDurationSeconds: 240)
        XCTAssertEqual(mxmParsed?.providerName, "Musixmatch")
        XCTAssertEqual(mxmParsed?.syncKind, .word)
        XCTAssertEqual(mxmParsed?.lines.first?.words.count, 3)

        // 2. Priority check: Musixmatch synced beats other providers
        let lrclibLine = LyricsResult(providerName: "LRCLib", syncKind: .line, lines: [LyricLine(startMs: 1000, durationMs: 2000, text: "Test")])
        let mxmLine = LyricsResult(providerName: "Musixmatch", syncKind: .line, lines: [LyricLine(startMs: 1000, durationMs: 2000, text: "Test")])
        XCTAssertGreaterThan(LyricsService.priorityScore(mxmLine), LyricsService.priorityScore(lrclibLine))

        // 3. LRC [offset:] metadata tag shifts timestamps properly
        let lrcWithOffset = """
        [offset:500]
        [00:02.00]Câu đầu tiên
        [00:05.00]Câu thứ hai
        """
        let offsetParsed = LyricsService.parseLRC(lrcWithOffset, providerName: "LRCLib")
        XCTAssertEqual(offsetParsed?.lines.first?.startMs, 1500)
        XCTAssertEqual(offsetParsed?.lines.last?.startMs, 4500)

        // 4. LRCLib rejects wildly mismatched MV duration (>12s off) when studio version exists
        let hits: [[String: Any]] = [
            ["trackName": "Ai Là Người Thương Em", "artistName": "Quân A.P", "duration": 310.0, "syncedLyrics": "[00:30.00]MV version"],
            ["trackName": "Ai La Nguoi Thuong Em", "artistName": "Quan A.P", "duration": 275.0, "syncedLyrics": "[00:02.00]Studio version"]
        ]
        let picked = LyricsService.pickBestLRCLibHit(
            from: hits,
            expectedTitle: "Ai Là Người Thương Em?",
            expectedArtist: "Quân A.P",
            targetDuration: 274.0
        )
        XCTAssertEqual(picked?.lines.first?.text, "Studio version")
    }

    func testExtractArtistSongsEndpoint() {
        let sampleArtist: [String: Any] = [
            "contents": [
                "singleColumnBrowseResultsRenderer": [
                    "tabs": [
                        [
                            "tabRenderer": [
                                "content": [
                                    "sectionListRenderer": [
                                        "contents": [
                                            [
                                                "musicShelfRenderer": [
                                                    "bottomEndpoint": [
                                                        "browseEndpoint": [
                                                            "browseId": "VLOLAK5uy_top50",
                                                            "params": "ggMCCAI%3D"
                                                        ]
                                                    ]
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let endpoint = InnerTubeClient.extractArtistSongsEndpoint(from: sampleArtist)
        XCTAssertEqual(endpoint?.browseId, "VLOLAK5uy_top50")
        XCTAssertEqual(endpoint?.params, "ggMCCAI%3D")
    }

    func testQueuePrioritizeRemoveAndUndoRestore() {
        let t0 = Track(id: "q0", title: "Zero")
        let t1 = Track(id: "q1", title: "One")
        let t2 = Track(id: "q2", title: "Two")
        let t3 = Track(id: "q3", title: "Three")
        let initial = [t0, t1, t2, t3]

        // 1. Prioritize t3 (index 3) next after current t1 (index 1) -> [t0, t1, t3, t2]
        let prioritized = AudioPlayerManager.queueAfterPrioritizingNext(queue: initial, currentIndex: 1, targetIndex: 3)
        XCTAssertEqual(prioritized?.queue.map(\.id), ["q0", "q1", "q3", "q2"])
        XCTAssertEqual(prioritized?.currentIndex, 1)

        // 2. Prioritize earlier track t0 (index 0) next after current t2 (index 2) -> [t1, t2, t0, t3], currentIndex = 1
        let prioritizedBefore = AudioPlayerManager.queueAfterPrioritizingNext(queue: initial, currentIndex: 2, targetIndex: 0)
        XCTAssertEqual(prioritizedBefore?.queue.map(\.id), ["q1", "q2", "q0", "q3"])
        XCTAssertEqual(prioritizedBefore?.currentIndex, 1)

        // 3. Cannot remove actively playing track
        XCTAssertNil(AudioPlayerManager.queueAfterRemoving(queue: initial, currentIndex: 1, removeIndex: 1))

        // 4. Remove track before current -> currentIndex shifts left, then Undo restores exact order & currentIndex
        let removed = AudioPlayerManager.queueAfterRemoving(queue: initial, currentIndex: 2, removeIndex: 0)
        XCTAssertEqual(removed?.queue.map(\.id), ["q1", "q2", "q3"])
        XCTAssertEqual(removed?.currentIndex, 1)
        XCTAssertEqual(removed?.removed.id, "q0")

        let restored = AudioPlayerManager.queueAfterRestoring(
            queue: removed!.queue,
            currentIndex: removed!.currentIndex,
            track: removed!.removed,
            originalIndex: 0
        )
        XCTAssertEqual(restored.queue.map(\.id), ["q0", "q1", "q2", "q3"])
        XCTAssertEqual(restored.currentIndex, 2)

        // 5. Drag-reorder moves item cleanly while keeping currentIndex pinned to the playing song
        let movedDown = AudioPlayerManager.queueAfterMoving(queue: initial, currentIndex: 2, from: 0, to: 3)
        XCTAssertEqual(movedDown?.queue.map(\.id), ["q1", "q2", "q3", "q0"])
        XCTAssertEqual(movedDown?.currentIndex, 1) // q2 is now at index 1

        let movedUp = AudioPlayerManager.queueAfterMoving(queue: initial, currentIndex: 1, from: 3, to: 0)
        XCTAssertEqual(movedUp?.queue.map(\.id), ["q3", "q0", "q1", "q2"])
        XCTAssertEqual(movedUp?.currentIndex, 2) // q1 is now at index 2

        let movedActive = AudioPlayerManager.queueAfterMoving(queue: initial, currentIndex: 1, from: 1, to: 3)
        XCTAssertEqual(movedActive?.queue.map(\.id), ["q0", "q2", "q3", "q1"])
        XCTAssertEqual(movedActive?.currentIndex, 3) // q1 moved to index 3
    }

    func testStartupProgressComputation() {
        XCTAssertEqual(AppStartupManager.computeProgress(completed: [], isSignedIn: true), 0.0, accuracy: 0.001)
        XCTAssertEqual(AppStartupManager.computeProgress(completed: [.localState], isSignedIn: true), 0.16, accuracy: 0.001)

        let signedOutDone: Set<AppStartupManager.StartupMilestone> = [
            .localState, .recommendations, .homeFeed, .trending
        ]
        XCTAssertEqual(AppStartupManager.computeProgress(completed: signedOutDone, isSignedIn: false), 1.0, accuracy: 0.001)
        XCTAssertLessThan(AppStartupManager.computeProgress(completed: signedOutDone, isSignedIn: true), 1.0)

        let allDone = Set(AppStartupManager.StartupMilestone.allCases)
        XCTAssertEqual(AppStartupManager.computeProgress(completed: allDone, isSignedIn: true), 1.0, accuracy: 0.001)
    }

    func testSpotifyPKCEAndTrackAlbumSearchParsers() {
        // 1. RFC 7636 PKCE base64url challenge deterministic check
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let challenge = SpotifyAuthManager.codeChallenge(for: verifier)
        XCTAssertEqual(challenge, "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")

        let authURL = SpotifyAuthManager.buildAuthorizeURL(
            clientId: "1234567890abcdef1234567890abcdef",
            codeChallenge: challenge,
            state: "xyz"
        )
        XCTAssertNotNil(authURL)
        let queryItems = URLComponents(url: authURL!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(queryItems.first(where: { $0.name == "redirect_uri" })?.value, "vybe://callback")
        XCTAssertEqual(queryItems.first(where: { $0.name == "code_challenge_method" })?.value, "S256")

        // 2. Spotify track & album & search JSON parsing
        let searchPayload: [String: Any] = [
            "tracks": [
                "items": [
                    [
                        "id": "4cOdK2wGLETKBW3PvgPWqT",
                        "name": "Ai Là Người Thương Em",
                        "duration_ms": 274000,
                        "explicit": false,
                        "artists": [["id": "art01", "name": "Quân A.P"]],
                        "album": [
                            "id": "alb01",
                            "name": "Ai Là Người Thương Em (Single)",
                            "images": [["url": "https://i.scdn.co/image/cover640", "width": 640]]
                        ]
                    ]
                ]
            ],
            "albums": [
                "items": [
                    [
                        "id": "alb01",
                        "name": "Ai Là Người Thương Em (Single)",
                        "release_date": "2019-05-01",
                        "artists": [["id": "art01", "name": "Quân A.P"]],
                        "images": [["url": "https://i.scdn.co/image/cover640"]]
                    ]
                ]
            ],
            "artists": [
                "items": [
                    [
                        "id": "art01",
                        "name": "Quân A.P",
                        "followers": ["total": 1_500_000],
                        "images": [["url": "https://i.scdn.co/image/artist640"]]
                    ]
                ]
            ],
            "playlists": ["items": []]
        ]
        let parsed = SpotifyClient.parseSearchResults(searchPayload)
        XCTAssertEqual(parsed.songs.first?.id, "sp:4cOdK2wGLETKBW3PvgPWqT")
        XCTAssertEqual(parsed.songs.first?.durationSeconds, 274)
        XCTAssertEqual(parsed.songs.first?.albumId, "sp:alb01")
        XCTAssertEqual(parsed.albums.first?.target, .album(id: "sp:alb01"))
        XCTAssertEqual(parsed.artists.first?.target, .artist(id: "sp:art01"))

        // 3. Spotube audio stream matcher picks exact studio duration over remix/MV mismatch
        let spotifyTrack = parsed.songs.first!
        let wrongRemix = Track(
            id: "yt_remix",
            title: "Ai Là Người Thương Em (Vinahouse Remix)",
            artists: [ArtistLink(name: "DJ Mix", browseId: nil)],
            durationSeconds: 340
        )
        let exactStudio = Track(
            id: "yt_studio",
            title: "Ai La Nguoi Thuong Em",
            artists: [ArtistLink(name: "Quan A.P", browseId: nil)],
            durationSeconds: 275
        )
        let matched = SpotifyClient.pickBestYouTubeMatch(for: spotifyTrack, candidates: [wrongRemix, exactStudio])
        XCTAssertEqual(matched?.id, "yt_studio")
    }
}
