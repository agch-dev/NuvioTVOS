import SwiftUI

/// Which series' "Episodes with…" page is open on a person's page, kept in the back stack so
/// Back from an episode's Details returns to the list, on the episode that was opened.
struct PersonEpisodesRoute: Equatable {
    let credit: ScenePersonMediaCredit
    /// The card it was opened from, which gets focus back when the list closes.
    let cardFocusID: String
    var focusedEpisodeKey: String?
}

/// The episodes of one series a person appears in, by season (like IMDb's episode credits).
/// Opened from a series card's long-press menu on the person's page.
struct PersonEpisodesView: View {
    let personName: String
    let route: PersonEpisodesRoute
    let onSelectEpisode: (NuvioVideo) -> Void
    /// Opens the series' Details on the episode with the stream picker up ("Choose Source
    /// Manually" in the long-press menu, as on the series page).
    var onPlayEpisodeManually: ((NuvioVideo) -> Void)? = nil
    let onBack: () -> Void

    @State private var episodes: PersonSeriesEpisodes?
    /// The series' full metadata (its episode guide and IDs), for the long-press menu's watched
    /// actions, which write the same rows as on the series page.
    @State private var seriesMeta: NuvioMeta?
    @State private var watchedKeys: Set<String> = []
    @State private var isLoading = true
    @FocusState private var focusedKey: String?
    @FocusState private var placeholderFocused: Bool
    @AppStorage(SettingsKey.amoled) private var amoled = false
    @AppStorage(SettingsKey.bodyColor) private var bodyColor = SettingsBackground.charcoal.rawValue
    @AppStorage(SettingsKey.smartStreamSelection) private var smartStreamSelection = false

    private var credit: ScenePersonMediaCredit { route.credit }

    /// The series as the watched store knows it: its full metadata once loaded, until then
    /// the card's (its TMDB ID).
    private var meta: NuvioMeta { seriesMeta ?? credit.asRelatedTitle.asMeta }

    var body: some View {
        ZStack(alignment: .top) {
            backdrop

            ScrollView {
                VStack(alignment: .leading, spacing: 44) {
                    header

                    if isLoading {
                        ProgressView()
                            .scaleEffect(1.6)
                            .frame(maxWidth: .infinity, minHeight: 260)
                    } else if let episodes {
                        ForEach(episodes.seasons) { season in
                            seasonRow(season)
                        }
                    } else {
                        Text(L10n.format(
                            "person_episodes_unknown",
                            fallback: "TMDB doesn't list which episodes of %1$@ %2$@ is in.",
                            credit.title,
                            personName
                        ))
                        .font(.system(size: 30, weight: .medium))
                        .foregroundColor(.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 260)
                        .padding(.horizontal, 80)
                    }
                }
                .padding(.bottom, 80)
            }
            .focusSection()

            if isLoading || episodes == nil {
                placeholderFocusAnchor
            }
        }
        .ignoresSafeArea(edges: .top)
        .onExitCommand(perform: onBack)
        .task(id: credit.tmdbId) {
            isLoading = true
            refreshWatchedKeys()
            let loaded = await PersonSeriesEpisodes.load(credit: credit)
            guard !Task.isCancelled else { return }
            episodes = loaded
            isLoading = false
            let keys = loaded?.seasons.flatMap(\.episodes).map(PersonSeriesEpisodes.key) ?? []
            if let wanted = route.focusedEpisodeKey, keys.contains(wanted) {
                focusedKey = wanted
            } else {
                focusedKey = keys.first
            }
        }
        .task(id: credit.tmdbId) {
            let title = credit.asRelatedTitle
            let loaded = try? await CinemetaCatalogRepository().getMetadata(id: title.id, type: title.type)
            guard !Task.isCancelled, let loaded else { return }
            seriesMeta = loaded
            refreshWatchedKeys()
        }
        .onReceive(NotificationCenter.default.publisher(for: WatchedStore.changedNotification).receive(on: RunLoop.main)) { _ in
            refreshWatchedKeys()
        }
    }

