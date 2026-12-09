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

    func testNoRailWithoutWatchedCredits() {
        let other = NuvioMeta(id: "tt0000001", name: "Other", imdbId: "tt0000001", tmdbId: 999, type: "movie")
        XCTAssertNil(PersonWatchHistoryRail.make(from: detail, watchedItems: []))
        XCTAssertNil(PersonWatchHistoryRail.make(from: detail, watchedItems: [WatchedStoreItem(meta: other, watchedAt: date(1))]))
    }
}
