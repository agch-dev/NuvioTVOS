import XCTest
@testable import NuvioTV

final class PersonCompletionTests: XCTestCase {
    private let today = Date(timeIntervalSince1970: 1_765_000_000) // 2025-12-06

    private func movie(_ id: Int, _ title: String, character: String? = "Someone", date: String? = "2015-01-01", genres: [Int] = [18], order: Int? = nil) -> ScenePersonMediaCredit {
        ScenePersonMediaCredit(tmdbId: id, title: title, mediaType: "movie", character: character, genreIds: genres, releaseDate: date, castOrder: order)
    }

    private func series(_ id: Int, _ title: String, episodes: Int, character: String? = "Someone", date: String? = "2012-10-10", genres: [Int] = [18]) -> ScenePersonMediaCredit {
        ScenePersonMediaCredit(tmdbId: id, title: title, mediaType: "tv", character: character, episodeCount: episodes, genreIds: genres, releaseDate: date)
    }

    private func watchedMovie(_ id: Int) -> WatchedStoreItem {
        WatchedStoreItem(meta: NuvioMeta(id: "tmdb:\(id)", name: "", tmdbId: id, type: "movie"), watchedAt: today)
    }

    private func watchedEpisode(_ id: Int, _ season: Int, _ episode: Int) -> WatchedStoreItem {
        WatchedStoreItem(meta: NuvioMeta(id: "tmdb:\(id)", name: "", tmdbId: id, type: "series"), watchedAt: today, season: season, episode: episode)
    }

    func testLeavesOutTalkRealityNewsSelfAndUnreleased() throws {
        let detail = ScenePersonDetail(
            id: 1,
            name: "Emily Bett Rickards",
            movies: [
                movie(1, "Brooklyn"),
                movie(2, "Upcoming", date: "2027-05-01"),
                movie(3, "Announced", date: nil),
                movie(4, "Concert Doc", character: "Herself (archive footage)", genres: [99])
            ],
            series: [
                series(10, "Arrow", episodes: 156),
                series(11, "Whose Line Is It Anyway?", episodes: 1, character: "Self", genres: [10764, 35]),
                series(12, "Late Show", episodes: 2, character: "Guest", genres: [10767]),
                series(13, "Evening News", episodes: 1, character: "Reporter", genres: [10763]),
                series(14, "Awards Night", episodes: 1, character: "Self - Presenter", genres: [])
            ]
        )

        let completion = try XCTUnwrap(PersonCompletion.make(from: detail, watchedItems: [], today: today))

        XCTAssertEqual(completion.entries.map(\.credit.title), ["Brooklyn", "Arrow"])
    }

    func testVoiceRolesAndDocumentaryActingCount() {
        XCTAssertFalse(PersonCompletion.playsThemselves("Felicity Smoak (voice)"))
        XCTAssertFalse(PersonCompletion.playsThemselves("Selfridge"))
        XCTAssertTrue(PersonCompletion.playsThemselves("Himself"))
        XCTAssertTrue(PersonCompletion.playsThemselves("Self / Host"))
        XCTAssertTrue(PersonCompletion.counts(movie(1, "Reenactment", genres: [99]), today: "2025-12-06"))
    }

