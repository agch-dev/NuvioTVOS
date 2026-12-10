import SwiftUI

/// The green of the watched check mark, for the completion ring and bars.
private let completionGreen = Color(red: 0.10, green: 0.68, blue: 0.34)

/// Under a person's biography: the share of their work the user watched, as a ring, the level
/// reached, and a bar of the four levels. Not focusable, like the rest of the hero.
struct PersonCompletionSummary: View {
    let completion: PersonCompletion

    private static let barWidth: CGFloat = 560

    var body: some View {
        HStack(alignment: .center, spacing: 22) {
            ring
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 12) {
                    Text(L10n.format(
                        "person_completion_titles",
                        fallback: "%1$d of %2$d titles",
                        Int(completion.watched.rounded(.down)),
                        completion.total
                    ))
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundColor(.white)

                    if completion.level != .none {
                        Text(completion.level.title)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(completionGreen)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(completionGreen.opacity(0.16)))
                            .overlay(Capsule().stroke(completionGreen.opacity(0.45), lineWidth: 1))
                    }
                }

                Text(nextStep)
                    .font(.system(size: 20, weight: .regular))
                    .foregroundColor(.white.opacity(0.68))

                levelsBar
                    .padding(.top, 6)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Whole percent, never 100 before everything is watched.
    private var percent: Int {
        completion.level == .completionist ? 100 : min(Int((completion.fraction * 100).rounded(.down)), 99)
    }

    private var ring: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.16), lineWidth: 7)
            Circle()
                .trim(from: 0, to: CGFloat(completion.fraction))
                .stroke(completionGreen, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(percent)%")
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(.white)
                .monospacedDigit()
        }
        .frame(width: 76, height: 76)
    }

    private var nextStep: String {
        guard let next = completion.level.next, let titles = completion.titlesToNextLevel else {
            return L10n.string("person_completion_done", fallback: "You've watched everything")
        }
        return titles == 1
            ? L10n.format("person_completion_next_one", fallback: "1 more title to %@", next.title)
            : L10n.format("person_completion_next_many", fallback: "%1$d more titles to %2$@", titles, next.title)
    }

    private var levelsBar: some View {
        let milestones = PersonCompletion.Level.milestones
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ForEach(Array(milestones.enumerated()), id: \.element) { index, level in
                    let lower = index == 0 ? 0 : milestones[index - 1].threshold
                    let filled = (completion.fraction - lower) / (level.threshold - lower)
                    PersonCompletionBar(progress: completion.level == .completionist ? 1 : filled)
                        .frame(height: 8)
                }
            }
            HStack(spacing: 6) {
                ForEach(milestones, id: \.self) { level in
                    Text(level.title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(.white.opacity(level <= completion.level ? 0.7 : 0.4))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(width: Self.barWidth)
    }
}

/// A rounded bar filled `progress` (0...1) in the check mark's green.
struct PersonCompletionBar: View {
    let progress: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.35))
                Capsule().fill(Color.white.opacity(0.16))
                Capsule()
                    .fill(completionGreen)
                    .frame(width: proxy.size.width * CGFloat(min(max(progress, 0), 1)))
            }
        }
    }
}
