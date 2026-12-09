import XCTest
@testable import NuvioTV

final class PersonSeriesEpisodesTests: XCTestCase {
    private func video(_ season: Int, _ episode: Int) -> NuvioVideo {
        NuvioVideo(id: "tmdb:300:\(season):\(episode)", title: "S\(season)E\(episode)", season: season, episode: episode)
    }

    private func guide(seasons: ClosedRange<Int>, episodes: Int) -> [NuvioVideo] {
        seasons.flatMap { season in (1...episodes).map { video(season, $0) } }
    }

    private func keys(_ result: PersonSeriesEpisodes) -> [String] {
        result.seasons.flatMap(\.episodes).map(PersonSeriesEpisodes.key)
    }

    func testGuestKeepsOnlyCreditedEpisodes() {
        let appearances = ScenePersonEpisodeAppearances(episodes: ["2:3", "1:5", "2:1"], seasons: [1, 2])

        let result = PersonSeriesEpisodes.make(
            seriesTmdbId: 300,
            appearances: appearances,
            videos: guide(seasons: 1...2, episodes: 6)
        )

        XCTAssertEqual(result.seasons.map(\.number), [1, 2])
        XCTAssertEqual(result.seasons.map(\.isRegular), [false, false])
        XCTAssertEqual(keys(result), ["1:5", "2:1", "2:3"])
        XCTAssertEqual(result.episodeCount, 3)
    }

    func testRegularKeepsEveryEpisodeOfTheirSeasons() {
        let appearances = ScenePersonEpisodeAppearances(episodes: [], seasons: [2, 3])

        let result = PersonSeriesEpisodes.make(
            seriesTmdbId: 300,
            appearances: appearances,
            videos: guide(seasons: 1...3, episodes: 2)
        )

        XCTAssertEqual(result.seasons.map(\.number), [2, 3])
        XCTAssertEqual(result.seasons.map(\.isRegular), [true, true])
        XCTAssertEqual(keys(result), ["2:1", "2:2", "3:1", "3:2"])
    }

    func testRegularInOneSeasonAndGuestInAnother() {
        let appearances = ScenePersonEpisodeAppearances(episodes: ["3:2"], seasons: [1, 3])

        let result = PersonSeriesEpisodes.make(
            seriesTmdbId: 300,
            appearances: appearances,
            videos: guide(seasons: 1...3, episodes: 3)
        )

        XCTAssertEqual(result.seasons.map(\.number), [1, 3])
        XCTAssertEqual(result.seasons.map(\.isRegular), [true, false])
        XCTAssertEqual(keys(result), ["1:1", "1:2", "1:3", "3:2"])
    }

    func testSpecialsComeLastAndOnlyWhenCredited() {
        // Season 0 as a regular season is ignored: it would list every special.
        let regularSpecials = PersonSeriesEpisodes.make(
            seriesTmdbId: 300,
            appearances: ScenePersonEpisodeAppearances(episodes: [], seasons: [0, 1]),
            videos: guide(seasons: 0...1, episodes: 2)
        )
        XCTAssertEqual(regularSpecials.seasons.map(\.number), [1])

        let creditedSpecial = PersonSeriesEpisodes.make(
            seriesTmdbId: 300,
            appearances: ScenePersonEpisodeAppearances(episodes: ["0:2", "1:1"], seasons: []),
            videos: guide(seasons: 0...1, episodes: 2)
        )
        XCTAssertEqual(creditedSpecial.seasons.map(\.number), [1, 0])
    }

    func testCreditedEpisodeMissingFromListingsStillShows() {
        let result = PersonSeriesEpisodes.make(
            seriesTmdbId: 300,
            appearances: ScenePersonEpisodeAppearances(episodes: ["4:7"], seasons: []),
            videos: []
        )

        XCTAssertEqual(keys(result), ["4:7"])
        XCTAssertEqual(result.seasons.first?.episodes.first?.id, "tmdb:300:4:7")
    }

    func testSeasonsToFetchJoinsEpisodeAndRegularSeasons() {
        let appearances = ScenePersonEpisodeAppearances(episodes: ["5:1", "2:4", "2:5"], seasons: [1, 2])
        XCTAssertEqual(PersonSeriesEpisodes.seasonsToFetch(appearances), [1, 2, 5])
    }

    func testWatchedEpisodeKeysMatchTheSeriesByTmdbID() {
        let series = NuvioMeta(id: "tt7235466", name: "9-1-1", imdbId: "tt7235466", tmdbId: 300, type: "series")
        let other = NuvioMeta(id: "tt0000001", name: "Other", imdbId: "tt0000001", tmdbId: 301, type: "series")
        let watched = [
            WatchedStoreItem(meta: series, watchedAt: Date(), season: 1, episode: 2),
            WatchedStoreItem(meta: series, watchedAt: Date(), season: 3, episode: 1),
            WatchedStoreItem(meta: other, watchedAt: Date(), season: 1, episode: 1)
        ]

        XCTAssertEqual(
            PersonWatchHistoryRail.watchedEpisodeKeys(seriesTmdbId: 300, in: watched),
            ["1:2", "3:1"]
        )
    }
}
