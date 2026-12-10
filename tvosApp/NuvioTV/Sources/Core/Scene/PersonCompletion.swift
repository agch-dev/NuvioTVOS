import Foundation

/// How much of a person's acting work the user has watched, for the progress on their page.
///
/// Two things are measured apart:
/// - **Completion**: every released movie or series the person acts in counts as one title, and
///   watching all of them earns the Completionist badge. A series counts in part: the share of
///   the person's episodes the user watched, so a guest spot is done with one episode and a
///   lead role takes the whole run.
/// - **Fan level** (Curious, Fan, Superfan): how much of the work that matters the user watched.
///   Each title weighs by the person's role in it (a lead 1, a supporting role 0.6, a cameo
///   0.25). The goal grows with the career, but only as its square root past `fanGoalBase`
///   points, so a long career asks for more than a short one and can still be mastered;
///   and Fan and Superfan also need a minimum of points from lead and supporting roles (about
///   three and eight leads), so watching the few titles of a short career doesn't make a
///   Superfan.
///
/// Talk shows, reality and news, and appearances as themselves (interviews, award shows), are
/// left out.
struct PersonCompletion: Equatable, Sendable {
    enum Level: Int, CaseIterable, Comparable, Sendable {
        case none, curious, fan, superfan

        /// The share of the fan goal from which the level is reached.
        var threshold: Double {
            switch self {
            case .none: return 0
            case .curious: return 0.25
            case .fan: return 0.5
            case .superfan: return 0.75
            }
        }

        /// The points from lead and supporting roles the level also needs.
        var minimumNotablePoints: Double {
            switch self {
            case .none, .curious: return 0
            case .fan: return 3
            case .superfan: return 8
            }
        }

        var next: Level? { Level(rawValue: rawValue + 1) }

        var title: String {
            switch self {
            case .none: return ""
            case .curious: return L10n.string("person_completion_level_curious", fallback: "Curious")
            case .fan: return L10n.string("person_completion_level_fan", fallback: "Fan")
            case .superfan: return L10n.string("person_completion_level_superfan", fallback: "Superfan")
            }
        }

        static func < (lhs: Level, rhs: Level) -> Bool { lhs.rawValue < rhs.rawValue }

        /// The levels shown on the progress bar, in order.
        static var milestones: [Level] { [.curious, .fan, .superfan] }

        static var completionistTitle: String {
            L10n.string("person_completion_level_completionist", fallback: "Completionist")
        }
    }

    /// How big the person's part in a title is, which sets how much the title weighs toward the
    /// fan level.
    enum Role: Int, Comparable, Sendable {
        case minor, supporting, lead

        var weight: Double {
            switch self {
            case .minor: return 0.25
            case .supporting: return 0.6
            case .lead: return 1
            }
        }

        /// Lead and supporting roles; cameos and guest spots aren't.
        var isNotable: Bool { self != .minor }

        /// A movie by the person's place in the cast: the top three lead, down to the ninth
        /// support. Unknown counts as a lead, as every title did before the cast order was read.
        static func movie(castOrder: Int?) -> Role {
            guard let castOrder else { return .lead }
            switch castOrder {
            case ..<3: return .lead
            case ..<9: return .supporting
            default: return .minor
            }
        }

        /// A series by how many episodes the person is in (TMDB has no cast order for them, nor
        /// the series' length): a season of a regular (8+) leads, a recurring role (3–7)
        /// supports, a guest spot (1–2) is minor.
        static func series(episodes: Int) -> Role {
            switch episodes {
            case 8...: return .lead
            case 3...: return .supporting
            default: return .minor
            }
        }

        static func < (lhs: Role, rhs: Role) -> Bool { lhs.rawValue < rhs.rawValue }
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
        var role: Role = .lead

        var isComplete: Bool { progress >= 1 }
        var points: Double { role.weight * progress }
    }

    /// Up to this many points the fan goal is the whole career; past it the goal grows as the
    /// square root: 35 points of work ask for 23, 80 for 35.
    static let fanGoalBase: Double = 15

