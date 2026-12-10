import Foundation

/// "From your history": the person's movies and series that the user has watched, newest first,
/// like Trakt's person page. Built from the local watched store (Trakt, Simkl or Nuvio Sync,
/// whichever the poster checkmarks use), so it costs no network request.
enum PersonWatchHistoryRail {
    static let railID = "history"

    struct WatchedTitle {
        var lastWatchedAt: Date
        var episodeKeys: Set<String>
        /// The series is marked watched as a whole ("Mark as watched" on its card or page
        /// marks every episode and the series itself).
        var markedWhole = false
    }

    /// Builds the rail and reads, for each watched series, which episodes the person is in, so
    /// the count is of the episodes the user saw them in rather than of the whole series.
    static func load(
        from detail: ScenePersonDetail,
        watchedItems: [WatchedStoreItem],
        provider: TmdbSceneCastProvider = TmdbSceneCastProvider()
    ) async -> TmdbNetworkBrowseRail? {
        let watchedItems = await resolvingTmdbIds(watchedItems, for: detail)
        let appearances = await loadAppearances(from: detail, watchedItems: watchedItems, provider: provider)
        return make(from: detail, watchedItems: watchedItems, appearances: appearances)
    }

    /// Which episodes the person is in, by series TMDB ID, for the series the user watched
    /// episodes of (one `/credit/{id}` request per role, cached).
    static func loadAppearances(
        from detail: ScenePersonDetail,
        watchedItems: [WatchedStoreItem],
        provider: TmdbSceneCastProvider = TmdbSceneCastProvider()
    ) async -> [Int: ScenePersonEpisodeAppearances] {
        let watched = index(watchedItems)
        let watchedSeries = detail.series.filter {
            watched[key(mediaType: $0.mediaType, tmdbId: $0.tmdbId)].map { !$0.episodeKeys.isEmpty } ?? false
        }
        return await withTaskGroup(of: (Int, ScenePersonEpisodeAppearances?).self) { group in
            for credit in watchedSeries {
                let creditIDs = credit.creditIDs ?? []
                group.addTask {
                    guard var found = await provider.fetchAppearances(creditIDs: creditIDs) else {
                        return (credit.tmdbId, nil)
                    }
                    // Only when TMDB's credit doesn't add up: how long those seasons are.
                    if !found.ambiguousSeasons.isEmpty,
                       let sizes = await provider.fetchSeasonSizes(tvId: credit.tmdbId) {
                        found.seasonSizes = sizes.filter { found.ambiguousSeasons.contains($0.key) }
                    }
                    return (credit.tmdbId, found)
                }
            }
            var result: [Int: ScenePersonEpisodeAppearances] = [:]
            for await (tmdbId, found) in group {
                if let found { result[tmdbId] = found }
            }
            return result
        }
    }

