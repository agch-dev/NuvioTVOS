import XCTest
@testable import NuvioTV

private extension NuvioStream {
    func withDescription(_ description: String) -> NuvioStream {
        NuvioStream(url: url, name: name, description: description, addonName: addonName)
    }
}

final class RecommendedStreamSortTests: XCTestCase {
    func testRecommendedSortPrioritizesResolutionThenDynamicRange() {
        let hd = NuvioStream(url: "https://example.test/hd", name: "1080p SDR", description: nil, addonName: "B")
        let ultraHD = NuvioStream(url: "https://example.test/uhd", name: "2160p SDR", description: nil, addonName: "A")
        let hdr = NuvioStream(url: "https://example.test/hdr", name: "2160p HDR", description: nil, addonName: "B")
        let sorted = StreamPickerListBuilder.sorted([hd, ultraHD, hdr], by: .recommended)
        XCTAssertEqual(sorted.map(\.id), [hdr.id, ultraHD.id, hd.id])
    }

    func testRecommendedSortKeepsInputOrderForEquivalentFacts() {
        let first = NuvioStream(url: "https://example.test/one", name: "1080p", description: nil, addonName: "A")
        let second = NuvioStream(url: "https://example.test/two", name: "1080p", description: nil, addonName: "B")
        let sorted = StreamPickerListBuilder.sorted([first, second], by: .recommended)
        XCTAssertEqual(sorted.map(\.id), [first.id, second.id])
    }

    func testAudioRankingUsesDeclaredMetadataOnly() {
        func stream(_ name: String) -> NuvioStream {
            NuvioStream(url: "https://example.test/movie", name: name, description: nil, addonName: "A")
        }
        XCTAssertGreaterThan(StreamPickerListBuilder.recommendedAudioRank(for: stream("1080p Atmos")),
                             StreamPickerListBuilder.recommendedAudioRank(for: stream("1080p DD+")))
        XCTAssertGreaterThan(StreamPickerListBuilder.recommendedAudioRank(for: stream("1080p DTS-HD MA 5.1")),
                             StreamPickerListBuilder.recommendedAudioRank(for: stream("1080p AAC")))
        XCTAssertEqual(StreamPickerListBuilder.recommendedAudioRank(for: stream("1080p")), 0)
    }

    func testBestPerResolutionKeepsLowerResolutionsAvailable() {
        let high = NuvioStream(url: "https://example.test/4k", name: "2160p", description: nil, addonName: "A")
        let standard = NuvioStream(url: "https://example.test/1080", name: "1080p", description: nil, addonName: "B")
        let low = NuvioStream(url: "https://example.test/480", name: "480p", description: nil, addonName: "B")
        let sorted = StreamPickerListBuilder.displayedStreams(
            streams: [low, standard, high], groups: [], selectedAddonId: nil,
            sortOption: .recommended, includeDebrid: false
        )
        let picks = StreamPickerListBuilder.recommendedByResolution(from: sorted)
        XCTAssertEqual(picks.map { $0.resolution }, [2160, 1080, 480])
        XCTAssertEqual(picks.map { $0.stream.id }, [high.id, standard.id, low.id])
    }

    func testEpisodeTargetRanksConfirmedBeforeUnknownAndDropsExplicitMismatchesAutomatically() {
        let target = StreamEpisodeTarget(season: 1, episode: 2)
        let wrongUHD = NuvioStream(url: "https://example.test/wrong", name: "Show S01E06 2160p", description: nil, addonName: "A")
        let unknown = NuvioStream(url: "https://example.test/unknown", name: "2160p WEB-DL", description: nil, addonName: "B")
        let confirmedHD = NuvioStream(url: "https://example.test/right", name: "Show S01E02 720p", description: nil, addonName: "C")
        let confirmedFHD = NuvioStream(url: "https://example.test/right2", name: "Show 1x02 1080p", description: nil, addonName: "D")

        let sorted = StreamPickerListBuilder.automaticStreams(
            streams: [wrongUHD, unknown, confirmedHD, confirmedFHD],
            sortOption: .recommended, includeDebrid: false, cachedOnly: false,
            preserveAddonStreams: false, episodeTarget: target
        )
        XCTAssertEqual(sorted.map(\.id), [confirmedFHD.id, confirmedHD.id, unknown.id])

        let manual = StreamPickerListBuilder.displayedStreams(
            streams: [wrongUHD, confirmedHD], groups: [], selectedAddonId: nil,
            sortOption: .recommended, includeDebrid: false,
            selectionMode: .manual, episodeTarget: target
        )
        XCTAssertEqual(manual.map(\.id), [confirmedHD.id, wrongUHD.id])

        let onlyWrong = StreamPickerListBuilder.automaticStreams(
            streams: [wrongUHD], sortOption: .recommended, includeDebrid: false,
            cachedOnly: false, preserveAddonStreams: false, episodeTarget: target
        )
        XCTAssertTrue(onlyWrong.isEmpty)
    }