    /// The counted titles, in the order of the person's credits.
    let entries: [Entry]

    // MARK: Completion

    var total: Int { entries.count }
    var watched: Double { entries.reduce(0) { $0 + $1.progress } }
    /// The share of titles watched, for the ring.
    var fraction: Double { total == 0 ? 0 : min(watched / Double(total), 1) }
    var hasProgress: Bool { watched > 0 }
    /// Everything watched: the Completionist badge.
    var isComplete: Bool { !entries.isEmpty && entries.allSatisfy(\.isComplete) }
    var titlesLeft: Int { entries.filter { !$0.isComplete }.count }

    // MARK: Fan level

    var points: Double { entries.reduce(0) { $0 + $1.points } }
    var notablePoints: Double { entries.filter(\.role.isNotable).reduce(0) { $0 + $1.points } }
    var fanGoal: Double { Self.fanGoal(totalWeight: entries.reduce(0) { $0 + $1.role.weight }) }

    static func fanGoal(totalWeight: Double) -> Double {
        totalWeight <= fanGoalBase ? totalWeight : fanGoalBase * (totalWeight / fanGoalBase).squareRoot()
    }
    /// The share of the fan goal reached, for the levels bar.
    var fanFraction: Double { fanGoal == 0 ? 0 : min(points / fanGoal, 1) }

    var level: Level { Self.level(points: points, notablePoints: notablePoints, goal: fanGoal) }

    /// The fewest more titles that reach the next level, the biggest roles first; nil at the
    /// top, or when the person's work can't get there (a short career is never a Superfan).
    var titlesToNextLevel: Int? {
        guard let next = level.next else { return nil }
        var points = points, notable = notablePoints, count = 0
        for entry in toComplete {
            let gain = entry.role.weight * (1 - entry.progress)
            points += gain
            if entry.role.isNotable { notable += gain }
            count += 1
            if Self.level(points: points, notablePoints: notable, goal: fanGoal) >= next { return count }
        }
        return nil
    }

    private static func level(points: Double, notablePoints: Double, goal: Double) -> Level {
        guard goal > 0 else { return .none }
        let share = points / goal + 1e-9
        return Level.allCases.last { share >= $0.threshold && notablePoints + 1e-9 >= $0.minimumNotablePoints } ?? .none
    }

    // MARK: What is left

    /// What is left, the biggest roles first, then the shortest: an unwatched movie weighs as
    /// two episodes, and a series as the person's episodes still to watch. Ties keep the
    /// credits' order.
    var toComplete: [Entry] {
        entries.enumerated()
            .filter { !$0.element.isComplete }
            .sorted { lhs, rhs in
                if lhs.element.role != rhs.element.role { return lhs.element.role > rhs.element.role }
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
                    return Entry(
                        credit: credit,
                        progress: title == nil ? 0 : 1,
                        remainingEpisodes: nil,
                        watchedEpisodes: nil,
                        role: .movie(castOrder: credit.castOrder)
                    )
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
        let role = Role.series(episodes: personEpisodes)
        guard let watched else {
            return Entry(credit: credit, progress: 0, remainingEpisodes: personEpisodes, watchedEpisodes: 0, role: role)
        }
        // Marked watched as a whole: done, whatever TMDB says of the person's episodes (it
        // can't always be matched: Vixen credits a regular in both seasons, plus one episode).
        if watched.markedWhole {
            return Entry(credit: credit, progress: 1, remainingEpisodes: 0, watchedEpisodes: nil, role: role)
        }
        guard let seen = PersonWatchHistoryRail.watchedEpisodes(
            watched.episodeKeys,
            credit: credit,
            appearances: appearances,
            includingSpecials: false
        ) else {
            // Marked watched as a whole.
            return Entry(credit: credit, progress: 1, remainingEpisodes: 0, watchedEpisodes: nil, role: role)
        }
        let capped = min(seen, personEpisodes)
        return Entry(
            credit: credit,
            progress: Double(capped) / Double(personEpisodes),
            remainingEpisodes: personEpisodes - capped,
            watchedEpisodes: capped,
            role: role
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