    /// Watched episodes matched by TMDB ID, and by the series' own IDs once its metadata is in
    /// (a mark made here is stored under those).
    private func refreshWatchedKeys() {
        var keys = PersonWatchHistoryRail.watchedEpisodeKeys(
            seriesTmdbId: credit.tmdbId,
            in: WatchedStore.visibleItems()
        )
        keys.formUnion(WatchedStore.watchedEpisodeKeys(meta: meta))
        watchedKeys = keys
    }

    // MARK: - Watched actions (the series page's episode menu)

    /// Every episode of a season from the series' guide, or the listed ones until it is in.
    private func guideEpisodes(season: Int) -> [NuvioVideo] {
        let fromGuide = (seriesMeta?.videos ?? []).filter { $0.season == season }
        if !fromGuide.isEmpty { return fromGuide }
        return episodes?.seasons.first { $0.number == season }?.episodes ?? []
    }

    private func isSeasonWatched(_ season: Int) -> Bool {
        let all = guideEpisodes(season: season)
        return !all.isEmpty && all.allSatisfy { watchedKeys.contains(PersonSeriesEpisodes.key($0)) }
    }

    private func toggleWatched(_ video: NuvioVideo) {
        let meta = meta
        let isWatched = watchedKeys.contains(PersonSeriesEpisodes.key(video))
        AniListScrobbler.markEpisode(meta: meta, video: video, watched: !isWatched)
        _ = WatchedStore.toggleEpisode(meta: meta, season: video.season, episode: video.episode)
        refreshWatchedKeys()
    }

    private func markWatchedUpTo(_ video: NuvioVideo) {
        let meta = meta
        AniListScrobbler.markEpisode(meta: meta, video: video, watched: true)
        WatchedStore.markWatchedUpTo(meta: meta, season: video.season, episode: video.episode)
        refreshWatchedKeys()
    }

    private func toggleSeasonWatched(_ season: Int) {
        let meta = meta
        let videos = guideEpisodes(season: season)
        let watched = !isSeasonWatched(season)
        AniListScrobbler.markSeason(meta: meta, videos: videos, watched: watched)
        WatchedStore.setSeasonWatched(
            meta: meta,
            season: season,
            episodes: videos.map(\.episode),
            isWatched: watched
        )
        refreshWatchedKeys()
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.format("person_episodes_with", fallback: "Episodes with %@", personName))
                .font(.system(size: 32, weight: .medium))
                .foregroundColor(.white.opacity(0.72))

            Text(credit.title)
                .font(.system(size: 64, weight: .bold))
                .foregroundColor(.white)
                .lineLimit(2)

