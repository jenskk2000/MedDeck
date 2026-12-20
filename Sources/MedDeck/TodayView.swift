import MedDeckCore
import SwiftUI

struct TodayView: View {
    @EnvironmentObject var model: AppModel
    @State private var counts = StudyCounts()
    @State private var workload: Workload?
    @State private var streak = 0
    @State private var leechCount = 0
    @State private var activity: [DayActivity] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.cards) {
                ScreenTitle(title: LocalizedStringKey(greeting),
                            eyebrow: LocalizedStringKey(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)))) {
                    HStack(spacing: Space.stack) {
                        if streak > 0 { Chip(text: "\(streak)-day streak", accent: true) }
                        if let w = workload { Chip(text: "Budget \(w.budgetMinutes) min") }
                    }
                }
                .padding(.bottom, Space.section - Space.cards)

                if let w = workload, w.inBacklog { BacklogBanner(workload: w) }
                ExamBanner()

                sessionCard

                if let w = workload {
                    MDCard {
                        VStack(alignment: .leading, spacing: Space.group) {
                            CardTitle(text: "Workload budget",
                                      trailing: "\(Int(w.reviewMinutesToday.rounded())) of \(w.budgetMinutes) min")
                            VStack(alignment: .leading, spacing: Space.stack) {
                                ProgressBar(value: min(w.reviewMinutesToday / Double(max(w.budgetMinutes, 1)), 1),
                                            tint: w.reviewMinutesToday > Double(w.budgetMinutes) ? Theme.warning : Theme.accent)
                                Text(budgetExplanation(w)).font(.callout).foregroundStyle(Theme.muted)
                            }
                        }
                    }
                }

                if leechCount > 0 {
                    Button { model.selection = .leeches } label: {
                        MDCard(verticalPadding: Space.block) {
                            HStack(spacing: Space.group) {
                                Image(systemName: "tray").foregroundStyle(Theme.accent)
                                VStack(alignment: .leading, spacing: Space.xxs) {
                                    Text("^[\(leechCount) card](inflect: true) keep slipping").font(.system(size: 13, weight: .semibold))
                                    Text("Rewrite or park them in the leech inbox").font(.caption).foregroundStyle(Theme.muted)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                            }
                        }
                    }.buttonStyle(.plain)
                }

                MDCard {
                    VStack(alignment: .leading, spacing: Space.group) {
                        CardTitle(text: "Your year")
                        HeatmapView(activity: activity)
                    }
                }
            }
            .foregroundStyle(Theme.text)
            .screenContainer()
        }
        .background(Theme.background)
        .task(id: model.revision) { load() }
    }

    /// The one next action, as in the YC apps: a single "today's session" card.
    var sessionCard: some View {
        let reviews = counts.review + counts.learning
        let secs = workload?.secondsPerCard ?? 10
        let reviewMin = Int((Double(reviews) * secs / 60).rounded())
        let newMin = Int((Double(counts.new) * secs * 2 / 60).rounded())
        return MDCard(highlighted: counts.totalDue > 0) {
            VStack(alignment: .leading, spacing: Space.block) {
                VStack(alignment: .leading, spacing: Space.pair) {
                    Text("Today's session").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accent)
                    Text(counts.totalDue == 0 ? "All caught up" : sessionHeadline(reviews: reviews))
                        .font(.system(size: 26, weight: .bold)).tracking(-0.4)
                    Text(counts.totalDue == 0
                         ? String(localized: "Nothing is due. New cards unlock as your lectures are taught.")
                         : String(localized: "About \(max(reviewMin + newMin, 1)) minutes.") + (newFootnote.map { " \($0)." } ?? ""))
                        .font(.system(size: 14)).foregroundStyle(Theme.muted)
                }
                if counts.totalDue > 0 {
                    VStack(alignment: .leading, spacing: Space.stack) {
                        GeometryReader { geo in
                            let total = max(Double(reviews + counts.new), 1)
                            HStack(spacing: Space.xs) {
                                if reviews > 0 {
                                    Capsule().fill(Theme.accent).frame(width: max(Space.s, (geo.size.width - Space.xs) * Double(reviews) / total))
                                }
                                if counts.new > 0 { Capsule().fill(Theme.accent.opacity(0.35)) }
                            }
                        }
                        .frame(height: Space.s)
                        HStack(spacing: Space.block) {
                            Text("**\(reviews)** reviews · \(reviewMin) min")
                            Text("**\(counts.new)** new · \(newMin) min")
                        }
                        .font(.caption).foregroundStyle(Theme.muted)
                    }
                }
                HStack(spacing: Space.group) {
                    Button { model.startStudy(.all) } label: { Text("Start studying") }
                        .buttonStyle(.pill)
                        .disabled(counts.totalDue == 0)
                        .keyboardShortcut(.return, modifiers: [])
                    Button { model.startStudy(.all, minimumDay: true) } label: { Text("Minimum day") }
                        .buttonStyle(.pillSecondary)
                        .help("Only today's reviews, no new cards. Still counts for your streak.")
                        .disabled(reviews == 0)
                    Spacer()
                    if counts.totalDue > 0 { Text("Press Return to start").font(.caption).foregroundStyle(Theme.muted) }
                }
            }
        }
    }

    func sessionHeadline(reviews: Int) -> LocalizedStringKey {
        if reviews == 0 { return "^[\(counts.new) new card](inflect: true)" }
        if counts.new == 0 { return "^[\(reviews) review](inflect: true)" }
        return "^[\(reviews) review](inflect: true) and ^[\(counts.new) new card](inflect: true)"
    }

    var greeting: String {
        let h = Calendar.current.component(.hour, from: .now)
        return h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"
    }

    var newFootnote: String? {
        guard let w = workload else { return nil }
        if w.inBacklog { return String(localized: "Paused while you catch up") }
        if w.newCardsFittingBudget < model.settings.newCardsPerDay { return String(localized: "Capped by your time budget") }
        return nil
    }

    func budgetExplanation(_ w: Workload) -> String {
        let spc = Int(w.secondsPerCard.rounded())
        if w.reviewMinutesToday > Double(w.budgetMinutes) {
            return String(localized: "Reviews alone exceed your budget today, so new cards are paused. Clearing reviews first protects what you already know.")
        }
        return String(localized: "About \(spc) s per card. Room for about \(min(w.newCardsFittingBudget, 999)) new cards today within your budget.")
    }

    func load() {
        let lib = model.library
        counts = (try? lib.counts(scope: .all)) ?? StudyCounts()
        workload = try? lib.workload()
        streak = (try? lib.streak()) ?? 0
        leechCount = (try? lib.leeches().count) ?? 0
        activity = (try? lib.dailyActivity(since: Date().addingTimeInterval(-371 * 86400))) ?? []
    }
}