    func testSeriesCountInPartByThePersonsEpisodes() throws {
        let detail = ScenePersonDetail(
            id: 1,
            name: "Emily Bett Rickards",
            movies: [movie(1, "Calamity Jane"), movie(2, "Brooklyn")],
            series: [series(10, "Arrow", episodes: 4), series(11, "Supergirl", episodes: 1)]
        )
        let watched = [
            watchedMovie(1),
            watchedEpisode(10, 1, 1),
            // An episode of Supergirl she isn't in.
            watchedEpisode(11, 2, 7),
            watchedEpisode(11, 3, 8)
        ]
        let appearances = [11: ScenePersonEpisodeAppearances(episodes: ["3:8"], seasons: [3])]

        let completion = try XCTUnwrap(
            PersonCompletion.make(from: detail, watchedItems: watched, appearances: appearances, today: today)
        )

        XCTAssertEqual(completion.entries.map(\.progress), [1, 0, 0.25, 1])
        XCTAssertEqual(completion.watched, 2.25, accuracy: 0.001)
        XCTAssertEqual(completion.fraction, 0.5625, accuracy: 0.001)
        // Arrow (4 episodes) is a supporting role, Supergirl (1) a guest spot:
        // 1 + 0.6 × 0.25 + 0.25 = 1.4 of 2.85 points, short of Fan's half and 3 notable points.
        XCTAssertEqual(completion.points, 1.4, accuracy: 0.001)
        XCTAssertEqual(completion.fanGoal, 2.85, accuracy: 0.001)
        XCTAssertEqual(completion.level, .curious)
        // Even with Brooklyn and the rest of Arrow, 2.6 notable points never make a Fan.
        XCTAssertNil(completion.titlesToNextLevel)
        XCTAssertEqual(completion.entries[2].remainingEpisodes, 3)
    }

    func testToCompleteListsTheBiggestRolesThenTheShortestFirst() throws {
        let detail = ScenePersonDetail(
            id: 1,
            name: "Emily Bett Rickards",
            movies: [movie(1, "Brooklyn"), movie(2, "Watched")],
            series: [series(10, "Arrow", episodes: 156), series(11, "Blood Rush", episodes: 1), series(12, "Vixen", episodes: 12)]
        )

        let completion = try XCTUnwrap(
            PersonCompletion.make(from: detail, watchedItems: [watchedMovie(2)], today: today)
        )

        // Leads (Brooklyn, Vixen, Arrow) before Blood Rush's guest spot, the shortest first.
        XCTAssertEqual(completion.toComplete.map(\.credit.title), ["Brooklyn", "Vixen", "Arrow", "Blood Rush"])
    }

    func testAShortCareerIsCompletedButNeverMakesASuperfan() throws {
        let detail = ScenePersonDetail(
            id: 1,
            name: "Someone",
            movies: (1...4).map { movie($0, "Movie \($0)") }
        )
        func completion(watching ids: [Int]) throws -> PersonCompletion {
            try XCTUnwrap(PersonCompletion.make(from: detail, watchedItems: ids.map(watchedMovie), today: today))
        }

        XCTAssertEqual(try completion(watching: []).level, .none)
        XCTAssertEqual(try completion(watching: [1]).level, .curious)
        // Half the goal, but Fan needs 3 points of lead and supporting roles.
        XCTAssertEqual(try completion(watching: [1, 2]).level, .curious)
        XCTAssertEqual(try completion(watching: [1, 2, 3]).level, .fan)
        let all = try completion(watching: [1, 2, 3, 4])
        XCTAssertEqual(all.level, .fan)
        XCTAssertTrue(all.isComplete)
        XCTAssertFalse(try completion(watching: [1, 2, 3]).isComplete)

        let none = try completion(watching: [])
        XCTAssertEqual(none.titlesToNextLevel, 1)
        XCTAssertFalse(none.hasProgress)
        XCTAssertEqual(try completion(watching: [1, 2]).titlesToNextLevel, 1)
        // Superfan is out of reach.
        XCTAssertNil(try completion(watching: [1, 2, 3]).titlesToNextLevel)
        XCTAssertEqual(try completion(watching: [1, 2, 3]).titlesLeft, 1)
    }

