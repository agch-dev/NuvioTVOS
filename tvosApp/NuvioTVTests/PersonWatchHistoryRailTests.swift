import XCTest
@testable import NuvioTV

final class PersonWatchHistoryRailTests: XCTestCase {
    private let detail = ScenePersonDetail(
        id: 1,
        name: "Peter Krause",
        movies: [
            ScenePersonMediaCredit(tmdbId: 100, title: "Unwatched Movie", mediaType: "movie", releaseYear: "2015"),
            ScenePersonMediaCredit(tmdbId: 200, title: "Watched Movie", mediaType: "movie", character: "Cobb", releaseYear: "2010")
        ],
        series: [
            ScenePersonMediaCredit(tmdbId: 300, title: "9-1-1", mediaType: "tv", character: "Bobby Nash", releaseYear: "2018"),
            // Same TMDB number as a watched movie: types must not be confused.
            ScenePersonMediaCredit(tmdbId: 200, title: "Unwatched Series", mediaType: "tv", releaseYear: "2001")
        ]
    )

    private func date(_ day: Int) -> Date {
        Date(timeIntervalSince1970: TimeInterval(day) * 86_400)
    }

    func testMixesWatchedMoviesAndSeriesNewestFirst() throws {
        let series = NuvioMeta(id: "tt7235466", name: "9-1-1", imdbId: "tt7235466", tmdbId: 300, type: "series")
        let movie = NuvioMeta(id: "tt1375666", name: "Watched Movie", imdbId: "tt1375666", tmdbId: 200, type: "movie")
        let watched = [
            WatchedStoreItem(meta: movie, watchedAt: date(5)),
            WatchedStoreItem(meta: series, watchedAt: date(9), season: 1, episode: 1),
            WatchedStoreItem(meta: series, watchedAt: date(10), season: 1, episode: 2),
            // A second play of the same episode counts once.
            WatchedStoreItem(meta: series, watchedAt: date(3), season: 1, episode: 2)
        ]

        let rail = try XCTUnwrap(PersonWatchHistoryRail.make(from: detail, watchedItems: watched))

        XCTAssertEqual(rail.id, PersonWatchHistoryRail.railID)
        XCTAssertEqual(rail.items.map(\.name), ["9-1-1", "Watched Movie"])
        XCTAssertEqual(rail.items.map(\.type), ["series", "movie"])
        XCTAssertEqual(rail.items[0].caption, "Bobby Nash  ·  2 ep.")
        XCTAssertEqual(rail.items[1].caption, "Cobb  ·  2010")
    }

    func testHistoryCardsKeepTheTitleIdButFocusSeparately() throws {
        let movie = NuvioMeta(id: "tmdb:200", name: "Watched Movie", tmdbId: 200, type: "movie")
        let rail = try XCTUnwrap(
            PersonWatchHistoryRail.make(from: detail, watchedItems: [WatchedStoreItem(meta: movie, watchedAt: date(1))])
        )

        let card = try XCTUnwrap(rail.items.first)
        XCTAssertEqual(card.id, "tmdb:200", "selecting the card opens the same title as the Movies rail")
        XCTAssertNotEqual(card.focusID, card.id, "the Movies rail shows the same title with focus keyed by its id")
    }

    func testMatchesTmdbIdFromTheMetaIdWhenTheFieldIsMissing() throws {
        let movie = NuvioMeta(id: "tmdb:200", name: "Watched Movie", type: "movie")
        let rail = PersonWatchHistoryRail.make(from: detail, watchedItems: [WatchedStoreItem(meta: movie, watchedAt: date(1))])
        XCTAssertEqual(rail?.items.map(\.name), ["Watched Movie"])
    }

    // MARK: - Episodes the person is in

    private let guest = ScenePersonDetail(
        id: 2,
        name: "Guest Star",
        series: [
            ScenePersonMediaCredit(tmdbId: 1416, title: "Grey's Anatomy", mediaType: "tv", character: "Nurse", episodeCount: 1, creditIDs: ["c1"])
        ]
    )

