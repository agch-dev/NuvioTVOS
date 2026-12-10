import Foundation

/// "To complete": the person's titles the user hasn't finished, the biggest roles first, as the
/// last rail of their page once the user is a Superfan or has watched most of their titles.
/// Partly watched series carry their progress bar.
enum PersonCompletionRail {
    static let railID = "complete"

    /// Only from Superfan on, or once three quarters of the titles are watched (a short career
    /// never makes a Superfan): before that the rail would mostly repeat the Movies and Series
    /// rails. Nil once everything is watched.
    static func make(from completion: PersonCompletion) -> TmdbNetworkBrowseRail? {
        guard completion.level >= .superfan || completion.fraction >= 0.75 else { return nil }
        let items = completion.toComplete.map { entry in
            entry.credit.relatedTitle(
                caption: caption(for: entry),
                // The same title is also in the Movies or Series rail above.
                focusID: "\(railID):tmdb:\(entry.credit.tmdbId)",
                completion: entry.progress > 0 ? entry.progress : nil
            )
        }
        guard !items.isEmpty else { return nil }
        return TmdbNetworkBrowseRail(
            id: railID,
            title: L10n.string("person_completion_rail", fallback: "To complete"),
            items: items
        )
    }

    /// "Felicity Smoak · 137 ep. left" for a series started, "Vixen · 12 ep." for one not,
    /// "Patty McGuire · 2015" for a movie.
    static func caption(for entry: PersonCompletion.Entry) -> String? {
        var parts: [String] = []
        if let character = entry.credit.character, !character.isEmpty {
            parts.append(character)
        }
        if entry.credit.mediaType == "tv", let remaining = entry.remainingEpisodes, remaining > 0 {
            if (entry.watchedEpisodes ?? 0) > 0 {
                parts.append(L10n.format("person_completion_episodes_left", fallback: "%d ep. left", remaining))
            } else {
                parts.append(L10n.format("person_history_watched_episodes", fallback: "%d ep.", remaining))
            }
        } else if let year = entry.credit.releaseYear {
            parts.append(year)
        }
        return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
    }

    /// "Movies • 15  ·  4 watched": how many of the rail's titles are watched in full.
    static func creditsTitle(
        _ title: String,
        credits: [ScenePersonMediaCredit],
        completion: PersonCompletion?
    ) -> String {
        guard let completion else { return title }
        let watched = credits.filter { (completion.progress(of: $0) ?? 0) >= 1 }.count
        guard watched > 0 else { return title }
        return title + "  ·  " + L10n.format("person_episodes_watched_count", fallback: "%d watched", watched)
    }
}