            let meta = headerMeta
            if !meta.isEmpty {
                Text(meta)
                    .font(.system(size: 26, weight: .regular))
                    .foregroundColor(.white.opacity(0.68))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 80)
        .padding(.top, 72)
        .frame(maxWidth: .infinity, minHeight: 300, alignment: .bottomLeading)
    }

    /// "Bobby Nash · 14 episodes · 3 watched"
    private var headerMeta: String {
        var parts: [String] = []
        if let character = credit.character, !character.isEmpty {
            parts.append(character)
        }
        if let episodes {
            let all = episodes.seasons.flatMap(\.episodes)
            parts.append(L10n.format("person_episodes_count", fallback: "%d episodes", all.count))
            let watched = all.filter { watchedKeys.contains(PersonSeriesEpisodes.key($0)) }.count
            if watched > 0 {
                parts.append(L10n.format("person_episodes_watched_count", fallback: "%d watched", watched))
            }
        }
        return parts.joined(separator: "  ·  ")
    }

    // MARK: - Seasons

    private func seasonRow(_ season: PersonSeriesEpisodes.Season) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(seasonTitle(season.number))
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundColor(.white.opacity(0.92))
                Text(season.isRegular
                     ? L10n.string("person_episodes_regular", fallback: "Main cast")
                     : L10n.format("person_episodes_count", fallback: "%d episodes", season.episodes.count))
                    .font(.system(size: 24, weight: .medium))
                    .foregroundColor(.white.opacity(0.5))
            }
            .padding(.horizontal, 80)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: PersonEpisodeCard.gap) {
                    ForEach(season.episodes) { video in
                        let key = PersonSeriesEpisodes.key(video)
                        PersonEpisodeCard(
                            video: video,
                            isWatched: watchedKeys.contains(key),
                            isSeasonWatched: isSeasonWatched(video.season),
                            onSelect: { onSelectEpisode(video) },
                            onPlayManually: smartStreamSelection
                                ? onPlayEpisodeManually.map { play in { play(video) } }
                                : nil,
                            onToggleWatched: { toggleWatched(video) },
                            onMarkWatchedUpTo: { markWatchedUpTo(video) },
                            onToggleSeasonWatched: { toggleSeasonWatched(video.season) }
                        )
                        .focused($focusedKey, equals: key)
                    }
                }
                .padding(.horizontal, 80)
                .padding(.vertical, 14)
            }
            .scrollClipDisabledIfAvailable()
        }
    }

    private func seasonTitle(_ number: Int) -> String {
        number == 0
            ? L10n.string("person_episodes_specials", fallback: "Specials")
            : L10n.format("person_episodes_season", fallback: "Season %d", number)
    }

    // MARK: - Chrome

    private var backdrop: some View {
        let backdropColor = Color.nuvioBackground(amoled: amoled, body: bodyColor)
        return ZStack(alignment: .top) {
            backdropColor.ignoresSafeArea()

            if let backdropURL = credit.backdropURL {
                ZStack {
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: 560)
                        .overlay {
                            AsyncImage(url: backdropURL) { phase in
                                if case .success(let image) = phase {
                                    image.resizable().scaledToFill()
                                }
                            }
                        }
                        .clipped()
                        .blur(radius: 8, opaque: true)

                    LinearGradient(
                        stops: [
                            .init(color: backdropColor.opacity(0.92), location: 0),
                            .init(color: backdropColor.opacity(0.55), location: 0.55),
                            .init(color: .clear, location: 1)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )

                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: backdropColor.opacity(0.85), location: 0.7),
                            .init(color: backdropColor, location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: 560)
                .clipped()
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var placeholderFocusAnchor: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .focusable(true)
            .focused($placeholderFocused)
            .focusEffectDisabledIfAvailable()
            .onAppear {
                DispatchQueue.main.async { placeholderFocused = true }
            }
    }
}

/// A landscape episode card: still, watched mark, number and name, air date and overview.
private struct PersonEpisodeCard: View {
    static let width: CGFloat = 400
    static let height: CGFloat = 225
    static let gap: CGFloat = 36

    let video: NuvioVideo
    let isWatched: Bool
    let isSeasonWatched: Bool
    let onSelect: () -> Void
    let onPlayManually: (() -> Void)?
    let onToggleWatched: () -> Void
    let onMarkWatchedUpTo: () -> Void
    let onToggleSeasonWatched: () -> Void

    @FocusState private var isFocused: Bool
    @AppStorage(SettingsKey.smoothFocus) private var smoothFocus = true
    @AppStorage(SettingsKey.focusHighlighter) private var focusHighlighter = false
    @AppStorage(SettingsKey.cardCornerRadius) private var cardCornerRadiusSetting = AppCardStyle.defaultCornerRadiusRaw
    @AppStorage(SettingsKey.liquidGlassCards) private var liquidGlassCards = true

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: AppCardStyle.cornerRadius(for: cardCornerRadiusSetting, fallback: 16), style: .continuous)
    }

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack(alignment: .topTrailing) {
                    shape.fill(Color.white.opacity(0.08))
                    if let thumbnail = video.thumbnail, let url = URL(string: thumbnail) {
                        AsyncImage(url: url) { phase in
                            if case .success(let image) = phase {
                                image.resizable().scaledToFill()
                            }
                        }
                        .frame(width: Self.width, height: Self.height)
                        .clipped()
                    } else {
                        Image(systemName: "tv")
                            .font(.system(size: 44, weight: .medium))
                            .foregroundColor(.white.opacity(0.4))
                            .frame(width: Self.width, height: Self.height)
                    }
                    if isWatched {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 30, weight: .semibold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.black.opacity(0.55))
                            .padding(12)
                    }
                }
                .frame(width: Self.width, height: Self.height)
                .clipShape(shape)
                .modifier(
                    LiquidGlassCardModifier(
                        cornerRadius: AppCardStyle.cornerRadius(for: cardCornerRadiusSetting, fallback: 16),
                        isFocused: isFocused,
                        isEnabled: liquidGlassCards,
                        coveredByArtwork: true
                    )
                )
                .overlay(
                    shape.stroke(
                        isFocused ? AppFocusOutline.color : .clear,
                        lineWidth: focusHighlighter ? AppFocusOutline.emphasizedWidth : AppFocusOutline.width
                    )
                )
                .shadow(color: .black.opacity(isFocused ? 0.5 : 0), radius: isFocused ? 16 : 0)

                VStack(alignment: .leading, spacing: 4) {
                    MarqueeText(
                        "\(video.episode). \(video.title)",
                        size: 22,
                        weight: .semibold,
                        color: isFocused ? .white : .white.opacity(0.82),
                        isActive: isFocused
                    )
                    if let airDate = Self.airDate(video.released) {
                        Text(airDate)
                            .font(.system(size: 17, weight: .medium))
                            .foregroundColor(.white.opacity(0.48))
                    }
                    if let overview = video.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.system(size: 17, weight: .regular))
                            .foregroundColor(.white.opacity(isFocused ? 0.72 : 0.5))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(width: Self.width, alignment: .leading)
            }
        }
        .buttonStyle(PosterCardButtonStyle())
        .focused($isFocused)
        .focusEffectDisabledIfAvailable()
        .scaleEffect(isFocused ? 1.05 : 1)
        .animation(
            smoothFocus
                ? (AppleTVCapability.current.supportsLiquidGlass
                    ? .spring(response: 0.28, dampingFraction: 0.75)
                    : .easeOut(duration: 0.14))
                : nil,
            value: isFocused
        )
        .zIndex(isFocused ? 1 : 0)
        // The series page's episode menu (`TvEpisodeCard`), with the same entries.
        .contextMenu {
            if let onPlayManually {
                Button {
                    performAfterMenuDismissal(onPlayManually)
                } label: {
                    Label(
                        L10n.string("action_select_stream_manually", fallback: "Choose Source Manually"),
                        systemImage: "list.bullet"
                    )
                }
            }

            Button {
                performAfterMenuDismissal(onToggleWatched)
            } label: {
                Label(
                    isWatched
                        ? L10n.string("details_mark_as_unwatched", fallback: "Mark as unwatched")
                        : L10n.string("details_mark_as_watched", fallback: "Mark as watched"),
                    systemImage: isWatched ? "eye.slash.fill" : "eye.fill"
                )
            }

            Button {
                performAfterMenuDismissal(onMarkWatchedUpTo)
            } label: {
                Label(
                    L10n.string("details_mark_up_to_this_point_as_watched", fallback: "Mark up to this point as watched"),
                    systemImage: "checklist.checked"
                )
            }

            Button {
                performAfterMenuDismissal(onToggleSeasonWatched)
            } label: {
                Label(
                    isSeasonWatched
                        ? L10n.string("details_mark_season_as_unwatched", fallback: "Mark season as unwatched")
                        : L10n.string("details_mark_season_as_watched", fallback: "Mark season as watched"),
                    systemImage: isSeasonWatched ? "eye.slash" : "eye"
                )
            }
        }
    }

    /// Runs after the menu has closed, as on the series page: changing the watched store while
    /// the menu's presentation is still settling makes SwiftUI warn about it.
    private func performAfterMenuDismissal(_ action: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: action)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter
    }()

    /// "Mar 3, 2019" from TMDB's plain air date.
    private static func airDate(_ released: String?) -> String? {
        guard let day = CalendarDay(iso: released) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        guard let date = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day)) else {
            return nil
        }
        return dateFormatter.string(from: date)
    }
}
