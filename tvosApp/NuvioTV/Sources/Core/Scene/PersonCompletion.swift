import Foundation

/// How much of a person's acting work the user has watched, for the progress on their page:
/// a percentage, a level, and what is left ("To complete").
///
/// Each released movie or series the person acts in counts as one title. A series counts in
/// part: the share of the person's episodes the user watched, so a guest spot is done with
/// one episode and a lead role takes the whole run. Talk shows, reality and news, and
/// appearances as themselves (interviews, award shows), are left out.
struct PersonCompletion: Equatable, Sendable {
    enum Level: Int, CaseIterable, Comparable, Sendable {
        case none, curious, fan, superfan, completionist

        /// The share of titles watched from which the level is reached.
        var threshold: Double {
            switch self {
            case .none: return 0
            case .curious: return 0.25
            case .fan: return 0.5
            case .superfan: return 0.75
            case .completionist: return 1
            }
        }

        var next: Level? { Level(rawValue: rawValue + 1) }

        var title: String {
            switch self {
            case .none: return ""
            case .curious: return L10n.string("person_completion_level_curious", fallback: "Curious")
            case .fan: return L10n.string("person_completion_level_fan", fallback: "Fan")
            case .superfan: return L10n.string("person_completion_level_superfan", fallback: "Superfan")
            case .completionist: return L10n.string("person_completion_level_completionist", fallback: "Completionist")
            }
        }

        static func < (lhs: Level, rhs: Level) -> Bool { lhs.rawValue < rhs.rawValue }

        /// The levels shown on the progress bar, in order.
        static var milestones: [Level] { [.curious, .fan, .superfan, .completionist] }
    }

    struct Entry: Equatable, Sendable {
        let credit: ScenePersonMediaCredit
        /// 0...1: a movie is watched or not; a series is the share of the person's episodes.
        let progress: Double
        /// For a series: the person's episodes the user hasn't watched. Nil for a movie.
        let remainingEpisodes: Int?
        /// For a series: the person's episodes the user watched. Nil for a movie, or a series
        /// marked watched as a whole.
        let watchedEpisodes: Int?

        var isComplete: Bool { progress >= 1 }
    }

    /// The counted titles, in the order of the person's credits (most popular first).
    let entries: [Entry]

    var total: Int { entries.count }
    var watched: Double { entries.reduce(0) { $0 + $1.progress } }
    var fraction: Double { total == 0 ? 0 : min(watched / Double(total), 1) }
    var hasProgress: Bool { watched > 0 }

    var level: Level {
        // A last unwatched episode of a long series leaves the share just under 1.
        if entries.allSatisfy(\.isComplete) { return total == 0 ? .none : .completionist }
        return Level.allCases.last { $0 != .completionist && fraction >= $0.threshold } ?? .none
    }

    /// How many more whole titles reach the next level; nil once complete.
    var titlesToNextLevel: Int? {
        guard let next = level.next else { return nil }
        let needed = next.threshold * Double(total) - watched
        return max(1, Int((needed - 1e-9).rounded(.up)))
    }

    /// What is left, the shortest first: an unwatched movie weighs as two episodes, and a
    /// series as the person's episodes still to watch. Ties keep the credits' order.
    var toComplete: [Entry] {
        entries.enumerated()
            .filter { !$0.element.isComplete }
            .sorted { lhs, rhs in
                let left = Self.effort(lhs.element), right = Self.effort(rhs.element)
                return left == right ? lhs.offset < rhs.offset : left < right
            }
            .map(\.element)
    }

    /// The progress of a counted title by "tmdb:<id>" and type, for the marks on its cards.
    func progress(of credit: ScenePersonMediaCredit) -> Double? {
        entries.first { $0.credit.tmdbId == credit.tmdbId && $0.credit.mediaType == credit.mediaType }?.progress
    }

    private static func effort(_ entry: Entry) -> Int {
        entry.remainingEpisodes ?? 2
    }

    // MARK: - Building