struct BacklogBanner: View {
    let workload: Workload
    var body: some View {
        HStack(alignment: .top, spacing: Space.group) {
            Image(systemName: "lifepreserver").font(.title2).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Backlog mode is on").font(.headline)
                Text("You have \(workload.overdue) overdue reviews. New cards are paused, and overdue cards you're most likely to still remember come first, so each minute clears the most. At about \(Int(Double(workload.budgetMinutes) * 1.5)) minutes a day you'll be clear in ^[\(workload.backlogDaysToClear) day](inflect: true).")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(Space.inset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }
}

struct StatTile: View {
    let value: Int
    let label: String
    var color: Color = Theme.text
    var footnote: String? = nil

    var body: some View {
        MDCard {
            VStack(alignment: .leading, spacing: Space.pair) {
                Text("\(value)").font(.system(size: 30, weight: .bold)).tracking(-0.5).foregroundStyle(color).monospacedDigit()
                Text(LocalizedStringKey(label)).font(.caption).foregroundStyle(Theme.muted)
                if let footnote { Text(LocalizedStringKey(footnote)).font(.caption2).foregroundStyle(Theme.muted) }
            }
        }
    }
}

/// Thin rounded progress bar in the theme's accent.
struct ProgressBar: View {
    let value: Double
    var tint: Color = Theme.accent
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule().fill(tint).frame(width: max(0, min(1, value)) * geo.size.width)
            }
        }
        .frame(height: 6)
    }
}

/// GitHub-style review heatmap (the "Review Heatmap" add-on, built in).
struct HeatmapView: View {
    let activity: [DayActivity]
    var weeks = 53
    static let gap: CGFloat = 3
    @State private var hovered: (Date, Int)?

    var body: some View {
        let cal = Calendar.current
        let counts = Dictionary(activity.map { (cal.startOfDay(for: $0.day), $0.reviews) }, uniquingKeysWith: +)
        let today = cal.startOfDay(for: .now)
        let weekday = cal.component(.weekday, from: today) - 1
        let start = cal.date(byAdding: .day, value: -(weeks - 1) * 7 - weekday, to: today)!
        let maxCount = max(counts.values.max() ?? 1, 1)

        VStack(alignment: .leading, spacing: Space.group) {
            // Cells size themselves to the card's width, so the year always fits the window
            // instead of forcing the whole screen wider than the window.
            HStack(alignment: .top, spacing: Self.gap) {
                ForEach(0..<weeks, id: \.self) { w in
                    VStack(spacing: Self.gap) {
                        ForEach(0..<7, id: \.self) { d in
                            let day = cal.date(byAdding: .day, value: w * 7 + d, to: start)!
                            let n = counts[day] ?? 0
                            RoundedRectangle(cornerRadius: 2.5)
                                .fill(day > today ? Color.clear : color(n, max: maxCount))
                                .aspectRatio(1, contentMode: .fit)
                                .onHover { inside in hovered = inside ? (day, n) : nil }
                        }
                    }
                    .frame(maxWidth: 14)
                }
            }
            HStack(spacing: Space.xs) {
                if let (day, n) = hovered {
                    Text("^[\(n) review](inflect: true) on \(day.formatted(date: .abbreviated, time: .omitted))")
                } else {
                    Text("\(activity.reduce(0) { $0 + $1.reviews }) reviews in the last year · \(activity.count) days studied")
                }
                Spacer(minLength: Space.block)
                Text("Less").font(.caption2)
                ForEach([0, 1, 2, 3, 4], id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2.5).fill(level(i)).frame(width: 11, height: 11)
                }
                Text("More").font(.caption2)
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    func color(_ n: Int, max: Int) -> Color {
        if n == 0 { return level(0) }
        let f = Double(n) / Double(max)
        return level(f < 0.25 ? 1 : f < 0.5 ? 2 : f < 0.75 ? 3 : 4)
    }

    func level(_ i: Int) -> Color {
        Theme.heat[max(0, min(i, Theme.heat.count - 1))]
    }
}
