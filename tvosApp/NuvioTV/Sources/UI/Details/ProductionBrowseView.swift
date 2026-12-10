import SwiftUI

/// Full catalog of titles from a production company or network.
struct ProductionBrowseView: View {
    let company: MetaCompany
    let onSelect: (RelatedTitle) -> Void
    let onBack: () -> Void

    @State private var titles: [RelatedTitle] = []
    @State private var networkBrowse: TmdbNetworkBrowseData?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @AppStorage(SettingsKey.amoled) private var amoled = false
    @AppStorage(SettingsKey.bodyColor) private var bodyColor = SettingsBackground.charcoal.rawValue

    var body: some View {
        ZStack {
            Color.nuvioBackground(amoled: amoled, body: bodyColor)
                .ignoresSafeArea()

            CompanyBrowseContent(
                company: company,
                data: networkBrowse,
                providedRails: company.kind == .network ? (networkBrowse?.rails ?? []) : productionRails,
                fallbackTitles: titles,
                isLoading: isLoading,
                errorMessage: errorMessage,
                onSelect: onSelect
            )

        }
        .onExitCommand(perform: onBack)
        .task(id: company.id) {
            await load()
        }
    }

    private var productionRails: [TmdbNetworkBrowseRail] {
        let series = titles.filter { $0.type == "series" }
        let movies = titles.filter { $0.type == "movie" }
        var rails: [TmdbNetworkBrowseRail] = []
        if !series.isEmpty {
            rails.append(TmdbNetworkBrowseRail(id: "series", title: L10n.string("details_series_popular", fallback: "Series • Popular"), items: series))
        }
        if !movies.isEmpty {
            rails.append(TmdbNetworkBrowseRail(id: "movies", title: L10n.string("details_movies_popular", fallback: "Movies • Popular"), items: movies))
        }
        if rails.isEmpty && !titles.isEmpty {
            rails.append(TmdbNetworkBrowseRail(id: "titles", title: L10n.string("details_titles_popular", fallback: "Titles • Popular"), items: titles))
        }
        return rails
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        networkBrowse = nil
        let results: [RelatedTitle]
        if company.kind == .network {
            let browse = await TmdbDetailsService.fetchNetworkBrowse(company: company)
            networkBrowse = browse
            if let browse, !browse.rails.isEmpty {
                results = browse.rails.flatMap(\.items)
            } else {
                results = await TmdbDetailsService.discoverTitles(company: company)
            }
        } else {
            results = await TmdbDetailsService.discoverTitles(company: company)
        }
        titles = results
        isLoading = false
    }
}

/// Company catalog presentation matching the Android TV layout: a cinematic
/// identity hero followed by horizontally scrolling title rails.
private struct CompanyBrowseContent: View {
    let company: MetaCompany
    let data: TmdbNetworkBrowseData?
    let providedRails: [TmdbNetworkBrowseRail]
    let fallbackTitles: [RelatedTitle]
    let isLoading: Bool
    let errorMessage: String?
    let onSelect: (RelatedTitle) -> Void

    @FocusState private var placeholderFocused: Bool
    @State private var scrollOffset: CGFloat = 0
    /// tvOS doesn't scroll the page: Core Animation moves it to the rail focus is in.
    @State private var railTops = TVScrollTops()
    @AppStorage(SettingsKey.amoled) private var amoled = false
    @AppStorage(SettingsKey.bodyColor) private var bodyColor = SettingsBackground.charcoal.rawValue

    private var displayName: String { data?.name ?? company.name }
    private var logoURL: String? { data?.logoURL ?? company.logoURL }
    private var usesWhiteLogo: Bool {
        company.kind == .network && displayName.localizedCaseInsensitiveContains("apple")
    }

    private var rails: [TmdbNetworkBrowseRail] {
        if !providedRails.isEmpty { return providedRails }
        guard !fallbackTitles.isEmpty else { return [] }
        return [TmdbNetworkBrowseRail(
            id: "popular",
            title: company.kind == .network
                ? L10n.string("details_series_popular", fallback: "Series • Popular")
                : L10n.string("details_titles_popular", fallback: "Titles • Popular"),
            items: fallbackTitles
        )]
    }

    private var backdropURL: URL? {
        guard let item = rails.first?.items.first,
              let string = item.backdropURL ?? item.posterURL else { return nil }
        return URL(string: string)
    }

    private var scrollShadowProgress: CGFloat {
        min(max(scrollOffset / CompanyBrowseScrollTracker.shadowDistance, 0), 1)
    }