    private func watchedEpisodes(_ count: Int) -> [WatchedStoreItem] {
        let series = NuvioMeta(id: "tt0413573", name: "Grey's Anatomy", imdbId: "tt0413573", tmdbId: 1416, type: "series")
        return (1...count).map { index in
            WatchedStoreItem(meta: series, watchedAt: date(index), season: 1 + (index - 1) / 20, episode: 1 + (index - 1) % 20)
        }
    }

    func testCountsOnlyTheWatchedEpisodesThePersonIsIn() throws {
        let rail = try XCTUnwrap(PersonWatchHistoryRail.make(
            from: guest,
            watchedItems: watchedEpisodes(300),
            appearances: [1416: ScenePersonEpisodeAppearances(episodes: ["2:5"])]
        ))
        XCTAssertEqual(rail.items.first?.caption, "Nurse  ·  1 ep.")
    }

    func testDropsASeriesWhenNoneOfThePersonsEpisodesWereWatched() {
        let rail = PersonWatchHistoryRail.make(
            from: guest,
            watchedItems: watchedEpisodes(10),
            appearances: [1416: ScenePersonEpisodeAppearances(episodes: ["9:1"])]
        )
        XCTAssertNil(rail)
    }

    func testCountsARegularsSeasonsCappedAtTheirEpisodes() throws {
        let regular = ScenePersonDetail(
            id: 3,
            name: "Regular",
            series: [ScenePersonMediaCredit(tmdbId: 1416, title: "Grey's Anatomy", mediaType: "tv", episodeCount: 25, creditIDs: ["c2"])]
        )
        // 60 watched: seasons 1–3. The person is a regular in seasons 2 and 3 (40 watched), credited in 25.
        let rail = try XCTUnwrap(PersonWatchHistoryRail.make(
            from: regular,
            watchedItems: watchedEpisodes(60),
            appearances: [1416: ScenePersonEpisodeAppearances(seasons: [2, 3])]
        ))
        XCTAssertEqual(rail.items.first?.caption, "25 ep.")
    }

    func testCountsRecurringEpisodesAndRegularSeasonsTogether() throws {
        // Like Felicity Smoak in Arrow: recurring in season 1, a regular in 2–4, a guest in 5.
        let detail = ScenePersonDetail(
            id: 4,
            name: "Emily Bett Rickards",
            series: [ScenePersonMediaCredit(tmdbId: 1416, title: "Arrow", mediaType: "tv", character: "Felicity Smoak", episodeCount: 70, creditIDs: ["c3"])]
        )
        // 100 watched: seasons 1–5 in full.
        let rail = try XCTUnwrap(PersonWatchHistoryRail.make(
            from: detail,
            watchedItems: watchedEpisodes(100),
            appearances: [1416: ScenePersonEpisodeAppearances(
                episodes: ["1:3", "1:7", "5:2", "0:1"],
                seasons: [0, 1, 2, 3, 4, 5]
            )]
        ))
        // Seasons 2–4 (60) and the three credited episodes watched; the special wasn't.
        XCTAssertEqual(rail.items.first?.caption, "Felicity Smoak  ·  63 ep.")
    }

    func testWithoutAppearancesTheCountIsCappedAtTheCreditedEpisodes() throws {
        let rail = try XCTUnwrap(PersonWatchHistoryRail.make(from: guest, watchedItems: watchedEpisodes(300)))
        XCTAssertEqual(rail.items.first?.caption, "Nurse  ·  1 ep.")
    }

    func testMergingRolesAddsEpisodesAndCredits() {
        let first = ScenePersonMediaCredit(tmdbId: 1, title: "Show", mediaType: "tv", character: "A", episodeCount: 2, creditIDs: ["a"])
        let second = ScenePersonMediaCredit(tmdbId: 1, title: "Show", mediaType: "tv", character: "B", episodeCount: 3, creditIDs: ["b"])
        let merged = first.addingRole(of: second)
        XCTAssertEqual(merged.episodeCount, 5)
        XCTAssertEqual(merged.creditIDs, ["a", "b"])
        XCTAssertEqual(merged.character, "A")
    }