    func testEpisodeTargetParsesBoundedLabelsAndRejectsAmbiguousEvidence() {
        let target = StreamEpisodeTarget(season: 1, episode: 2)
        func stream(_ name: String, description: String? = nil) -> NuvioStream {
            NuvioStream(url: "https://example.test/item", name: name, description: description, addonName: "A")
        }
        XCTAssertEqual(target.match(for: stream("Show S01E02 1080p")), .confirmed)
        XCTAssertEqual(target.match(for: stream("Show 1x02 1080p")), .confirmed)
        XCTAssertEqual(target.match(for: stream("Season 1 Episode 2")), .confirmed)
        XCTAssertEqual(target.match(for: stream("Show S01E020")), .mismatch, "Episode 20 must not match episode 2 by prefix")
        XCTAssertEqual(target.match(for: stream("Show S01E20 S01E02")), .unknown, "Adjacent labels must both be detected")
        XCTAssertEqual(target.match(for: stream("Show S01E02", description: "Show S01E03")), .unknown)
        XCTAssertEqual(target.match(for: stream("Show S01E01-E03")), .unknown)
        XCTAssertEqual(target.match(for: stream("Show 1x01-1x03")), .unknown)
        XCTAssertEqual(target.match(filename: "Show_S01E01-E03_1080p.mkv"), .unknown)
        XCTAssertEqual(target.match(filename: "Show_1x01-1x03_1080p.mkv"), .unknown)
        XCTAssertEqual(target.match(for: stream("Show Season 1 Pack S01E02")), .unknown)
        XCTAssertEqual(target.match(for: stream("2160p UHD")), .unknown, "Quality labels carry no episode evidence")
    }

    func testEpisodeTargetURLUsesRecognizablePathFilenameAndIgnoresQueries() {
        let target = StreamEpisodeTarget(season: 1, episode: 2)
        XCTAssertEqual(target.match(url: URL(string: "https://cdn.test/Show.S01E02.mkv?token=S01E06")!), .confirmed)
        XCTAssertEqual(target.match(url: URL(string: "https://cdn.test/opaque/ab1234567890abcdefabcdef?episode=S01E02")!), .unknown)
        XCTAssertEqual(target.match(url: URL(string: "https://cdn.test/Show.S01E06.mkv")!), .mismatch)
        XCTAssertEqual(target.match(url: URL(string: "https://cdn.test/watch/S01E06?token=abc")!), .unknown)
    }

    func testEpisodeTargetCanKeepAlternateNumberingUnknown() {
        let target = StreamEpisodeTarget(season: 1, episode: 2, allowsMismatch: false)
        let alternateNumbering = NuvioStream(
            url: "https://example.test/alternate", name: "Show S01E03 1080p",
            description: nil, addonName: "A"
        )
        XCTAssertEqual(target.match(for: alternateNumbering), .unknown)
        XCTAssertEqual(target.match(for: NuvioStream(
            url: nil, name: "Show S01E02", description: nil, addonName: "A"
        )), .confirmed)
        XCTAssertNotEqual(StreamEpisodeTarget(season: 1, episode: 2), target,
                          "Picker cache identity includes the mismatch policy")
    }