    static let excludedGenreIDs: Set<Int> = [
        10767, // Talk
        10764, // Reality
        10763  // News
    ]

    private static let selfNames: Set<String> = [
        "self", "himself", "herself", "themselves", "themself", "yourself"
    ]

    /// Whether a credit counts: a released movie or series that is not a talk show, reality or
    /// news, where the person plays a character rather than themselves.
    static func counts(_ credit: ScenePersonMediaCredit, today: String) -> Bool {
        guard credit.mediaType == "movie" || credit.mediaType == "tv" else { return false }
        guard let date = credit.releaseDate, !date.isEmpty, date <= today else { return false }
        if let genres = credit.genreIds, !excludedGenreIDs.isDisjoint(with: genres) { return false }
        return !playsThemselves(credit.character)
    }

    /// "Self", "Himself - Guest", "Herself (archive footage)", "Self / Host".
    static func playsThemselves(_ character: String?) -> Bool {
        guard let character else { return false }
        let first = character
            .lowercased()
            .components(separatedBy: CharacterSet(charactersIn: "-–—(/,"))
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return selfNames.contains(first)
    }

    /// Nil when nothing of the person's counts (a director, a talk show host).
    static func make(
        from detail: ScenePersonDetail,
        watchedItems: [WatchedStoreItem],
        appearances: [Int: ScenePersonEpisodeAppearances] = [:],
        today: Date = Date()
    ) -> PersonCompletion? {
        let todayKey = dayKey(today)
        let watched = PersonWatchHistoryRail.index(watchedItems)
        let entries = (detail.movies + detail.series)
            .filter { counts($0, today: todayKey) }
            .compactMap { credit -> Entry? in
                let title = watched[PersonWatchHistoryRail.key(mediaType: credit.mediaType, tmdbId: credit.tmdbId)]
                guard credit.mediaType == "tv" else {
                    return Entry(credit: credit, progress: title == nil ? 0 : 1, remainingEpisodes: nil, watchedEpisodes: nil)
                }
                return seriesEntry(credit, watched: title, appearances: appearances[credit.tmdbId])
            }
        guard !entries.isEmpty else { return nil }
        return PersonCompletion(entries: entries)
    }

    private static func seriesEntry(
        _ credit: ScenePersonMediaCredit,
        watched: PersonWatchHistoryRail.WatchedTitle?,
        appearances: ScenePersonEpisodeAppearances?
    ) -> Entry? {
        // Specials (season 0) don't count: a person only in specials has nothing to complete.
        // Which credited episodes are specials is known once the series has watched episodes.
        if appearances?.onlySpecials == true { return nil }
        let specials = appearances?.specialsCount ?? 0
        // TMDB's episode count covers every role; the credited episodes when it has none.
        let personEpisodes = max(
            (credit.episodeCount ?? 0) - specials,
            (appearances?.episodes.count ?? 0) - specials,
            1
        )
        guard let watched else {
            return Entry(credit: credit, progress: 0, remainingEpisodes: personEpisodes, watchedEpisodes: 0)
        }
        // Marked watched as a whole: done, whatever TMDB says of the person's episodes (it
        // can't always be matched: Vixen credits a regular in both seasons, plus one episode).
        if watched.markedWhole {
            return Entry(credit: credit, progress: 1, remainingEpisodes: 0, watchedEpisodes: nil)
        }
        guard let seen = PersonWatchHistoryRail.watchedEpisodes(
            watched.episodeKeys,
            credit: credit,
            appearances: appearances,
            includingSpecials: false
        ) else {
            // Marked watched as a whole.
            return Entry(credit: credit, progress: 1, remainingEpisodes: 0, watchedEpisodes: nil)
        }
        let capped = min(seen, personEpisodes)
        return Entry(
            credit: credit,
            progress: Double(capped) / Double(personEpisodes),
            remainingEpisodes: personEpisodes - capped,
            watchedEpisodes: capped
        )
    }

    private static func dayKey(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        return formatter.string(from: date)
    }
}