    /// Gives a TMDB ID to the watched titles the store knows only by IMDb ID, so they match the
    /// person's credits, which are TMDB's. A mark made from an add-on's page (Cinemeta's "tt…"
    /// IDs) is stored that way, so without this FBI could be missing from Kathleen Munroe's
    /// "From your history" though every episode she is in was watched.
    ///
    /// Another mark of the same title that carries both IDs gives it for free. Otherwise TMDB is
    /// asked (`/find`, cached), but only for titles named like one of the person's credits, so
    /// opening a person costs a request or two, not one per title in the history.
    static func resolvingTmdbIds(
        _ items: [WatchedStoreItem],
        for detail: ScenePersonDetail,
        resolve: @escaping @Sendable (NuvioMeta) async -> (id: Int, mediaType: String)? = {
            await TmdbDetailsService.resolveTmdbId(for: $0)
        }
    ) async -> [WatchedStoreItem] {
        var known: [String: Int] = [:]
        var unresolved: [String: NuvioMeta] = [:]
        for item in items {
            guard let imdb = imdbId(of: item.meta) else { continue }
            if let tmdbId = tmdbId(of: item.meta) {
                known[imdb] = tmdbId
            } else if unresolved[imdb] == nil {
                unresolved[imdb] = item.meta
            }
        }
        let creditNames = Set((detail.movies + detail.series).map { "\($0.mediaType):\(normalizedName($0.title))" })
        let toAsk = unresolved.filter { imdb, meta in
            known[imdb] == nil
                && creditNames.contains("\(meta.isSeries ? "tv" : "movie"):\(normalizedName(meta.name))")
        }
        if !toAsk.isEmpty {
            let found = await withTaskGroup(of: (String, Int?).self) { group in
                for (imdb, meta) in toAsk {
                    group.addTask {
                        guard let resolved = await resolve(meta),
                              resolved.mediaType == (meta.isSeries ? "tv" : "movie") else {
                            return (imdb, nil)
                        }
                        return (imdb, resolved.id)
                    }
                }
                var result: [String: Int] = [:]
                for await (imdb, tmdbId) in group {
                    if let tmdbId { result[imdb] = tmdbId }
                }
                return result
            }
            known.merge(found) { current, _ in current }
        }
        guard !known.isEmpty else { return items }
        return items.map { item in
            guard tmdbId(of: item.meta) == nil,
                  let imdb = imdbId(of: item.meta),
                  let tmdbId = known[imdb] else {
                return item
            }
            return WatchedStoreItem(
                meta: item.meta.withTmdbId(tmdbId),
                watchedAt: item.watchedAt,
                season: item.season,
                episode: item.episode,
                sources: item.sources
            )
        }
    }