    func testLastPlayedPromotionPreservesOtherOrderAndRejectsDuplicateIDs() {
        let first = NuvioStream(url: "https://example.test/first", name: "1080p", description: nil, addonName: "A")
        let played = NuvioStream(url: "https://example.test/played", name: "2160p", description: nil, addonName: "B")
        let last = NuvioStream(url: "https://example.test/last", name: "720p", description: nil, addonName: "C")
        let ordered = [first, played, last]

        let promoted = StreamPickerListBuilder.promotingPlayableSource(played.id, in: ordered)
        XCTAssertEqual(promoted.map(\.id), [played.id, first.id, last.id])

        let duplicate = NuvioStream(url: "https://example.test/played", name: "Duplicate", description: nil, addonName: "D")
        let ambiguous = [first, played, duplicate, last]
        XCTAssertEqual(StreamPickerListBuilder.promotingPlayableSource(played.id, in: ambiguous), ambiguous)
        XCTAssertNil(StreamPickerListBuilder.uniquePlayableIndex(for: played.id, in: ambiguous))

        let unavailableDuplicate = NuvioStream(
            url: played.url, name: "Duplicate", description: nil, addonName: "D", notPlayable: true
        )
        XCTAssertEqual(
            StreamPickerListBuilder.promotingPlayableSource(played.id, in: [first, played, unavailableDuplicate]),
            [first, played, unavailableDuplicate]
        )
    }

    @MainActor
    func testPickerMatchesHistoryAcrossDuplicateSourceIDsWithoutCollapsingRows() {
        let first = NuvioStream(url: "https://example.test/played", name: "2160p", description: nil, addonName: "B")
        let duplicate = NuvioStream(url: first.url, name: "2160p", description: nil, addonName: "D")
        let unavailableDuplicate = NuvioStream(
            url: first.url, name: "Action", description: nil, addonName: "A", notPlayable: true
        )
        let pickerRows = [unavailableDuplicate, first, duplicate]
        let rowFocusIDs = StreamPickerListBuilder.rowFocusIDs(for: pickerRows)

        XCTAssertEqual(pickerRows.count, 3, "Different add-on rows and headers remain available")
        XCTAssertEqual(Set(rowFocusIDs).count, pickerRows.count)
        XCTAssertEqual(StreamPickerListBuilder.firstPlayableIndex(for: first.id, in: pickerRows), 1)
        XCTAssertEqual(
            StreamPickerListBuilder.uniquePlayableSourceIDs(in: pickerRows),
            [first.id],
            "History matching receives one deterministic candidate ID"
        )
        let promoted = StreamPickerListBuilder.promotingPlayableSource(at: 1, in: pickerRows)
        XCTAssertEqual(promoted, [first, unavailableDuplicate, duplicate])
        XCTAssertEqual(
            StreamPickerListBuilder.promotingRowFocusIDs(at: 1, in: rowFocusIDs).first,
            rowFocusIDs[1]
        )

        let enriched = NuvioStream(
            url: first.url, name: "2160p HDR", description: "New metadata", addonName: "B",
            addonLogoURL: "https://example.test/logo.png", isCached: true
        )
        XCTAssertEqual(
            StreamPickerListBuilder.rowFocusIDs(for: [enriched]).first,
            StreamPickerListBuilder.rowFocusIDs(for: [first]).first,
            "Progressive metadata must not change a source row's focus identity"
        )

        let sameAddonDuplicate = NuvioStream(
            url: first.url, name: "1080p", description: nil, addonName: "B"
        )
        let sourceOrder = [first, sameAddonDuplicate]
        let sourceOrderIDs = StreamPickerListBuilder.rowFocusIDs(for: sourceOrder)
        XCTAssertEqual(
            StreamPickerListBuilder.rowFocusIDs(
                for: [sameAddonDuplicate, first],
                inSourceOrder: sourceOrder
            ),
            [sourceOrderIDs[1], sourceOrderIDs[0]],
            "Sorting must preserve duplicate row identities assigned from source order"
        )

        let suiteName = "RecommendedStreamSortTests.\(UUID().uuidString)"
        let store = UserDefaults(suiteName: suiteName)!
        defer { store.removePersistentDomain(forName: suiteName) }
        LastManualSourceStore.remember(
            sourceID: first.id, profileID: "profile", metaID: "movie", type: "movie",
            season: nil, episode: nil, store: store
        )
        let match = LastManualSourceStore.lastPlayedMatch(
            in: StreamPickerListBuilder.uniquePlayableSourceIDs(in: pickerRows),
            profileID: "profile", metaID: "movie", type: "movie",
            season: nil, episode: nil, store: store
        )
        XCTAssertEqual(match?.sourceID, first.id)
    }

