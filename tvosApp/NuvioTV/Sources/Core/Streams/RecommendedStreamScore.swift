import Foundation

/// The resolution Nuvio Recommended aims for. Above it a source loses a few
/// points; below it, many.
enum RecommendedResolutionPreference: String, CaseIterable, Sendable {
    case highest = "Highest"
    case fullHD = "1080p"
    case hd = "720p"

    static let `default`: RecommendedResolutionPreference = .highest

    /// The resolution aimed for; Highest aims for 4K.
    var targetResolution: Int {
        switch self {
        case .highest: return 2160
        case .fullHD: return 1080
        case .hd: return 720
        }
    }

    static func configured(in store: UserDefaults) -> RecommendedResolutionPreference {
        store.string(forKey: SettingsKey.recommendedResolution)
            .flatMap(RecommendedResolutionPreference.init(rawValue:)) ?? .default
    }

    /// Points for a known resolution (> 0). The preferred one gets the most;
    /// one step above it costs less than one step below it.
    func points(forResolution resolution: Int) -> Double {
        switch self {
        case .highest:
            switch resolution {
            case 2160...: return 100
            case 1440..<2160: return 85
            case 1080..<1440: return 75
            case 720..<1080: return 40
            default: return 0
            }
        case .fullHD:
            switch resolution {
            case 2160...: return 80
            case 1440..<2160: return 90
            case 1080..<1440: return 100
            case 720..<1080: return 45
            default: return 0
            }
        case .hd:
            switch resolution {
            case 1440...: return 60
            case 1080..<1440: return 85
            case 720..<1080: return 100
            default: return 0
            }
        }
    }
}

/// A weighted score for Nuvio Recommended. Unlike the Quality sort it weighs
/// several facts together, so a slightly lower resolution with many seeders and
/// a sensible size can beat a huge, barely seeded file.
///
/// Rough weights, in points:
/// - The viewer's own libraries (Plex, Jellyfin, Emby, network shares): +200
///   at or above the preferred resolution, so they come first. Below it only
///   +35: a source at the preferred resolution then wins when it is cached, or
///   has enough seeders (about 15 or more) and a sensible size.
/// - Resolution, against the preferred one: 0–100.
/// - Seeders, for torrents that aren't cached: −15 (none) to +15 (1000+).
///   Cached and direct links: +10.
/// - Size, against a reasonable range for the resolution: 0 inside it, down to
///   −25 for a file many times larger, −10 for a suspiciously small one.
/// - Release type (REMUX … CAM): −10 to +6. Dolby Vision / HDR: +4 / +3.
///   Audio: up to +5. Subtitles in the viewer's language: up to +3.
/// - Hardware decode: −8 for a codec this Apple TV must decode in software.
/// - Audio language, against the viewer's Audio Language settings: +8 for the
///   primary, +6 for the secondary, +3 for MULTI / Dual. A source that states
///   only other languages: −80, more than any step down in resolution. Most
///   English releases don't state a language, so saying nothing costs nothing.
/// - Releases that are bad for anyone: 3D (−60), upscaled (−30), hard-coded
///   subtitles (−20).
enum RecommendedStreamScore {
    struct Context: Sendable {
        var resolutionPreference: RecommendedResolutionPreference = .default
        /// Add-on names of the viewer's own libraries in this list.
        var ownedLibraries: Set<String> = []
        /// Episodes are much smaller than films, so the size range shrinks.
        var isEpisode: Bool = false
        /// The viewer's primary and secondary audio languages, canonical names
        /// ("English", "Spanish"). Empty when set to Original or None.
        var audioLanguages: [String] = []
        var preferHardwareDecode: Bool = true
        var preferAV1: Bool = false
        var capability: AppleTVCapability = .current
    }

    static let ownedLibraryBoost: Double = 200
    static let ownedLibraryBelowTargetBoost: Double = 35
    static let badStreamPenalty: Double = -1_000

    static func score(
        _ stream: NuvioStream,
        resolution: Int,
        isBad: Bool,
        subtitleRank: Int,
        subtitleLanguageCount: Int,
        context: Context
    ) -> Double {
        var total: Double = 0
        if isBad { total += badStreamPenalty }
        if isOwnedLibraryFile(stream, context: context) {
            total += resolution >= context.resolutionPreference.targetResolution
                ? ownedLibraryBoost : ownedLibraryBelowTargetBoost
        }
        total += context.resolutionPreference.points(forResolution: resolution)
        total += availabilityPoints(stream)
        total += sizePoints(bytes: StreamPickerListBuilder.sizeBytes(for: stream),
                            resolution: resolution, isEpisode: context.isEpisode)

        let tags = StreamQualityTags.parse(stream: stream)
        total += releasePoints(StreamPickerListBuilder.streamQuality(for: stream))
        if tags.isDolbyVision { total += 4 } else if tags.isHDR { total += 3 }
        total += Double(StreamPickerListBuilder.recommendedAudioRank(for: stream))
        if context.preferAV1, tags.isAV1 { total += 5 }
        if context.preferHardwareDecode, tags.isAV1 || tags.isHEVC || tags.isAVC,
           !tags.isHardwareAccelerated(on: context.capability) {
            total -= 8
        }
        if subtitleLanguageCount > 0, subtitleRank < subtitleLanguageCount {
            total += Double(max(1, 3 - subtitleRank))
        }
        total += audioLanguagePoints(stream, languages: context.audioLanguages)
        total += releaseDefectPoints(stream)
        return total
    }

