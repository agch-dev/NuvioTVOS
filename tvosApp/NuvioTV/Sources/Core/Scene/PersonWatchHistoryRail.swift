import Foundation

/// "From your history": the person's movies and series that the user has watched, newest first,
/// like Trakt's person page. Built from the local watched store (Trakt, Simkl or Nuvio Sync,
/// whichever the poster checkmarks use), so it costs no network request.
enum PersonWatchHistoryRail {
    static let railID = "history"

    private struct WatchedTitle {
        var lastWatchedAt: Date
        var episodeKeys: Set<String>
    }

    /// Returns nil when the person has no watched titles. Credits are matched by TMDB ID, so a
    /// watched title the store knows only by IMDb ID is not matched.
    static func make(
        from detail: ScenePersonDetail,
        watchedItems: [WatchedStoreItem]
    ) -> TmdbNetworkBrowseRail? {
        let watched = index(watchedItems)
        guard !watched.isEmpty else { return nil }

        let matches: [(credit: ScenePersonMediaCredit, watched: WatchedTitle)] =
            (detail.movies + detail.series).compactMap { credit in
                guard let title = watched[key(mediaType: credit.mediaType, tmdbId: credit.tmdbId)] else {
                    return nil
                }
                return (credit, title)
            }
        guard !matches.isEmpty else { return nil }

        let items = matches
            .sorted { $0.watched.lastWatchedAt > $1.watched.lastWatchedAt }
            .map { match -> RelatedTitle in
                let base = match.credit.asRelatedTitle
                return RelatedTitle(
                    id: base.id,
                    type: base.type,
                    name: base.name,
                    posterURL: base.posterURL,
                    year: base.year,
                    rating: base.rating,
                    overview: base.overview,
                    backdropURL: base.backdropURL,
                    caption: caption(for: match.credit, watchedEpisodes: match.watched.episodeKeys.count),
                    // The same title is also in the Movies or Series rail below.
                    focusID: "\(railID):\(base.id)"
                )
            }

        return TmdbNetworkBrowseRail(
            id: railID,
            title: L10n.string("person_from_your_history", fallback: "From your history"),
            items: items
        )
    }

    private static func index(_ items: [WatchedStoreItem]) -> [String: WatchedTitle] {
        var result: [String: WatchedTitle] = [:]
        for item in items {
            guard let tmdbId = tmdbId(of: item.meta) else { continue }
            let mediaType = item.meta.isSeries ? "tv" : "movie"
            let key = key(mediaType: mediaType, tmdbId: tmdbId)
            var title = result[key] ?? WatchedTitle(lastWatchedAt: .distantPast, episodeKeys: [])
            title.lastWatchedAt = max(title.lastWatchedAt, item.watchedAt)
            if let season = item.season, let episode = item.episode {
                title.episodeKeys.insert("\(season):\(episode)")
            }
            result[key] = title
        }
        return result
    }

    private static func tmdbId(of meta: NuvioMeta) -> Int? {
        if let tmdbId = meta.tmdbId, tmdbId > 0 { return tmdbId }
        if meta.id.hasPrefix("tmdb:"), let tmdbId = Int(meta.id.dropFirst(5)), tmdbId > 0 { return tmdbId }
        return nil
    }

    private static func key(mediaType: String, tmdbId: Int) -> String {
        "\(mediaType):\(tmdbId)"
    }

    /// "Bobby Nash · 12 ep." for a series, "Cobb · 2010" for a movie.
    private static func caption(for credit: ScenePersonMediaCredit, watchedEpisodes: Int) -> String? {
        var parts: [String] = []
        if let character = credit.character, !character.isEmpty {
            parts.append(character)
        }
        if credit.mediaType == "tv", watchedEpisodes > 0 {
            parts.append(L10n.format("person_history_watched_episodes", fallback: "%d ep.", watchedEpisodes))
        } else if let year = credit.releaseYear {
            parts.append(year)
        }
        return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
    }
}