    private static func imdbId(of meta: NuvioMeta) -> String? {
        let raw = meta.imdbId ?? (meta.id.hasPrefix("tt") ? meta.id.split(separator: ":").first.map(String.init) : nil)
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), raw.hasPrefix("tt") else {
            return nil
        }
        return raw
    }

    /// "S.W.A.T." and "SWAT", "Grey's Anatomy" and "Greys Anatomy" compare equal.
    static func normalizedName(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .unicodeScalars
            .filter(CharacterSet.alphanumerics.contains)
            .map(String.init)
            .joined()
    }

    /// Returns nil when the person has no watched titles. Credits are matched by TMDB ID; a
    /// title the store knows only by IMDb ID needs `resolvingTmdbIds` first. `appearances` (by series
    /// TMDB ID) say which episodes the person is in; without them the count is capped at the
    /// number of episodes TMDB credits them in.
    static func make(
        from detail: ScenePersonDetail,
        watchedItems: [WatchedStoreItem],
        appearances: [Int: ScenePersonEpisodeAppearances] = [:],
        completion: PersonCompletion? = nil
    ) -> TmdbNetworkBrowseRail? {
        let watched = index(watchedItems)
        guard !watched.isEmpty else { return nil }

        let matches: [(credit: ScenePersonMediaCredit, watched: WatchedTitle, episodes: Int?)] =
            (detail.movies + detail.series).compactMap { credit in
                guard let title = watched[key(mediaType: credit.mediaType, tmdbId: credit.tmdbId)] else {
                    return nil
                }
                guard credit.mediaType == "tv" else { return (credit, title, nil) }
                let episodes = watchedEpisodes(
                    title.episodeKeys,
                    credit: credit,
                    appearances: appearances[credit.tmdbId]
                )
                // The user watched the series, but none of the episodes this person is in.
                if episodes == 0 { return nil }
                return (credit, title, episodes)
            }
        guard !matches.isEmpty else { return nil }

        let items = matches
            .sorted { $0.watched.lastWatchedAt > $1.watched.lastWatchedAt }
            .map { match -> RelatedTitle in
                // Every card here is watched: only a series partly watched gets a mark (its bar).
                let progress = completion?.progress(of: match.credit).flatMap { $0 < 1 ? $0 : nil }
                return match.credit.relatedTitle(
                    caption: caption(for: match.credit, watchedEpisodes: match.episodes ?? 0),
                    // The same title is also in the Movies or Series rail below.
                    focusID: "\(railID):tmdb:\(match.credit.tmdbId)",
                    completion: progress
                )
            }

        return TmdbNetworkBrowseRail(
            id: railID,
            title: L10n.string("person_from_your_history", fallback: "From your history"),
            items: items
        )
    }

    /// How many of the watched episodes the person is in. Nil when the store has no episodes
    /// for the series (marked watched as a whole), which keeps it in the rail without a count.
    static func watchedEpisodes(
        _ keys: Set<String>,
        credit: ScenePersonMediaCredit,
        appearances: ScenePersonEpisodeAppearances?,
        includingSpecials: Bool = true
    ) -> Int? {
        guard !keys.isEmpty else { return nil }
        // Without specials (the completion): neither watched nor credited ones count.
        let keys = includingSpecials ? keys : keys.filter { season(ofKey: $0) != 0 }
        let specials = includingSpecials ? 0 : (appearances?.specialsCount ?? 0)
        let credited = credit.episodeCount.flatMap { $0 - specials > 0 ? $0 - specials : nil }
        guard let appearances, !(appearances.episodes.isEmpty && appearances.seasons.isEmpty) else {
            // Not known which episodes: never claim more than TMDB credits them in.
            return min(keys.count, credited ?? keys.count)
        }
        // TMDB lists the episodes of a guest or recurring role, and the seasons of a regular
        // one (with no episodes); one person can have both, like Felicity Smoak in Arrow:
        // recurring in season 1, a regular in 2–7. Specials count only by episode.
        // A season listed both ways (Vixen season 2: a regular's, plus 2x04 credited alone)
        // counts only its credited episodes, unless all of it is watched: then it's whole.
        let creditedSeasons = Set(appearances.episodes.compactMap(season(ofKey:)))
        let watchedWhole = appearances.ambiguousSeasons.filter { season in
            guard let size = appearances.seasonSizes[season], size > 0 else { return false }
            return (1...size).allSatisfy { keys.contains(ScenePersonEpisodeAppearances.key(season: season, episode: $0)) }
        }
        let regularSeasons = appearances.seasons.subtracting(creditedSeasons).union(watchedWhole).filter { $0 > 0 }
        let inPerson = keys.filter { key in
            appearances.episodes.contains(key) || season(ofKey: key).map(regularSeasons.contains) == true
        }.count
        return min(inPerson, credited ?? inPerson)
    }

    private static func season(ofKey key: String) -> Int? {
        key.split(separator: ":").first.flatMap { Int($0) }
    }

    /// The watched episodes of a series ("season:episode" keys), matched by TMDB ID.
    static func watchedEpisodeKeys(seriesTmdbId: Int, in items: [WatchedStoreItem]) -> Set<String> {
        index(items)[key(mediaType: "tv", tmdbId: seriesTmdbId)]?.episodeKeys ?? []
    }

    /// The watched movies and series by "movie:<tmdb>" / "tv:<tmdb>".
    static func index(_ items: [WatchedStoreItem]) -> [String: WatchedTitle] {
        var result: [String: WatchedTitle] = [:]
        for item in items {
            guard let tmdbId = tmdbId(of: item.meta) else { continue }
            let mediaType = item.meta.isSeries ? "tv" : "movie"
            let key = key(mediaType: mediaType, tmdbId: tmdbId)
            var title = result[key] ?? WatchedTitle(lastWatchedAt: .distantPast, episodeKeys: [])
            title.lastWatchedAt = max(title.lastWatchedAt, item.watchedAt)
            if let season = item.season, let episode = item.episode {
                title.episodeKeys.insert(ScenePersonEpisodeAppearances.key(season: season, episode: episode))
            } else if mediaType == "tv" {
                title.markedWhole = true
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

    static func key(mediaType: String, tmdbId: Int) -> String {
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