    func testPreferAV1SourcesAppliesOnlyWhenHardwareAV1DecodeIsSupported() {
        let fourthGen = AppleTVCapability(
            maxResolution: 2160,
            supportsHDR: true,
            supportsDolbyVision: true,
            supportsHEVCHardwareDecode: true,
            supportsAV1HardwareDecode: true
        )
        let thirdGen = AppleTVCapability(
            maxResolution: 2160,
            supportsHDR: true,
            supportsDolbyVision: true,
            supportsHEVCHardwareDecode: true,
            supportsAV1HardwareDecode: false
        )

        let hevcRemux4K = NuvioStream(
            url: "https://example.test/4k-hevc.mkv",
            name: "Movie 2160p BluRay REMUX HEVC DV | 48 GB",
            description: "x265 Dolby Vision",
            addonName: "Torrentio"
        )
        let av1WebDL4K = NuvioStream(
            url: "https://example.test/4k-av1.mkv",
            name: "Movie 2160p WEB-DL AV1 HDR | 8 GB",
            description: "AV1 10-bit",
            addonName: "Torrentio"
        )
        let av11080p = NuvioStream(
            url: "https://example.test/1080p-av1.mkv",
            name: "Movie 1080p WEB-DL AV1 | 3 GB",
            description: "AV1",
            addonName: "Torrentio"
        )

        // 4th gen with Prefer AV1 Sources ON: 4K AV1 beats 4K HEVC Remux, while 4K HEVC still beats 1080p AV1.
        let qualityOn4thGen = StreamPickerListBuilder.sorted(
            [av11080p, hevcRemux4K, av1WebDL4K],
            by: .quality,
            preferAV1Sources: true,
            capability: fourthGen
        )
        XCTAssertEqual(qualityOn4thGen.map(\.id), [av1WebDL4K.id, hevcRemux4K.id, av11080p.id])

        let recommendedOn4thGen = StreamPickerListBuilder.sorted(
            [av11080p, hevcRemux4K, av1WebDL4K],
            by: .recommended,
            preferAV1Sources: true,
            capability: fourthGen
        )
        XCTAssertEqual(recommendedOn4thGen.map(\.id), [av1WebDL4K.id, hevcRemux4K.id, av11080p.id])

        let autoOn4thGen = StreamPickerListBuilder.automaticStreams(
            streams: [hevcRemux4K, av1WebDL4K],
            sortOption: .quality,
            includeDebrid: false,
            cachedOnly: false,
            preserveAddonStreams: false,
            preferAV1Sources: true,
            capability: fourthGen
        )
        XCTAssertEqual(autoOn4thGen.first?.id, av1WebDL4K.id)

        let smartOn4thGen = SmartPlaybackSelector.bestStream(
            from: [hevcRemux4K, av1WebDL4K],
            qualityPreference: "Highest",
            subtitleLanguages: [],
            shouldMatchSubtitles: false,
            preferAV1Sources: true,
            capability: fourthGen
        )
        XCTAssertEqual(smartOn4thGen?.id, av1WebDL4K.id)

        // 4th gen with Prefer AV1 Sources OFF: higher-quality/larger HEVC Remux stays first.
        let qualityDisabledOn4thGen = StreamPickerListBuilder.sorted(
            [av1WebDL4K, hevcRemux4K],
            by: .quality,
            preferAV1Sources: false,
            capability: fourthGen
        )
        XCTAssertEqual(qualityDisabledOn4thGen.map(\.id), [hevcRemux4K.id, av1WebDL4K.id])

        // <4th gen even with synced Prefer AV1 Sources ON: HEVC stays preferred over AV1.
        let qualityOn3rdGen = StreamPickerListBuilder.sorted(
            [av1WebDL4K, hevcRemux4K],
            by: .quality,
            preferAV1Sources: true,
            capability: thirdGen
        )
        XCTAssertEqual(qualityOn3rdGen.map(\.id), [hevcRemux4K.id, av1WebDL4K.id])

        let smartOn3rdGen = SmartPlaybackSelector.bestStream(
            from: [av1WebDL4K, hevcRemux4K],
            qualityPreference: "Highest",
            subtitleLanguages: [],
            shouldMatchSubtitles: false,
            preferAV1Sources: true,
            capability: thirdGen
        )
        XCTAssertEqual(smartOn3rdGen?.id, hevcRemux4K.id)
    }