    func testALongCareerMakesASuperfanWithoutWatchingItAll() throws {
        let detail = ScenePersonDetail(
            id: 1,
            name: "Someone",
            movies: (1...60).map { movie($0, "Movie \($0)", order: 0) }
        )

        // 60 points of work ask for 15 × √4 = 30: 23 leads are past 75% of it.
        let most = try XCTUnwrap(PersonCompletion.make(
            from: detail, watchedItems: (1...23).map(watchedMovie), today: today
        ))
        XCTAssertEqual(most.fanGoal, 30, accuracy: 0.001)
        XCTAssertEqual(most.level, .superfan)
        XCTAssertEqual(most.fraction, 23.0 / 60.0, accuracy: 0.001)
        XCTAssertNil(most.titlesToNextLevel)
        XCTAssertFalse(most.isComplete)

        let fifteen = try XCTUnwrap(PersonCompletion.make(
            from: detail, watchedItems: (1...15).map(watchedMovie), today: today
        ))
        XCTAssertEqual(fifteen.level, .fan)
        XCTAssertEqual(fifteen.titlesToNextLevel, 8) // 22.5 points for 75%
    }

    func testTheFanGoalGrowsSlowerThanTheCareer() {
        XCTAssertEqual(PersonCompletion.fanGoal(totalWeight: 9), 9)
        XCTAssertEqual(PersonCompletion.fanGoal(totalWeight: 15), 15)
        XCTAssertEqual(PersonCompletion.fanGoal(totalWeight: 35), 22.9, accuracy: 0.05)
        XCTAssertEqual(PersonCompletion.fanGoal(totalWeight: 80), 34.6, accuracy: 0.05)
    }

    func testRolesWeighByCastOrderAndEpisodes() {
        XCTAssertEqual(PersonCompletion.Role.movie(castOrder: 0), .lead)
        XCTAssertEqual(PersonCompletion.Role.movie(castOrder: 2), .lead)
        XCTAssertEqual(PersonCompletion.Role.movie(castOrder: 3), .supporting)
        XCTAssertEqual(PersonCompletion.Role.movie(castOrder: 8), .supporting)
        XCTAssertEqual(PersonCompletion.Role.movie(castOrder: 9), .minor)
        XCTAssertEqual(PersonCompletion.Role.movie(castOrder: nil), .lead)
        XCTAssertEqual(PersonCompletion.Role.series(episodes: 156), .lead)
        XCTAssertEqual(PersonCompletion.Role.series(episodes: 8), .lead)
        XCTAssertEqual(PersonCompletion.Role.series(episodes: 5), .supporting)
        XCTAssertEqual(PersonCompletion.Role.series(episodes: 2), .minor)
    }

    func testCameosAloneDontMakeAFan() throws {
        // Four leads and twenty cameos (20th in the cast); the user watched every cameo.
        let leads = (1...4).map { movie($0, "Lead \($0)", order: 0) }
        let cameos = (5...24).map { movie($0, "Cameo \($0)", order: 20) }
        let detail = ScenePersonDetail(id: 1, name: "Someone", movies: leads + cameos)

        let completion = try XCTUnwrap(PersonCompletion.make(
            from: detail, watchedItems: (5...24).map(watchedMovie), today: today
        ))

        // 5 of 9 points: over half the goal, but none of it from a real part.
        XCTAssertEqual(completion.points, 5, accuracy: 0.001)
        XCTAssertEqual(completion.fanGoal, 9, accuracy: 0.001)
        XCTAssertEqual(completion.level, .curious)
        XCTAssertEqual(completion.titlesToNextLevel, 3)
        XCTAssertEqual(completion.toComplete.map(\.credit.title), ["Lead 1", "Lead 2", "Lead 3", "Lead 4"])
    }

    func testSeriesMarkedWatchedAsAWholeIsComplete() throws {
        let detail = ScenePersonDetail(id: 1, name: "Someone", series: [series(10, "Arrow", episodes: 156)])
        let whole = WatchedStoreItem(meta: NuvioMeta(id: "tmdb:10", name: "", tmdbId: 10, type: "series"), watchedAt: today)

        let completion = try XCTUnwrap(PersonCompletion.make(from: detail, watchedItems: [whole], today: today))

        XCTAssertTrue(completion.isComplete)
        XCTAssertEqual(completion.level, .curious) // one lead isn't enough for Fan
        XCTAssertNil(completion.titlesToNextLevel)
    }

