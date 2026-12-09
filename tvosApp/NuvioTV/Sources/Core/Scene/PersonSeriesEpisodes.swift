import Foundation

/// The episodes of one series a person appears in, by season, for the "Episodes with…" page
/// opened from a series card on the person's page (like IMDb's episode credits).
struct PersonSeriesEpisodes: Equatable, Sendable {
    struct Season: Identifiable, Equatable, Sendable {
        let number: Int
        /// TMDB credits the person for the whole season (a regular) rather than for episodes,
        /// so every episode of it is listed.
        let isRegular: Bool
        let episodes: [NuvioVideo]
        var id: Int { number }
    }

    let seasons: [Season]

    var episodeCount: Int { seasons.reduce(0) { $0 + $1.episodes.count } }

    static func key(_ video: NuvioVideo) -> String {
        ScenePersonEpisodeAppearances.key(season: video.season, episode: video.episode)
    }

    /// Nil when TMDB says nothing of where the person appears (no credit IDs, no key, or the
    /// credits list neither episodes nor seasons).
    static func load(
        credit: ScenePersonMediaCredit,
        provider: TmdbSceneCastProvider = TmdbSceneCastProvider()
    ) async -> PersonSeriesEpisodes? {
        guard let creditIDs = credit.creditIDs, !creditIDs.isEmpty,
              let appearances = await provider.fetchAppearances(creditIDs: creditIDs) else {
            return nil
        }
        let seasons = seasonsToFetch(appearances)
        guard !seasons.isEmpty else { return nil }
        let videos = await TmdbDetailsService.fetchSeasonEpisodes(tmdbId: credit.tmdbId, seasons: seasons)
        let result = make(seriesTmdbId: credit.tmdbId, appearances: appearances, videos: videos)
        return result.seasons.isEmpty ? nil : result
    }

    /// The seasons whose listings are needed: those of the credited episodes, and those the
    /// person is a regular in.
    static func seasonsToFetch(_ appearances: ScenePersonEpisodeAppearances) -> [Int] {
        let fromEpisodes = appearances.episodes.compactMap(season(ofKey:))
        return Array(Set(fromEpisodes).union(appearances.seasons)).sorted()
    }

    /// Keeps the episodes TMDB credits the person in. In a season where it credits no episode
    /// but lists the season (a regular), every episode is kept; specials only when credited by
    /// episode. A credited episode missing from the listings (the season couldn't be read)
    /// still shows, by its number.
    static func make(
        seriesTmdbId: Int,
        appearances: ScenePersonEpisodeAppearances,
        videos: [NuvioVideo]
    ) -> PersonSeriesEpisodes {
        let creditedSeasons = Set(appearances.episodes.compactMap(season(ofKey:)))
        let regularSeasons = appearances.seasons.subtracting(creditedSeasons).filter { $0 > 0 }

        var bySeason: [Int: [NuvioVideo]] = [:]
        var seen = Set<String>()
        for video in videos {
            let key = key(video)
            let credited = appearances.episodes.contains(key)
            guard credited || regularSeasons.contains(video.season), seen.insert(key).inserted else { continue }
            bySeason[video.season, default: []].append(video)
        }
        for key in appearances.episodes where !seen.contains(key) {
            let parts = key.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2 else { continue }
            bySeason[parts[0], default: []].append(
                NuvioVideo(
                    id: "tmdb:\(seriesTmdbId):\(parts[0]):\(parts[1])",
                    title: L10n.format("calendar_episode_number", fallback: "Episode %d", parts[1]),
                    season: parts[0],
                    episode: parts[1]
                )
            )
        }

        // Specials (season 0) after the numbered seasons, as on the series page.
        let order = bySeason.keys.sorted { lhs, rhs in
            if (lhs == 0) != (rhs == 0) { return rhs == 0 }
            return lhs < rhs
        }
        let seasons = order.map { number in
            Season(
                number: number,
                isRegular: regularSeasons.contains(number),
                episodes: bySeason[number, default: []].sorted { $0.episode < $1.episode }
            )
        }
        return PersonSeriesEpisodes(seasons: seasons)
    }

    private static func season(ofKey key: String) -> Int? {
        key.split(separator: ":").first.flatMap { Int($0) }
    }
}