    // MARK: - Weighted score

    private func torrent(_ name: String, seeders: Int, id: String) -> NuvioStream {
        NuvioStream(url: "https://example.test/\(id)", name: name, description: "👤 \(seeders)", addonName: "Torrentio")
    }

    func testPreferredResolutionBeatsAHugeBarelySeeded4K() {
        let huge4K = torrent("Movie 2160p BluRay REMUX HEVC DV | 50 GB", seeders: 12, id: "4k")
        let balanced1080 = torrent("Movie 1080p WEB-DL x264 | 4 GB", seeders: 500, id: "1080")
        let context = RecommendedStreamScore.Context(resolutionPreference: .fullHD)
        let sorted = StreamPickerListBuilder.sorted([huge4K, balanced1080], by: .recommended, recommendedContext: context)
        XCTAssertEqual(sorted.map(\.id), [balanced1080.id, huge4K.id])
    }

    func testHighestStillPrefers4KWhenItIsWellSeededAndSensiblySized() {
        let good4K = torrent("Movie 2160p WEB-DL HEVC HDR | 14 GB", seeders: 300, id: "4k")
        let good1080 = torrent("Movie 1080p WEB-DL x264 | 4 GB", seeders: 500, id: "1080")
        let context = RecommendedStreamScore.Context(resolutionPreference: .highest)
        let sorted = StreamPickerListBuilder.sorted([good1080, good4K], by: .recommended, recommendedContext: context)
        XCTAssertEqual(sorted.map(\.id), [good4K.id, good1080.id])
    }

    func testSeedersAndSizeOutweighSmallQualityDifferencesAtTheSameResolution() {
        let bloated = torrent("Movie 1080p BluRay x264 Atmos | 22 GB", seeders: 9, id: "bloated")
        let healthy = torrent("Movie 1080p WEB-DL x264 DD+ | 3.5 GB", seeders: 900, id: "healthy")
        let context = RecommendedStreamScore.Context(resolutionPreference: .fullHD)
        let sorted = StreamPickerListBuilder.sorted([bloated, healthy], by: .recommended, recommendedContext: context)
        XCTAssertEqual(sorted.map(\.id), [healthy.id, bloated.id])
    }

    func testEpisodeSizeRangeIsSmallerThanAFilms() {
        let film = RecommendedStreamScore.sizePoints(bytes: 3 * 1_073_741_824, resolution: 1080, isEpisode: false)
        let episode = RecommendedStreamScore.sizePoints(bytes: 3 * 1_073_741_824, resolution: 1080, isEpisode: true)
        XCTAssertEqual(film, 0)
        XCTAssertLessThan(episode, 0)
    }

    func testOwnLibraryComesFirstUnderAllAddOns() {
        let plex = NuvioStream(url: "https://plex.example.test/file", name: "Plex · 4K WEB-DL", description: nil,
                               addonName: "Plex", videoSize: 14 * 1_073_741_824)
        let convert = NuvioStream(url: "https://plex.example.test/transcode", name: PlexStreamLabel.convertName,
                                  description: "1080p", addonName: "Plex")
        let addon4K = torrent("Movie 2160p WEB-DL HEVC HDR | 14 GB", seeders: 800, id: "4k")
        let groups = [
            AddonStreamGroup(addonId: "torrentio", displayName: "Torrentio", streams: [addon4K], isLoading: false),
            AddonStreamGroup(addonId: "local.plex", displayName: "Plex", streams: [plex, convert], isLoading: false),
        ]
        let suiteName = "RecommendedStreamSortTests.\(UUID().uuidString)"
        let store = UserDefaults(suiteName: suiteName)!
        defer { store.removePersistentDomain(forName: suiteName) }
        store.set(RecommendedResolutionPreference.highest.rawValue, forKey: SettingsKey.recommendedResolution)
        let context = StreamPickerListBuilder.recommendedContext(
            groups: groups, episodeTarget: nil, preferAV1Sources: nil, capability: .current, store: store
        )
        XCTAssertEqual(context.ownedLibraries, ["Plex"])
        let sorted = StreamPickerListBuilder.sorted([addon4K, plex, convert], by: .recommended, recommendedContext: context)
        XCTAssertEqual(sorted.first?.id, plex.id)
        XCTAssertEqual(sorted.last?.id, convert.id, "Convert on server is a fallback, not a library file")
        XCTAssertEqual(RecommendedStreamScore.availabilityPoints(plex), 10,
                       "A library file is a direct link: it has no seeders and is never judged by them")
        XCTAssertNil(StreamSpeedProbe.verdict(for: plex, resolution: 1080), "The slow-seeder veto never applies to it")
    }