    func testSeriesMarkedWatchedLeavesToCompleteEvenWhenTmdbCreditsDontAddUp() throws {
        // Vixen: TMDB credits 12 episodes, lists both seasons, and also credits 2x04 alone,
        // so only season 1 and 2x04 can be matched (7 of 12).
        let detail = ScenePersonDetail(
            id: 1,
            name: "Emily Bett Rickards",
            movies: [movie(1, "Brooklyn"), movie(2, "Calamity Jane"), movie(3, "Queen of the Ring")],
            series: [series(11, "Vixen", episodes: 12, character: "Felicity Smoak (voice)")]
        )
        let appearances = [11: ScenePersonEpisodeAppearances(episodes: ["2:4"], seasons: [1, 2])]
        let allEpisodes = (1...2).flatMap { season in (1...6).map { watchedEpisode(11, season, $0) } }
        let movies = [watchedMovie(2), watchedMovie(3)]

        let played = try XCTUnwrap(PersonCompletion.make(
            from: detail, watchedItems: movies + allEpisodes, appearances: appearances, today: today
        ))
        XCTAssertEqual(played.entries[3].progress, 7.0 / 12.0, accuracy: 0.001)

        // "Mark as watched" also marks the series itself.
        let whole = WatchedStoreItem(meta: NuvioMeta(id: "tmdb:11", name: "", tmdbId: 11, type: "series"), watchedAt: today)
        let marked = try XCTUnwrap(PersonCompletion.make(
            from: detail, watchedItems: movies + [whole] + allEpisodes, appearances: appearances, today: today
        ))
        XCTAssertEqual(marked.entries[3].progress, 1)
        XCTAssertEqual(marked.toComplete.map(\.credit.title), ["Brooklyn"])
    }

    func testAmbiguousSeasonCountsWholeOnlyWhenAllOfItIsWatched() throws {
        // Vixen again, played episode by episode, now knowing season 2 has 6 episodes.
        let detail = ScenePersonDetail(
            id: 1,
            name: "Emily Bett Rickards",
            movies: [movie(1, "Brooklyn")],
            series: [series(11, "Vixen", episodes: 12, character: "Felicity Smoak (voice)")]
        )
        var appearances = ScenePersonEpisodeAppearances(episodes: ["2:4"], seasons: [1, 2])
        appearances.seasonSizes = [2: 6]
        XCTAssertEqual(appearances.ambiguousSeasons, [2])
        let allEpisodes = (1...2).flatMap { season in (1...6).map { watchedEpisode(11, season, $0) } }

        let all = try XCTUnwrap(PersonCompletion.make(
            from: detail, watchedItems: allEpisodes, appearances: [11: appearances], today: today
        ))
        XCTAssertEqual(all.entries[1].progress, 1)

        // Season 2 without 2x06: only 2x04 of it is known to be hers.
        let most = allEpisodes.filter { !($0.season == 2 && $0.episode == 6) }
        let partial = try XCTUnwrap(PersonCompletion.make(
            from: detail, watchedItems: most, appearances: [11: appearances], today: today
        ))
        XCTAssertEqual(partial.entries[1].progress, 7.0 / 12.0, accuracy: 0.001)
    }

    func testSpecialsDontCount() throws {
        // Credited in 4 episodes, one of them a special; and in one series only in a special.
        let detail = ScenePersonDetail(
            id: 1,
            name: "Someone",
            movies: [movie(1, "Brooklyn")],
            series: [series(11, "Show", episodes: 4), series(12, "Reunion", episodes: 1)]
        )
        let appearances = [
            11: ScenePersonEpisodeAppearances(episodes: ["1:1", "1:2", "1:3", "0:1"]),
            12: ScenePersonEpisodeAppearances(episodes: ["0:5"]),
        ]
        let watched = [watchedEpisode(11, 1, 1), watchedEpisode(11, 1, 2), watchedEpisode(11, 1, 3), watchedEpisode(12, 0, 5)]

        let completion = try XCTUnwrap(PersonCompletion.make(
            from: detail, watchedItems: watched, appearances: appearances, today: today
        ))
        XCTAssertEqual(completion.entries.map(\.credit.title), ["Brooklyn", "Show"])
        XCTAssertEqual(completion.entries[1].progress, 1)

        // The special alone doesn't move it.
        let onlySpecial = try XCTUnwrap(PersonCompletion.make(
            from: detail, watchedItems: [watchedEpisode(11, 0, 1)], appearances: appearances, today: today
        ))
        XCTAssertEqual(onlySpecial.entries[1].progress, 0)
        XCTAssertEqual(onlySpecial.entries[1].remainingEpisodes, 3)
    }