    var body: some View {
        ZStack(alignment: .top) {
            backdrop

            Color.black
                .opacity(0.78 * scrollShadowProgress)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            ScrollView {
                VStack(alignment: .leading, spacing: 34) {
                    GeometryReader { geometry in
                        Color.clear
                            .preference(
                                key: CompanyBrowseScrollOffsetKey.self,
                                value: geometry.frame(in: .named("company-browse-scroll")).minY
                            )
                    }
                    .frame(height: 0)

                    hero

                    if isLoading {
                        ProgressView()
                            .scaleEffect(1.6)
                            .frame(maxWidth: .infinity, minHeight: 260)
                    } else if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 30, weight: .medium))
                            .foregroundColor(.white.opacity(0.7))
                            .frame(maxWidth: .infinity, minHeight: 260)
                    } else if rails.isEmpty {
                        Text(L10n.format("details_no_titles_found_for", fallback: "No titles found for %@", displayName))
                            .font(.system(size: 30, weight: .medium))
                            .foregroundColor(.white.opacity(0.7))
                            .frame(maxWidth: .infinity, minHeight: 260)
                    } else {
                        ForEach(rails) { rail in
                            NetworkBrowseRail(
                                rail: rail,
                                movesByCA: true,
                                onFocusRail: {
                                    railTops.move(to: rail.id, margin: TVBrowsePageMove.margin, toTop: rail.id == rails.first?.id)
                                },
                                onSelect: onSelect
                            )
                            .equatable()
                            .modifier(TVScrollTopReader(key: rail.id, tops: railTops, space: "company-browse-content"))
                        }
                    }
                }
                .padding(.bottom, 70)
                .background {
                    TVScrollViewFinder(box: railTops.scrollBox)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                    TVScrollLock(locked: true)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                }
                .coordinateSpace(name: "company-browse-content")
            }
            .focusSection()
            .coordinateSpace(name: "company-browse-scroll")
            .modifier(CompanyBrowseScrollTracker(offset: $scrollOffset))

            CompanyBrowseScrollTransitionShadow(progress: scrollShadowProgress)

            if isLoading || rails.isEmpty {
                placeholderFocusAnchor
            }
        }
        .ignoresSafeArea(edges: .top)
    }

    private var backdrop: some View {
        let backdropColor = Color.nuvioBackground(amoled: amoled, body: bodyColor)

        return ZStack {
            if let backdropURL {
                AsyncImage(url: backdropURL) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .scaledToFill()
                    }
                }
                // Match TvDetailsBackdrop: the artwork fills the entire
                // screen layer, so its crop starts at the same vertical point
                // instead of being constrained to the hero's shorter frame.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            } else {
                backdropColor
            }

            GeometryReader { proxy in
                LinearGradient(
                    stops: [
                        .init(color: backdropColor.opacity(0.95), location: 0),
                        .init(color: backdropColor.opacity(0.86), location: 0.25),
                        .init(color: backdropColor.opacity(0.64), location: 0.50),
                        .init(color: backdropColor.opacity(0.34), location: 0.70),
                        .init(color: backdropColor.opacity(0.10), location: 0.88),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: proxy.size.width * 0.76)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var hero: some View {
        HStack(alignment: .bottom, spacing: 50) {
            VStack(alignment: .leading, spacing: 12) {
                Text(company.kind == .network
                     ? L10n.string("tmdb_entity_kind_network", fallback: "Network")
                     : L10n.string("details_production", fallback: "Production"))
                    .font(.system(size: 32, weight: .medium))
                    .foregroundColor(.white.opacity(0.72))

                Text(displayName)
                    .font(.system(size: 64, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(2)

                let location = [data?.headquarters, data?.originCountry]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: ", ")
                if !location.isEmpty {
                    Text(location)
                        .font(.system(size: 30, weight: .regular))
                        .foregroundColor(.white.opacity(0.72))
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 20)

            if let logoURL, let url = URL(string: logoURL) {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        if usesWhiteLogo {
                            image
                                .renderingMode(.template)
                                .resizable()
                                .foregroundColor(.white)
                                .scaledToFit()
                        } else {
                            image
                                .resizable()
                                .scaledToFit()
                        }
                    } else {
                        Text(displayName)
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundColor(.white)
                    }
                }
                .frame(width: 520, height: 190)
            }
        }
        .padding(.horizontal, 80)
        .padding(.top, 72)
        .frame(maxWidth: .infinity, minHeight: 390, alignment: .bottom)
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

/// How far below the top of the screen a browse page's rail starts once the page moved to it
/// (the first rail: the page at its top, with its heading).
private enum TVBrowsePageMove {
    static let margin: CGFloat = 60
}

private struct CompanyBrowseScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct CompanyBrowseScrollTracker: ViewModifier {
    @Binding var offset: CGFloat

    /// The shadow is full past this far down; scrolling further changes nothing on screen.
    static let shadowDistance: CGFloat = 120

    /// The offset the page keeps: within the shadow's range, in steps of 4 points. Every point
    /// of scrolling used to redraw the whole page, all its rails and cards with it, on every
    /// frame of every scroll.
    static func kept(_ offset: CGFloat) -> CGFloat {
        let clamped = min(max(0, offset), shadowDistance)
        return (clamped / 4).rounded() * 4
    }

    func body(content: Content) -> some View {
        if #available(tvOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geometry in
                Self.kept(geometry.contentOffset.y)
            } action: { _, newOffset in
                if offset != newOffset { offset = newOffset }
            }
        } else {
            content.onPreferenceChange(CompanyBrowseScrollOffsetKey.self) { minY in
                let kept = Self.kept(-minY)
                if offset != kept { offset = kept }
            }
        }
    }
}

private struct CompanyBrowseScrollTransitionShadow: View {
    let progress: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [
                    .black.opacity(0.34 * progress),
                    .black.opacity(0.12 * progress),
                    .clear
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 72)

            Spacer(minLength: 0)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

struct NetworkBrowseRail: View, Equatable {
    let rail: TmdbNetworkBrowseRail
    var externalFocus: FocusState<String?>.Binding? = nil
    /// Names under the posters even with poster labels off (an AniList voice actor's roles).
    var alwaysShowLabels = false
    /// tvOS doesn't scroll the rail: Core Animation moves the focused card under the title.
    var movesByCA = false
    /// Focus came to one of the rail's cards.
    var onFocusRail: (() -> Void)? = nil
    /// An extra long-press entry for a card ("Episodes with <person>" on a person's page).
    var menuAction: ((RelatedTitle) -> TitleMenuExtraAction?)? = nil
    /// The card whose watched mark is being updated (a spinner in place of its mark).
    var updatingFocusID: String? = nil
    let onSelect: (RelatedTitle) -> Void

    @State private var focusedIndex = 0
    @AppStorage(SettingsKey.smoothFocus) private var smoothFocus = true
    @Environment(\.cardAppearance) private var cardAppearance
    private var cardSizeScale: CGFloat { cardAppearance.sizeScale }

    /// What the rail shows; `onSelect` is left out (closures can't be compared), so the page
    /// redrawing (loading, its scroll shadow) no longer rebuilds every card of every rail.
    static func == (lhs: NetworkBrowseRail, rhs: NetworkBrowseRail) -> Bool {
        lhs.rail == rhs.rail
            && (lhs.externalFocus == nil) == (rhs.externalFocus == nil)
            && lhs.alwaysShowLabels == rhs.alwaysShowLabels
            && lhs.movesByCA == rhs.movesByCA
            && lhs.updatingFocusID == rhs.updatingFocusID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(rail.title)
                .font(.system(size: 34, weight: .semibold))
                .foregroundColor(.white.opacity(0.92))
                .padding(.horizontal, 80)

            if movesByCA {
                TVCAStrip(
                    index: focusedIndex,
                    step: TmdbBrowseGridMetrics.scaledWidth(cardSizeScale) + TmdbBrowseGridMetrics.posterGap,
                    animated: smoothFocus
                ) {
                    // Lazy, as below.
                    LazyHStack(alignment: .top, spacing: TmdbBrowseGridMetrics.posterGap) {
                        ForEach(Array(rail.items.enumerated()), id: \.element.id) { index, title in
                            ProductionBrowseCard(
                                title: title,
                                alwaysShowLabels: alwaysShowLabels,
                                externalFocus: externalFocus,
                                isUpdating: updatingFocusID == title.focusID,
                                onFocus: {
                                    if focusedIndex != index { focusedIndex = index }
                                    onFocusRail?()
                                },
                                menuAction: menuAction?(title),
                                onSelect: {
                                    onSelect(title)
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 80)
                    .padding(.vertical, 12)
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    // Lazy: an actor's rail can hold well over a hundred titles, and all their cards
                    // were built at once as the page opened (more than a second on an Apple TV 4K).
                    LazyHStack(alignment: .top, spacing: TmdbBrowseGridMetrics.posterGap) {
                        ForEach(rail.items) { title in
                            ProductionBrowseCard(
                                title: title,
                                alwaysShowLabels: alwaysShowLabels,
                                externalFocus: externalFocus,
                                isUpdating: updatingFocusID == title.focusID,
                                menuAction: menuAction?(title),
                                onSelect: {
                                    onSelect(title)
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 80)
                    .padding(.vertical, 12)
                }
                .scrollClipDisabledIfAvailable()
            }
        }
    }
}

/// Movies and series associated with a TMDB actor, director, or creator.
struct PersonBrowseView: View {
    let person: TmdbPersonMetadata
    let onSelect: (RelatedTitle) -> Void
    /// An episode picked on the "Episodes with…" page, with that page's state to come back to.
    let onSelectEpisode: (RelatedTitle, NuvioVideo, PersonEpisodesRoute) -> Void
    /// The same, with the stream picker raised on the episode ("Choose Source Manually").
    let onPlayEpisodeManually: (RelatedTitle, NuvioVideo, PersonEpisodesRoute) -> Void
    let onBack: () -> Void

    /// The "Episodes with…" page of one of the person's series, shown over their page.
    @State private var episodesRoute: PersonEpisodesRoute?

    @State private var detail: ScenePersonDetail? = nil
    /// Made once from `detail`: as a computed property it was made again (every title mapped)
    /// several times on every redraw.
    @State private var rails: [TmdbNetworkBrowseRail] = []
    /// How much of the person's acting work the user watched (TMDB people only).
    @State private var completion: PersonCompletion? = nil
    /// The focused card while the page catches up with a watched mark (it shows a spinner).
    @State private var updatingCardID: String? = nil
    /// An AniList title's voice actor or character, from AniList instead of TMDB.
    @State private var aniListPage: AniListPeople.Page? = nil
    @State private var isLoading = true
    @State private var scrollOffset: CGFloat = 0
    /// tvOS doesn't scroll the page: Core Animation moves it to the rail focus is in.
    @State private var railTops = TVScrollTops()
    @FocusState private var focusedCardID: String?
    @FocusState private var placeholderFocused: Bool
    @AppStorage(SettingsKey.amoled) private var amoled = false
    @AppStorage(SettingsKey.bodyColor) private var bodyColor = SettingsBackground.charcoal.rawValue

    init(
        person: TmdbPersonMetadata,
        initialEpisodesRoute: PersonEpisodesRoute? = nil,
        onSelect: @escaping (RelatedTitle) -> Void,
        onSelectEpisode: @escaping (RelatedTitle, NuvioVideo, PersonEpisodesRoute) -> Void,
        onPlayEpisodeManually: @escaping (RelatedTitle, NuvioVideo, PersonEpisodesRoute) -> Void,
        onBack: @escaping () -> Void
    ) {
        self.person = person
        self.onSelect = onSelect
        self.onSelectEpisode = onSelectEpisode
        self.onPlayEpisodeManually = onPlayEpisodeManually
        self.onBack = onBack
        _episodesRoute = State(initialValue: initialEpisodesRoute)
    }

    private var displayName: String { detail?.name ?? AniListPeople.name(for: person) ?? person.name }

    /// "Episodes with <person>" for a series TMDB has credit IDs for (not AniList's people,
    /// nor movies: the person is simply in them).
    private func episodesMenuAction(for title: RelatedTitle) -> TitleMenuExtraAction? {
        guard title.type == "series", !person.hasAniListPage,
              let credit = detail?.series.first(where: { "tmdb:\($0.tmdbId)" == title.id }),
              credit.creditIDs?.isEmpty == false else {
            return nil
        }
        let focusID = title.focusID
        return TitleMenuExtraAction(
            title: L10n.format("person_episodes_with", fallback: "Episodes with %@", displayName),
            systemImage: "person.crop.rectangle.stack",
            perform: {
                episodesRoute = PersonEpisodesRoute(credit: credit, cardFocusID: focusID)
            }
        )
    }

    private func closeEpisodes() {
        let cardID = episodesRoute?.cardFocusID
        episodesRoute = nil
        DispatchQueue.main.async { focusedCardID = cardID }
    }

    private static func makeRails(
        from detail: ScenePersonDetail?
    ) async -> (rails: [TmdbNetworkBrowseRail], completion: PersonCompletion?) {
        guard let detail else { return ([], nil) }
        let watchedItems = await PersonWatchHistoryRail.resolvingTmdbIds(WatchedStore.visibleItems(), for: detail)
        let appearances = await PersonWatchHistoryRail.loadAppearances(from: detail, watchedItems: watchedItems)
        let completion = PersonCompletion.make(from: detail, watchedItems: watchedItems, appearances: appearances)
        var list: [TmdbNetworkBrowseRail] = []
        if let history = PersonWatchHistoryRail.make(
            from: detail,
            watchedItems: watchedItems,
            appearances: appearances,
            completion: completion
        ) {
            list.append(history)
        }
        if !detail.movies.isEmpty {
            list.append(
                TmdbNetworkBrowseRail(
                    id: "movies",
                    title: PersonCompletionRail.creditsTitle(
                        L10n.format("details_movies_count", fallback: "Movies • %d", detail.movies.count),
                        credits: detail.movies,
                        completion: completion
                    ),
                    items: detail.movies.map { $0.relatedTitle(completion: completion?.progress(of: $0)) }
                )
            )
        }
        if !detail.series.isEmpty {
            list.append(
                TmdbNetworkBrowseRail(
                    id: "series",
                    title: PersonCompletionRail.creditsTitle(
                        L10n.format("details_series_count", fallback: "Series • %d", detail.series.count),
                        credits: detail.series,
                        completion: completion
                    ),
                    items: detail.series.map { $0.relatedTitle(completion: completion?.progress(of: $0)) }
                )
            )
        }
        // Last, after everything the person made: what is left to watch.
        if let completion, let rail = PersonCompletionRail.make(from: completion) {
            list.append(rail)
        }
        return (list, completion)
    }

    private var backdropURL: URL? {
        if let aniListBackdrop = aniListPage?.backdropURL { return aniListBackdrop }
        let movieBackdrop = detail?.movies.compactMap(\.backdropURL).first
        let seriesBackdrop = detail?.series.compactMap(\.backdropURL).first
        return movieBackdrop ?? seriesBackdrop
    }

    private var scrollShadowProgress: CGFloat {
        min(max(scrollOffset / CompanyBrowseScrollTracker.shadowDistance, 0), 1)
    }

    var body: some View {
        if let route = episodesRoute {
            PersonEpisodesView(
                personName: displayName,
                route: route,
                onSelectEpisode: { video in
                    var current = route
                    current.focusedEpisodeKey = PersonSeriesEpisodes.key(video)
                    episodesRoute = current
                    onSelectEpisode(route.credit.asRelatedTitle, video, current)
                },
                onPlayEpisodeManually: { video in
                    var current = route
                    current.focusedEpisodeKey = PersonSeriesEpisodes.key(video)
                    episodesRoute = current
                    onPlayEpisodeManually(route.credit.asRelatedTitle, video, current)
                },
                onBack: closeEpisodes
            )
            .transition(.opacity)
            .task(id: person.id) { await loadPerson() }
        } else {
            personPage
        }
    }

    private var personPage: some View {
        ZStack(alignment: .top) {
            backdrop

            Color.black
                .opacity(0.78 * scrollShadowProgress)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            ScrollView {
                VStack(alignment: .leading, spacing: 34) {
                    GeometryReader { geometry in
                        Color.clear
                            .preference(
                                key: CompanyBrowseScrollOffsetKey.self,
                                value: geometry.frame(in: .named("person-browse-scroll")).minY
                            )
                    }
                    .frame(height: 0)

                    hero

                    if isLoading {
                        ProgressView()
                            .scaleEffect(1.6)
                            .frame(maxWidth: .infinity, minHeight: 260)
                    } else if rails.isEmpty {
                        Text(L10n.format("details_no_titles_found_for_person", fallback: "No movies or series found for %@", displayName))
                            .font(.system(size: 30, weight: .medium))
                            .foregroundColor(.white.opacity(0.7))
                            .frame(maxWidth: .infinity, minHeight: 260)
                    } else {
                        ForEach(rails) { rail in
                            NetworkBrowseRail(
                                rail: rail,
                                externalFocus: $focusedCardID,
                                // Whom the voice actor plays in each title; whom the actor
                                // played in the titles the user watched.
                                alwaysShowLabels: person.hasAniListPage
                                    || rail.id == PersonWatchHistoryRail.railID
                                    || rail.id == PersonCompletionRail.railID,
                                movesByCA: true,
                                onFocusRail: {
                                    railTops.move(to: rail.id, margin: TVBrowsePageMove.margin, toTop: rail.id == rails.first?.id)
                                },
                                menuAction: rail.id == "movies" ? nil : { episodesMenuAction(for: $0) },
                                updatingFocusID: rail.items.contains { $0.focusID == updatingCardID } ? updatingCardID : nil,
                                onSelect: onSelect
                            )
                            .equatable()
                            .modifier(TVScrollTopReader(key: rail.id, tops: railTops, space: "person-browse-content"))
                        }
                    }
                }
                .padding(.bottom, 70)
                .background {
                    TVScrollViewFinder(box: railTops.scrollBox)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                    TVScrollLock(locked: true)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                }
                .coordinateSpace(name: "person-browse-content")
            }
            .focusSection()
            .coordinateSpace(name: "person-browse-scroll")
            .modifier(CompanyBrowseScrollTracker(offset: $scrollOffset))

            CompanyBrowseScrollTransitionShadow(progress: scrollShadowProgress)

            if isLoading || rails.isEmpty {
                placeholderFocusAnchor
            }
        }
        .defaultFocusIfAvailable($focusedCardID, rails.first?.items.first?.focusID)
        .onChange(of: rails.first?.items.first?.focusID) { _, newFirstID in
            if focusedCardID == nil, let newFirstID {
                focusedCardID = newFirstID
            }
        }
        .ignoresSafeArea(edges: .top)
        .onExitCommand(perform: onBack)
        .task(id: person.id) { await loadPerson() }
        // A title marked watched (here, or on a Details page opened from here) moves the
        // progress, "From your history" and "To complete". Also runs when the page comes back.
        .task(id: WatchedBadgeSignals.shared.generation) { await refreshWatched() }
    }

    /// Makes the rails and the progress again from the watched store, the person's credits
    /// kept. Waits a moment first: a sync marks many titles in a burst, each bumping the signal.
    private func refreshWatched() async {
        guard let loaded = detail, !person.hasAniListPage, !isLoading else { return }
        // The card just marked from its menu keeps focus: it shows a spinner meanwhile.
        withAnimation(.easeOut(duration: 0.15)) { updatingCardID = focusedCardID }
        try? await Task.sleep(for: .milliseconds(250))
        // A newer change took over (and set its own spinner).
        guard !Task.isCancelled else { return }
        let made = await Self.makeRails(from: loaded)
        guard !Task.isCancelled else { return }
        if made.rails != rails || made.completion != completion {
            rails = made.rails
            completion = made.completion
            keepFocus(in: made.rails)
        }
        withAnimation(.easeOut(duration: 0.15)) { updatingCardID = nil }
    }

    /// The focused card can leave its rail (a title finished leaves "To complete"): focus
    /// then goes to the first card of the same rail, or of the page.
    private func keepFocus(in rails: [TmdbNetworkBrowseRail]) {
        guard let focused = focusedCardID,
              !rails.contains(where: { $0.items.contains { $0.focusID == focused } }) else {
            return
        }
        let railID = focused.split(separator: ":").first.map(String.init)
        let sameRail = rails.first { $0.id == railID && !$0.items.isEmpty }
        focusedCardID = (sameRail ?? rails.first { !$0.items.isEmpty })?.items.first?.focusID
    }

    /// Loads the page once. The "Episodes with…" page, shown first on Back from one of its
    /// episodes, loads it too, so the series cards have their menu entry when it closes.
    private func loadPerson() async {
        guard detail == nil, aniListPage == nil else { return }
        isLoading = true
        if person.hasAniListPage {
            let page = await AniListPeople.page(for: person)
            aniListPage = page
            detail = page?.detail
            rails = page?.rails ?? []
        } else {
            let provider = TmdbSceneCastProvider()
            let loaded = await provider.fetchPersonDetail(for: person)
            detail = loaded
            let made = await Self.makeRails(from: loaded)
            rails = made.rails
            completion = made.completion
        }
        isLoading = false
        if focusedCardID == nil, let firstID = rails.first?.items.first?.focusID {
            focusedCardID = firstID
        }
    }

    private var backdrop: some View {
        let backdropColor = Color.nuvioBackground(amoled: amoled, body: bodyColor)

        return ZStack(alignment: .top) {
            backdropColor
                .ignoresSafeArea()

            if let backdropURL {
                ZStack {
                    // An overlay of a fixed frame, so the picture never sets the page's width:
                    // AniList's banner (about 4.75 : 1) filled to this height is wider than the
                    // screen and pushed the whole page sideways.
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: 520)
                        .overlay {
                            AsyncImage(url: backdropURL) { phase in
                                if case .success(let image) = phase {
                                    image
                                        .resizable()
                                        .scaledToFill()
                                }
                            }
                        }
                        .clipped()
                        .blur(radius: 8, opaque: true)

                    GeometryReader { proxy in
                        LinearGradient(
                            stops: [
                                .init(color: backdropColor.opacity(0.96), location: 0),
                                .init(color: backdropColor.opacity(0.86), location: 0.25),
                                .init(color: backdropColor.opacity(0.64), location: 0.50),
                                .init(color: backdropColor.opacity(0.34), location: 0.70),
                                .init(color: backdropColor.opacity(0.10), location: 0.88),
                                .init(color: .clear, location: 1)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: proxy.size.width * 0.76)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    }

                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: backdropColor.opacity(0.4), location: 0.35),
                            .init(color: backdropColor.opacity(0.85), location: 0.7),
                            .init(color: backdropColor, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: 520)
                .clipped()
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var hero: some View {
        HStack(alignment: .bottom, spacing: 50) {
            VStack(alignment: .leading, spacing: 12) {
                Text(categoryLabel)
                    .font(.system(size: 32, weight: .medium))
                    .foregroundColor(.white.opacity(0.72))

                Text(displayName)
                    .font(.system(size: 64, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(2)

                let metaParts = [
                    aniListPage?.nativeName,
                    detail?.birthInfo,
                    detail?.placeOfBirth
                ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

                if !metaParts.isEmpty {
                    Text(metaParts.joined(separator: " • "))
                        .font(.system(size: 26, weight: .regular))
                        .foregroundColor(.white.opacity(0.68))
                        .lineLimit(2)
                }

                if let bio = detail?.biography, !bio.isEmpty {
                    Text(bio)
                        .font(.system(size: 20, weight: .regular))
                        .foregroundColor(.white.opacity(0.82))
                        .lineSpacing(4)
                        // A line less with the progress below, so the hero keeps its height.
                        .lineLimit(shownCompletion == nil ? 4 : 3)
                        .padding(.top, 4)
                }

                if let shownCompletion {
                    PersonCompletionSummary(completion: shownCompletion)
                        .padding(.top, 14)
                }
            }

            Spacer(minLength: 20)

            // Right-side portrait card matching streaming service logo / hero style
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 200, height: 280)

                let profileURL = detail?.profileURL ?? AniListPeople.portrait(for: person) ?? person.profileURL.flatMap(URL.init)
                if let profileURL {
                    AsyncImage(url: profileURL) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                                .frame(width: 200, height: 280)
                                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        case .failure, .empty:
                            personFallback
                        @unknown default:
                            personFallback
                        }
                    }
                } else {
                    personFallback
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(Color.white.opacity(0.18), lineWidth: 1.5)
            )
            .shadow(color: Color.black.opacity(0.55), radius: 20, y: 8)
        }
        .padding(.horizontal, 80)
        .padding(.top, 72)
        .frame(maxWidth: .infinity, minHeight: 390, alignment: .bottom)
    }

    /// Shown once the user has watched something of the person's.
    private var shownCompletion: PersonCompletion? {
        guard let completion, completion.hasProgress else { return nil }
        return completion
    }

    private var categoryLabel: String {
        AniListPeople.category(for: person)
            ?? person.displayRole
            ?? L10n.string("details_cast_and_crew", fallback: "Cast & Crew")
    }

    private var personFallback: some View {
        Image(systemName: "person.fill")
            .resizable()
            .scaledToFit()
            .frame(width: 80, height: 80)
            .foregroundColor(.white.opacity(0.35))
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

enum TmdbBrowseGridMetrics: ScalablePosterMetrics {
    static let posterWidth: CGFloat = 210
    static let posterHeight: CGFloat = 315
    static let posterGap: CGFloat = 28

    static var columns: [GridItem] {
        [GridItem(
            .adaptive(minimum: posterWidth, maximum: posterWidth),
            spacing: posterGap,
            alignment: .top
        )]
    }
}

struct ProductionBrowseCard: View {
    let title: RelatedTitle
    let alwaysShowLabels: Bool
    var externalFocus: FocusState<String?>.Binding?
    var onFocus: (() -> Void)?
    var menuAction: TitleMenuExtraAction?
    /// Its watched mark is being updated: a spinner where the mark goes.
    var isUpdating = false
    let onSelect: () -> Void

    @FocusState private var isFocused: Bool
    @AppStorage(SettingsKey.posterLabels) private var posterLabels = false
    @AppStorage(SettingsKey.smoothFocus) private var smoothFocus = true
    @AppStorage(SettingsKey.focusHighlighter) private var focusHighlighter = false
    @AppStorage(SettingsKey.cardCornerRadius) private var cardCornerRadiusSetting = AppCardStyle.defaultCornerRadiusRaw
    @AppStorage(SettingsKey.liquidGlassCards) private var liquidGlassCards = true
    @Environment(\.cardAppearance) private var cardAppearance
    private var cardSizeScale: CGFloat { cardAppearance.sizeScale }

    private var cardCornerRadius: CGFloat {
        AppCardStyle.cornerRadius(for: cardCornerRadiusSetting, fallback: 16)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
    }

    init(
        title: RelatedTitle,
        alwaysShowLabels: Bool = false,
        externalFocus: FocusState<String?>.Binding? = nil,
        isUpdating: Bool = false,
        onFocus: (() -> Void)? = nil,
        menuAction: TitleMenuExtraAction? = nil,
        onSelect: @escaping () -> Void
    ) {
        self.title = title
        self.alwaysShowLabels = alwaysShowLabels
        self.externalFocus = externalFocus
        self.isUpdating = isUpdating
        self.onFocus = onFocus
        self.menuAction = menuAction
        self.onSelect = onSelect
    }

    var body: some View {
        if let externalFocus {
            cardButton
                .focused(externalFocus, equals: title.focusID)
        } else {
            cardButton
        }
    }

    private var cardButton: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 12) {
                ZStack {
                    shape
                        .fill(Color.white.opacity(0.08))
                    if let poster = title.posterURL, let url = URL(string: poster) {
                        AsyncImage(url: url) { phase in
                            if case .success(let image) = phase {
                                image
                                    .resizable()
                                    .scaledToFill()
                            }
                        }
                        .frame(width: TmdbBrowseGridMetrics.scaledWidth(cardSizeScale), height: TmdbBrowseGridMetrics.scaledHeight(cardSizeScale))
                        .clipped()
                    } else {
                        Image(systemName: "film")
                            .font(.system(size: 40, weight: .medium))
                            .foregroundColor(.white.opacity(0.4))
                    }
                }
                .overlay { completionMark }
                .frame(width: TmdbBrowseGridMetrics.scaledWidth(cardSizeScale), height: TmdbBrowseGridMetrics.scaledHeight(cardSizeScale))
                .clipShape(shape)
                .modifier(
                    LiquidGlassCardModifier(
                        cornerRadius: cardCornerRadius,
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
                .shadow(
                    color: .black.opacity(isFocused ? 0.5 : 0),
                    radius: isFocused ? 16 : 0
                )

                if posterLabels || alwaysShowLabels {
                    VStack(alignment: .leading, spacing: 3) {
                        MarqueeText(title.name, size: 20, weight: .semibold,
                                    color: isFocused ? .white : .white.opacity(0.78), isActive: isFocused)
                        Text(subtitle)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(.white.opacity(0.45))
                            .lineLimit(1)
                    }
                    .frame(width: TmdbBrowseGridMetrics.scaledWidth(cardSizeScale), alignment: .leading)
                }
            }
        }
        .buttonStyle(PosterCardButtonStyle())
        .focused($isFocused)
        .focusEffectDisabledIfAvailable()
        .titleActionsContextMenu(
            meta: title.asMeta,
            onOpenDetails: onSelect,
            onShowPersonEpisodes: menuAction
        )
        .scaleEffect(isFocused ? 1.06 : 1)
        .animation(
            smoothFocus
                ? (AppleTVCapability.current.supportsLiquidGlass
                    ? .spring(response: 0.28, dampingFraction: 0.75)
                    : .easeOut(duration: 0.14))
                : nil,
            value: isFocused
        )
        .zIndex(isFocused ? 1 : 0)
        .onChange(of: isFocused) { _, focused in
            if focused { onFocus?() }
        }
    }

    /// On a person's page: a check on a watched title, a bar on a series partly watched.
    @ViewBuilder
    private var completionMark: some View {
        if isUpdating {
            ProgressView()
                .tint(.white)
                .frame(width: 38, height: 38)
                .background(Circle().fill(Color.black.opacity(0.6)))
                .overlay(Circle().stroke(Color.white.opacity(0.45), lineWidth: 1))
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .transition(.opacity)
        } else if let completion = title.completion, completion > 0 {
            if completion >= 1 {
                WatchedCheckmarkIcon(size: 38)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            } else {
                PersonCompletionBar(progress: completion)
                    .frame(height: 7)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }
    }

    private var subtitle: String {
        if let caption = title.caption { return caption }
        var parts = [title.type == "series" ? "Series" : "Movie"]
        if let year = title.year { parts.append(year) }
        if let rating = title.rating, rating > 0 {
            parts.append(String(format: "★ %.1f", rating))
        }
        return parts.joined(separator: "  ·  ")
    }
}