    func testSeederPointsAreBoundedAndMonotonic() {
        XCTAssertEqual(RecommendedStreamScore.seederPoints(0), -15)
        XCTAssertEqual(RecommendedStreamScore.seederPoints(1_000_000), 15)
        XCTAssertLessThan(RecommendedStreamScore.seederPoints(10), RecommendedStreamScore.seederPoints(100))
    }

    // MARK: - Audio language and release defects

    func testAForeignOnlyDubLosesToALowerResolutionInAPreferredLanguage() {
        let italianDub = torrent("Movie 1080p WEB-DL x264 | 4 GB", seeders: 400, id: "ita")
            .withDescription("👤 400\n🇮🇹 ITA")
        let english720 = torrent("Movie 720p WEB-DL x264 | 1.5 GB", seeders: 400, id: "eng")
        let context = RecommendedStreamScore.Context(resolutionPreference: .fullHD, audioLanguages: ["English", "Spanish"])
        let sorted = StreamPickerListBuilder.sorted([italianDub, english720], by: .recommended, recommendedContext: context)
        XCTAssertEqual(sorted.map(\.id), [english720.id, italianDub.id])
    }

    func testAudioLanguagePointsAreAsymmetric() {
        func stream(_ description: String) -> NuvioStream {
            NuvioStream(url: "https://example.test/a", name: "Movie 1080p", description: description, addonName: "A")
        }
        let languages = ["English", "Spanish"]
        XCTAssertEqual(RecommendedStreamScore.audioLanguagePoints(stream("🇬🇧 English"), languages: languages), 8)
        XCTAssertEqual(RecommendedStreamScore.audioLanguagePoints(stream("Audio: Latino"), languages: languages), 6)
        XCTAssertEqual(RecommendedStreamScore.audioLanguagePoints(stream("MULTI"), languages: languages), 3)
        XCTAssertEqual(RecommendedStreamScore.audioLanguagePoints(stream("👤 50"), languages: languages), 0,
                       "Most English releases state no language")
        XCTAssertEqual(RecommendedStreamScore.audioLanguagePoints(stream("🇫🇷 FRE"), languages: languages), -80)
        XCTAssertEqual(RecommendedStreamScore.audioLanguagePoints(stream("🇫🇷 FRE"), languages: []), 0,
                       "Original / None weigh nothing")
    }

    func testTitleWordsAreNotTakenAsADeclaredLanguage() {
        let stream = NuvioStream(url: "https://example.test/job", name: "The.Italian.Job.2003.1080p.BluRay",
                                 description: nil, addonName: "A")
        XCTAssertTrue(ExternalAudioSourceRanker.declaredAudioLanguages(for: stream).isEmpty)
        XCTAssertGreaterThanOrEqual(RecommendedStreamScore.audioLanguagePoints(stream, languages: ["English"]), 0)
    }

    func testReleaseDefectsArePenalized() {
        func stream(_ name: String) -> NuvioStream {
            NuvioStream(url: "https://example.test/d", name: name, description: nil, addonName: "A")
        }
        XCTAssertEqual(RecommendedStreamScore.releaseDefectPoints(stream("Movie.2009.1080p.BluRay.x264")), 0)
        XCTAssertEqual(RecommendedStreamScore.releaseDefectPoints(stream("Movie.2009.1080p.3D.HSBS.BluRay")), -60)
        XCTAssertEqual(RecommendedStreamScore.releaseDefectPoints(stream("Movie 2160p AI Upscaled")), -30)
        XCTAssertEqual(RecommendedStreamScore.releaseDefectPoints(stream("Movie.2023.1080p.HC.WEBRip")), -20)
        XCTAssertEqual(RecommendedStreamScore.releaseDefectPoints(stream("Movie.2023.1080p.KORSUB.HDRip")), -20)
        XCTAssertEqual(RecommendedStreamScore.releaseDefectPoints(stream("Archie and the Archies 1080p")), 0,
                       "Lower-case hc inside words is not the HC tag")
    }

