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
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text(LocalizedStringKey(greeting)).font(.largeTitle.bold())
                }

                if let w = workload, w.inBacklog { BacklogBanner(workload: w) }
                ExamBanner()

                HStack(alignment: .top, spacing: 16) {
                    StatTile(value: counts.review + counts.learning, label: "Reviews due", color: .green)
                    StatTile(value: counts.new, label: "New cards", color: .blue, footnote: newFootnote)
                    StatTile(value: streak, label: streak == 1 ? "Day streak" : "Days streak", color: .orange)
                }

                HStack(spacing: 12) {
                    Button {
                        model.startStudy(.all)
                    } label: {
                        Label(counts.totalDue == 0 ? "All caught up" : "Study now", systemImage: "play.fill")
                            .font(.title3.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(counts.totalDue == 0)
                    .keyboardShortcut(.return, modifiers: [])

                    Button {
                        model.startStudy(.all, minimumDay: true)
                    } label: {
                        Label("Minimum day", systemImage: "leaf").padding(.vertical, 8)
                    }
                    .buttonStyle(.bordered)
                    .help("Only today's reviews, no new cards. Still counts for your streak.")
                    .disabled(counts.review + counts.learning == 0)
                }
                .controlSize(.large)

                if let w = workload {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Workload budget").font(.headline)
                                Spacer()
                                Text("\(Int(w.reviewMinutesToday.rounded())) of \(w.budgetMinutes) min").monospacedDigit().foregroundStyle(.secondary)
                            }
                            ProgressView(value: min(w.reviewMinutesToday, Double(w.budgetMinutes)), total: Double(max(w.budgetMinutes, 1)))
                                .tint(w.reviewMinutesToday > Double(w.budgetMinutes) ? .red : .accentColor)
                            Text(budgetExplanation(w)).font(.callout).foregroundStyle(.secondary)
                        }.padding(6)
                    }
                }

                if leechCount > 0 {
                    Button { model.selection = .leeches } label: {
                        HStack {
                            Image(systemName: "exclamationmark.bubble").foregroundStyle(.orange)
                            Text("^[\(leechCount) card](inflect: true) keep slipping. Rewrite or park them in the leech inbox.")
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }.padding(12).background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.plain)
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Your year").font(.headline)
                        HeatmapView(activity: activity)
                    }.padding(6)
                }
            }
            .padding(32)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .task(id: model.revision) { load() }
    }

    var greeting: String {
        let h = Calendar.current.component(.hour, from: .now)
        return h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"
    }

    var newFootnote: String? {
        guard let w = workload else { return nil }
        if w.inBacklog { return "Paused while you catch up" }
        if w.newCardsFittingBudget < model.settings.newCardsPerDay { return "Capped by your time budget" }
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
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lifepreserver").font(.title2).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("Backlog mode is on").font(.headline)
                Text("You have \(workload.overdue) overdue reviews. New cards are paused, and overdue cards you're most likely to still remember come first, so each minute clears the most. At about \(Int(Double(workload.budgetMinutes) * 1.5)) minutes a day you'll be clear in ^[\(workload.backlogDaysToClear) day](inflect: true).")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct StatTile: View {
    let value: Int
    let label: String
    let color: Color
    var footnote: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(value)").font(.system(size: 40, weight: .bold, design: .rounded)).foregroundStyle(color).monospacedDigit()
            Text(LocalizedStringKey(label)).font(.subheadline).foregroundStyle(.secondary)
            if let footnote { Text(LocalizedStringKey(footnote)).font(.caption).foregroundStyle(.tertiary) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary))
    }
}

/// GitHub-style review heatmap (the "Review Heatmap" add-on, built in).
struct HeatmapView: View {
    let activity: [DayActivity]
    var weeks = 53
    @State private var hovered: (Date, Int)?

    var body: some View {
        let cal = Calendar.current
        let counts = Dictionary(activity.map { (cal.startOfDay(for: $0.day), $0.reviews) }, uniquingKeysWith: +)
        let today = cal.startOfDay(for: .now)
        let weekday = cal.component(.weekday, from: today) - 1
        let start = cal.date(byAdding: .day, value: -(weeks - 1) * 7 - weekday, to: today)!
        let maxCount = max(counts.values.max() ?? 1, 1)

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 3) {
                ForEach(0..<weeks, id: \.self) { w in
                    VStack(spacing: 3) {
                        ForEach(0..<7, id: \.self) { d in
                            let day = cal.date(byAdding: .day, value: w * 7 + d, to: start)!
                            let n = counts[day] ?? 0
                            RoundedRectangle(cornerRadius: 2.5)
                                .fill(day > today ? Color.clear : color(n, max: maxCount))
                                .frame(width: 11, height: 11)
                                .onHover { inside in hovered = inside ? (day, n) : nil }
                        }
                    }
                }
            }
            HStack {
                if let (day, n) = hovered {
                    Text("^[\(n) review](inflect: true) on \(day.formatted(date: .abbreviated, time: .omitted))")
                } else {
                    Text("\(activity.reduce(0) { $0 + $1.reviews }) reviews in the last year · \(activity.count) days studied")
                }
                Spacer()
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
        switch i {
        case 0: return Color.secondary.opacity(0.15)
        case 1: return Color.green.opacity(0.35)
        case 2: return Color.green.opacity(0.55)
        case 3: return Color.green.opacity(0.75)
        default: return Color.green
        }
    }
}