    func testNoRailWithoutWatchedCredits() {
        let other = NuvioMeta(id: "tt0000001", name: "Other", imdbId: "tt0000001", tmdbId: 999, type: "movie")
        XCTAssertNil(PersonWatchHistoryRail.make(from: detail, watchedItems: []))
        XCTAssertNil(PersonWatchHistoryRail.make(from: detail, watchedItems: [WatchedStoreItem(meta: other, watchedAt: date(1))]))
    }

    // MARK: - Titles known only by IMDb ID

    private let munroe = ScenePersonDetail(
        id: 168610,
        name: "Kathleen Munroe",
        series: [
            ScenePersonMediaCredit(tmdbId: 80748, title: "FBI", mediaType: "tv", character: "Rina Trenholm", episodeCount: 8),
            ScenePersonMediaCredit(tmdbId: 71790, title: "S.W.A.T.", mediaType: "tv", character: "Alicia Baldwin", episodeCount: 1)
        ]
    )

    func testResolvesSeriesKnownOnlyByImdbIdThatThePersonIsIn() async throws {
        // Marked from Cinemeta's pages: IMDb IDs only.
        let fbi = NuvioMeta(id: "tt7491982", name: "FBI", type: "series")
        let swat = NuvioMeta(id: "tt6111130", name: "SWAT", type: "series")
        let other = NuvioMeta(id: "tt0000002", name: "Something Else", type: "series")
        let watched = [
            WatchedStoreItem(meta: fbi, watchedAt: date(5), season: 3, episode: 2),
            WatchedStoreItem(meta: swat, watchedAt: date(9), season: 3, episode: 18),
            WatchedStoreItem(meta: other, watchedAt: date(1), season: 1, episode: 1)
        ]
        let asked = AskedIDs()

        let resolved = await PersonWatchHistoryRail.resolvingTmdbIds(watched, for: munroe) { meta in
            await asked.add(meta.id)
            switch meta.id {
            case "tt7491982": return (80748, "tv")
            case "tt6111130": return (71790, "tv")
            default: return nil
            }
        }

        let askedIDs = await asked.ids
        XCTAssertEqual(askedIDs, ["tt7491982", "tt6111130"], "only titles named like a credit are looked up")
        let rail = try XCTUnwrap(PersonWatchHistoryRail.make(from: munroe, watchedItems: resolved))
        XCTAssertEqual(rail.items.map(\.name), ["S.W.A.T.", "FBI"])
    }

    func testTakesTheTmdbIdFromAnotherMarkOfTheSameTitle() async throws {
        let fromTrakt = NuvioMeta(id: "tt7491982", name: "FBI", imdbId: "tt7491982", tmdbId: 80748, type: "series")
        let fromAddon = NuvioMeta(id: "tt7491982", name: "FBI", type: "series")
        let watched = [
            WatchedStoreItem(meta: fromTrakt, watchedAt: date(1), season: 1, episode: 1),
            WatchedStoreItem(meta: fromAddon, watchedAt: date(2), season: 3, episode: 2)
        ]

        let resolved = await PersonWatchHistoryRail.resolvingTmdbIds(watched, for: munroe) { _ in
            XCTFail("no lookup needed")
            return nil
        }

        XCTAssertEqual(PersonWatchHistoryRail.watchedEpisodeKeys(seriesTmdbId: 80748, in: resolved), ["1:1", "3:2"])
    }

    func testIgnoresALookupOfTheWrongType() async {
        let movie = NuvioMeta(id: "tt9999999", name: "FBI", type: "movie")
        let resolved = await PersonWatchHistoryRail.resolvingTmdbIds(
            [WatchedStoreItem(meta: movie, watchedAt: date(1))],
            for: munroe
        ) { _ in (80748, "tv") }
        XCTAssertNil(PersonWatchHistoryRail.make(from: munroe, watchedItems: resolved))
    }
}

private actor AskedIDs {
    private(set) var ids: Set<String> = []
    func add(_ id: String) { ids.insert(id) }
}