    func testAnUpscaled4KLosesToARealOneAtHighest() {
        let fake = torrent("Movie 2160p AI Upscaled WEB-DL | 10 GB", seeders: 300, id: "fake")
        let real = torrent("Movie 1080p WEB-DL | 4 GB", seeders: 300, id: "real")
        let context = RecommendedStreamScore.Context(resolutionPreference: .highest)
        let sorted = StreamPickerListBuilder.sorted([fake, real], by: .recommended, recommendedContext: context)
        XCTAssertEqual(sorted.map(\.id), [real.id, fake.id])
    }

    func testOwnLibraryEpisodeIsARecommendationCandidateThoughItsLabelNamesNoEpisode() {
        let target = StreamEpisodeTarget(season: 1, episode: 2)
        let plex = NuvioStream(url: "https://plex.example.test/ep", name: "Plex · 1080p", description: nil, addonName: "Plex")
        let confirmed = NuvioStream(url: "https://example.test/ep", name: "Show S01E02 1080p", description: nil, addonName: "Torrentio")
        let untagged = NuvioStream(url: "https://example.test/x", name: "1080p WEB-DL", description: nil, addonName: "Other")
        let candidates = StreamPickerListBuilder.recommendationCandidates(
            [plex, confirmed, untagged], episodeTarget: target, ownedLibraries: ["Plex"]
        )
        XCTAssertEqual(candidates.map(\.id), [plex.id, confirmed.id])
        XCTAssertEqual(
            StreamPickerListBuilder.recommendationCandidates([plex, untagged], episodeTarget: nil, ownedLibraries: []).count, 2
        )
    }

    func testAutomaticSelectionPicksTheOwnLibraryEpisodeWhenGivenItsGroups() {
        let target = StreamEpisodeTarget(season: 1, episode: 2)
        let plex = NuvioStream(url: "https://plex.example.test/ep", name: "Plex · 1080p", description: nil,
                               addonName: "Plex", videoSize: 2 * 1_073_741_824)
        let addon = torrent("Show S01E02 1080p WEB-DL x264 | 2 GB", seeders: 900, id: "ep")
        let groups = [
            AddonStreamGroup(addonId: "local.plex", displayName: "Plex", streams: [plex], isLoading: false),
            AddonStreamGroup(addonId: "torrentio", displayName: "Torrentio", streams: [addon], isLoading: false),
        ]
        let ranked = StreamPickerListBuilder.automaticStreams(
            streams: groups.flatMap(\.streams), groups: groups, sortOption: .recommended,
            includeDebrid: false, cachedOnly: false, preserveAddonStreams: false, episodeTarget: target
        )
        XCTAssertEqual(ranked.first?.id, plex.id)
    }

    func testAnOwnFileBelowThePreferredResolutionCompetesOnMerit() {
        let plex720 = NuvioStream(url: "https://plex.example.test/720", name: "Plex · 720p",
                                  description: "Audio: English (AAC Stereo)", addonName: "Plex",
                                  videoSize: 1_610_612_736)
        let healthy1080 = torrent("Movie 1080p WEB-DL x264 | 3 GB", seeders: 500, id: "healthy")
        let starved1080 = torrent("Movie 1080p WEB-DL x264 | 3 GB", seeders: 3, id: "starved")
        let context = RecommendedStreamScore.Context(
            resolutionPreference: .fullHD, ownedLibraries: ["Plex"], audioLanguages: ["English"]
        )
        XCTAssertEqual(
            StreamPickerListBuilder.sorted([plex720, healthy1080], by: .recommended, recommendedContext: context).first?.id,
            healthy1080.id, "A well-seeded source at the preferred resolution beats a lower-resolution own file"
        )
        XCTAssertEqual(
            StreamPickerListBuilder.sorted([plex720, starved1080], by: .recommended, recommendedContext: context).first?.id,
            plex720.id, "A barely seeded one does not"
        )
    }
}