    static func audioLanguagePoints(_ stream: NuvioStream, languages: [String]) -> Double {
        guard !languages.isEmpty else { return 0 }
        var sawMulti = false
        for (index, language) in languages.enumerated() {
            switch ExternalAudioSourceRanker.matchTier(for: stream, preferredLanguage: language) {
            case .exact: return index == 0 ? 8 : 6
            case .multiAudio: sawMulti = true
            case .other: break
            }
        }
        if sawMulti { return 3 }
        let declared = ExternalAudioSourceRanker.declaredAudioLanguages(for: stream)
        if !declared.isEmpty, declared.isDisjoint(with: languages) { return -80 }
        return 0
    }

    private static let stereoscopicRegex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9])(?:3d|h[ ._-]?sbs|half[ ._-]?sbs|full[ ._-]?sbs|sbs|h[ ._-]?ou|half[ ._-]?ou|full[ ._-]?ou)(?![a-z0-9])"#
    )
    private static let upscaledRegex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9])(?:ai[ ._-]?)?upscal(?:ed|e|ing)?(?![a-z0-9])"#
    )
    private static let hardcodedSubsRegex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9])(?:hard[ ._-]?subs?|hardsubbed|hard[ ._-]?coded[ ._-]?subs?|korsub|kor[ ._-]?sub)(?![a-z0-9])"#
    )
    /// "HC" alone is only taken in capitals, as release names write it.
    private static let hcTagRegex = try! NSRegularExpression(pattern: #"(?<![A-Za-z0-9])HC(?![A-Za-z0-9])"#)

    /// 3D plays as two side-by-side pictures, an upscale is a lower resolution
    /// in disguise, and hard-coded subtitles can't be turned off.
    static func releaseDefectPoints(_ stream: NuvioStream) -> Double {
        let original = [stream.name, stream.description, stream.filename].compactMap { $0 }.joined(separator: "\n")
        let lower = original.lowercased()
        func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
            regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
        var points: Double = 0
        if matches(stereoscopicRegex, lower) { points -= 60 }
        if matches(upscaledRegex, lower) { points -= 30 }
        if matches(hardcodedSubsRegex, lower) || matches(hcTagRegex, original) { points -= 20 }
        return points
    }

    /// A file from the viewer's own library. Plex's "Convert on server" entry
    /// is a fallback for files that won't play, so it doesn't get the boost.
    static func isOwnedLibraryFile(_ stream: NuvioStream, context: Context) -> Bool {
        guard let addon = stream.addonName, context.ownedLibraries.contains(addon) else { return false }
        return stream.name != PlexStreamLabel.convertName
    }

    /// Cached and direct links start right away. A torrent that isn't cached
    /// depends on its swarm: more seeders, on a log scale, means a faster and
    /// steadier start.
    static func availabilityPoints(_ stream: NuvioStream) -> Double {
        if stream.isLikelyCached { return 10 }
        if let seeders = StreamSpeedProbe.seeders(in: stream) {
            return seederPoints(seeders)
        }
        // An uncached torrent with no reported seeders is a gamble.
        return stream.isDebridResolvable ? -5 : 0
    }

    /// −15 with no seeders, 0 around 30, +15 from 1000 up.
    static func seederPoints(_ seeders: Int) -> Double {
        let value = 10 * log10(Double(max(0, seeders)) + 1) - 15
        return min(15, max(-15, value))
    }

    /// A reasonable film size for a resolution, in GiB. Episodes use a third.
    static func reasonableSizeRange(resolution: Int, isEpisode: Bool) -> ClosedRange<Double> {
        let range: ClosedRange<Double>
        switch resolution {
        case 2160...: range = 6...20
        case 1440..<2160: range = 3...12
        case 1080..<1440: range = 1.5...6
        case 720..<1080: range = 0.7...3
        default: range = 0.3...1.5
        }
        guard isEpisode else { return range }
        return (range.lowerBound / 3)...(range.upperBound / 3)
    }

    /// 0 inside the reasonable range. Above it, −8 per doubling (at most −25).
    /// Below it, up to −10, since a very small file usually means poor quality.
    /// An unknown size costs a little, so a source that states it wins a tie.
    static func sizePoints(bytes: Int64, resolution: Int, isEpisode: Bool) -> Double {
        guard bytes > 0 else { return -2 }
        let gib = Double(bytes) / 1_073_741_824
        let range = reasonableSizeRange(resolution: resolution, isEpisode: isEpisode)
        if gib > range.upperBound {
            return max(-25, -8 * log2(gib / range.upperBound))
        }
        if gib < range.lowerBound {
            return max(-10, -10 * (range.lowerBound / gib - 1))
        }
        return 0
    }

    static func releasePoints(_ quality: DebridStreamQuality) -> Double {
        switch quality {
        case .blurayRemux: return 6
        case .bluray: return 5
        case .webDl: return 4
        case .webrip: return 3
        case .hdrip, .hdRip: return 1
        case .unknown: return 0
        case .dvdrip, .hdtv: return -2
        case .cam, .ts, .tc, .scr: return -10
        }
    }
}