    func testNothingCountsForAHostOnly() {
        let detail = ScenePersonDetail(
            id: 1,
            name: "Host",
            series: [series(12, "Late Show", episodes: 900, character: "Himself - Host", genres: [10767])]
        )

        XCTAssertNil(PersonCompletion.make(from: detail, watchedItems: [], today: today))
    }

    func testToCompleteRailShowsOnceMostTitlesAreWatched() throws {
        let detail = ScenePersonDetail(
            id: 1,
            name: "Emily Bett Rickards",
            movies: [
                ScenePersonMediaCredit(tmdbId: 1, title: "Brooklyn", mediaType: "movie", character: "Patty McGuire", releaseYear: "2015", genreIds: [18], releaseDate: "2015-10-20"),
                movie(2, "Calamity Jane"),
                movie(3, "Queen of the Ring")
            ],
            series: [
                series(10, "Arrow", episodes: 4, character: "Felicity Smoak"),
                series(11, "Vixen", episodes: 12, character: "Felicity Smoak (voice)")
            ]
        )
        // 2.25 of 5: a Curious, no rail yet.
        let curious = try XCTUnwrap(PersonCompletion.make(
            from: detail,
            watchedItems: [watchedMovie(2), watchedMovie(3), watchedEpisode(10, 1, 1)],
            today: today
        ))
        XCTAssertEqual(curious.level, .curious)
        XCTAssertNil(PersonCompletionRail.make(from: curious))

        // 3.75 of 5 titles = 75%: the rail shows, though a short career is only a Fan.
        let fan = try XCTUnwrap(PersonCompletion.make(
            from: detail,
            watchedItems: [watchedMovie(2), watchedMovie(3), watchedEpisode(10, 1, 1)]
                + (1...12).map { watchedEpisode(11, 1, $0) }
                + [watchedEpisode(10, 1, 2), watchedEpisode(10, 1, 3)],
            today: today
        ))
        XCTAssertEqual(fan.level, .fan)
        let rail = try XCTUnwrap(PersonCompletionRail.make(from: fan))

        XCTAssertEqual(rail.id, PersonCompletionRail.railID)
        // Brooklyn's lead before Arrow's recurring role.
        XCTAssertEqual(rail.items.map(\.name), ["Brooklyn", "Arrow"])
        XCTAssertEqual(rail.items.map(\.caption), [
            "Patty McGuire  ·  2015",
            "Felicity Smoak  ·  " + L10n.format("person_completion_episodes_left", fallback: "%d ep. left", 1)
        ])
        XCTAssertEqual(rail.items.map(\.completion), [nil, 0.75])
        XCTAssertEqual(rail.items[1].focusID, "complete:tmdb:10")
    }

    func testUnwatchedSeriesCaptionCountsThePersonsEpisodes() {
        let entry = PersonCompletion.Entry(
            credit: series(11, "Vixen", episodes: 12, character: "Felicity Smoak (voice)"),
            progress: 0,
            remainingEpisodes: 12,
            watchedEpisodes: 0
        )
        XCTAssertEqual(
            PersonCompletionRail.caption(for: entry),
            "Felicity Smoak (voice)  ·  " + L10n.format("person_history_watched_episodes", fallback: "%d ep.", 12)
        )
    }
}
