import MedDeckCore
import SwiftUI

/// Detail page for a deck or a tag: what's due, how well you know it, and lecture-sync unlocking.
struct ScopeDetailView: View {
    @EnvironmentObject var model: AppModel
    let scope: StudyScope
    let title: String
    @State private var counts = StudyCounts()
    @State private var suspended = 0
    @State private var mastery: (studied: Int, new: Int, averageRecall: Double?)?
    @State private var confirmUnlock = false

    var isTag: Bool { if case .tag = scope { return true } else { return false } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.cards) {
                VStack(alignment: .leading, spacing: Space.pair) {
                    ScreenTitle(title: LocalizedStringKey(title.components(separatedBy: "::").last ?? title), eyebrow: isTag ? "Tag" : "Deck")
                    if title.contains("::") { Text(title).font(.caption).foregroundStyle(Theme.muted).textSelection(.enabled) }
                }
                .padding(.bottom, Space.section - Space.cards)
                HStack(spacing: Space.block) {
                    StatTile(value: counts.review + counts.learning, label: "Due", color: Theme.accent)
                    StatTile(value: counts.new, label: "New today")
                    StatTile(value: counts.total, label: "Active cards")
                    StatTile(value: suspended, label: "Locked (suspended)", color: Theme.muted)
                }
                HStack(spacing: Space.group) {
                    Button { model.startStudy(scope) } label: { Label("Study", systemImage: "play.fill") }
                        .buttonStyle(.pill).disabled(counts.totalDue == 0)
                    if suspended > 0 {
                        Button { confirmUnlock = true } label: { Label("Unlock \(suspended) cards", systemImage: "lock.open") }
                            .buttonStyle(.pillSecondary)
                            .help("Unsuspend these cards so they enter your new-card queue (lecture sync).")
                    }
                }

                if let m = mastery {
                    GroupBox("Mastery") {
                        VStack(alignment: .leading, spacing: Space.s) {
                            if let r = m.averageRecall {
                                HStack {
                                    Text("Estimated recall right now")
                                    Spacer()
                                    Text("\(Int((r * 100).rounded()))%").font(.title3.bold()).foregroundStyle(r > 0.85 ? .green : r > 0.7 ? .orange : .red)
                                }
                                ProgressView(value: r)
                            }
                            Text("\(m.studied) cards studied · \(m.new) not started yet").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .screenContainer()
        }
        .task(id: "\(model.revision)\(title)") { load() }
        .confirmationDialog("Unlock \(suspended) cards?", isPresented: $confirmUnlock) {
            Button("Unlock \(suspended) cards") {
                let n = (try? model.library.unlock(scope: scope)) ?? 0
                model.toast = String(localized: "Unlocked \(n) cards. A snapshot was saved first.")
                model.reload()
            }
        } message: {
            let w = try? model.library.workload()
            Text("They join your new-card queue. At about \(Int(w?.secondsPerCard ?? 10)) s per answer, learning them adds roughly \(Int(Double(suspended) * (w?.secondsPerCard ?? 10) * 3 / 60)) minutes in total, spread over the days your new-card limit allows.")
        }
    }

    func load() {
        let lib = model.library
        counts = (try? lib.counts(scope: scope)) ?? StudyCounts()
        suspended = (try? lib.suspendedCount(scope: scope)) ?? 0
        if case .tag(let t) = scope { mastery = try? lib.tagMastery(tag: t) }
        else { mastery = nil }
    }
}

struct LeechInboxView: View {
    @EnvironmentObject var model: AppModel
    @State private var leeches: [LeechCard] = []
    @State private var editing: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.stack) {
                ScreenTitle(title: "Leech inbox")
                Text("Cards you've forgotten \(Library.leechThreshold) or more times, or that take over 20 seconds every time. A leech is usually a badly written card, not a lazy student: rewrite it, split it, add a mnemonic or image, or park it on purpose.")
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: 640, alignment: .leading)
            }
            .padding(.horizontal, Space.section).padding(.top, Space.section).padding(.bottom, Space.cards)
            if leeches.isEmpty {
                ContentUnavailableView("No leeches", systemImage: "checkmark.circle", description: Text("Every card is behaving."))
            } else {
                List(leeches) { leech in
                    HStack(alignment: .top, spacing: Space.group) {
                        VStack(alignment: .leading, spacing: Space.pair) {
                            Text(leech.preview).lineLimit(3)
                            if let secs = leech.slowSeconds {
                                Text("Slow: about \(Int(secs.rounded())) seconds per review").font(.caption).foregroundStyle(Theme.warning)
                            } else {
                                Text("Forgotten \(leech.lapses) times").font(.caption).foregroundStyle(Theme.warning)
                            }
                        }
                        Spacer()
                        Button("Rewrite") { editing = leech.noteID }
                        Button("Keep") { try? model.library.keepLeech(cardID: leech.id); load() }
                            .help("I understand it now")
                        Button("Suspend") { try? model.library.setSuspended(cardID: leech.id, true); load() }
                    }
                    .padding(.vertical, Space.s)
                }
            }
        }
        .task(id: model.revision) { load() }
        .sheet(item: Binding(get: { editing.map { IdentifiedID(id: $0) } }, set: { editing = $0?.id })) { item in
            NoteEditorSheet(noteID: item.id).environmentObject(model)
        }
    }

    func load() { leeches = (try? model.library.leeches()) ?? [] }
}

struct IdentifiedID: Identifiable { let id: Int64 }

struct StatsView: View {
    @EnvironmentObject var model: AppModel
    @State private var activity: [DayActivity] = []
    @State private var retention: [(String, RetentionStats)] = []
    @State private var reviews: [(String, Int)] = []
    @State private var streak = 0
    @State private var topTags: [(String, Double?, Int, Int)] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.cards) {
                ScreenTitle(title: "Stats").padding(.bottom, Space.section - Space.cards)
                GroupBox {
                    VStack(alignment: .leading, spacing: Space.group) {
                        CardTitle(text: "Review heatmap", trailing: "\(streak)-day streak")
                        HeatmapView(activity: activity)
                    }
                }
                GroupBox {
                    VStack(alignment: .leading, spacing: Space.group) {
                        VStack(alignment: .leading, spacing: Space.pair) {
                            CardTitle(text: "True retention")
                            Text("Share of mature reviews you passed. Your target is \(Int(model.settings.desiredRetention * 100))%.")
                                .font(.callout).foregroundStyle(Theme.muted)
                        }
                        Grid(alignment: .leading, horizontalSpacing: Space.cards, verticalSpacing: Space.stack) {
                            GridRow { Text("Period").bold(); Text("Retention").bold(); Text("Reviews").bold(); Text("All answers").bold() }
                            ForEach(retention.indices, id: \.self) { i in
                                GridRow {
                                    Text(retention[i].0)
                                    Text(retention[i].1.rate.map { "\(String(format: "%.1f", $0 * 100))%" } ?? "–")
                                        .foregroundStyle(color(retention[i].1.rate))
                                    Text("\(retention[i].1.total)")
                                    Text("\(reviews[i].1)")
                                }
                            }
                        }.monospacedDigit()
                    }
                }
                if !topTags.isEmpty {
                    GroupBox {
                        VStack(alignment: .leading, spacing: Space.group) {
                            CardTitle(text: "Mastery by top-level tag")
                            VStack(alignment: .leading, spacing: Space.stack) {
                            ForEach(topTags, id: \.0) { tag, recall, studied, new in
                                HStack(spacing: Space.group) {
                                    Text(tag).lineLimit(1)
                                    Spacer()
                                    Text("\(studied) studied · \(new) new").font(.caption).foregroundStyle(.secondary)
                                    Text(recall.map { "\(Int($0 * 100))%" } ?? "–").frame(width: 48, alignment: .trailing).foregroundStyle(color(recall))
                                }
                            }
                            }
                        }
                    }
                }
            }
            .screenContainer()
        }
        .task(id: model.revision) { load() }
    }

    func color(_ r: Double?) -> Color {
        guard let r else { return .secondary }
        return r >= model.settings.desiredRetention - 0.02 ? .green : r > 0.75 ? .orange : .red
    }

    func load() {
        let lib = model.library
        let now = Date()
        let dayStart = lib.scheduler.dayStart(for: now)
        activity = (try? lib.dailyActivity(since: now.addingTimeInterval(-371 * 86400))) ?? []
        streak = (try? lib.streak()) ?? 0
        let periods: [(String, Date)] = [("Today", dayStart), ("Last 7 days", now.addingTimeInterval(-7 * 86400)),
                                         ("Last 30 days", now.addingTimeInterval(-30 * 86400)), ("Last year", now.addingTimeInterval(-365 * 86400))]
        retention = periods.map { ($0.0, (try? lib.trueRetention(since: $0.1)) ?? RetentionStats(passed: 0, total: 0)) }
        reviews = periods.map { ($0.0, (try? lib.reviewsCount(since: $0.1)) ?? 0) }
        let roots = Array(Set(model.tags.compactMap { $0.components(separatedBy: "::").first })).sorted().prefix(40)
        topTags = roots.compactMap { t in
            guard let m = try? lib.tagMastery(tag: t), m.studied + m.new > 0 else { return nil }
            return (t, m.averageRecall, m.studied, m.new)
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            LanguageSection()
            Section("Daily load") {
                Stepper("Study time budget: \(model.settings.minutesPerDay) min/day", value: $model.settings.minutesPerDay, in: 10...480, step: 10)
                Text("New cards are capped so today's reviews fit in this time.").font(.caption).foregroundStyle(.secondary)
                Stepper("Max new cards per day: \(model.settings.newCardsPerDay)", value: $model.settings.newCardsPerDay, in: 0...1000, step: 5)
            }
            Section("Memory") {
                VStack(alignment: .leading) {
                    Slider(value: $model.settings.desiredRetention, in: 0.80...0.97, step: 0.01) {
                        Text("Target retention: \(Int((model.settings.desiredRetention * 100).rounded()))%")
                    }
                    Text("90% is the recommended start. Raise it to 93-95% before an exam; above 95% costs a lot more review time for little gain.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Picker("Maximum interval", selection: $model.settings.maximumIntervalDays) {
                    Text("6 months").tag(182.0); Text("1 year").tag(365.0); Text("3 years").tag(1095.0); Text("10 years").tag(3650.0)
                }
            }
            Section("Reviewing") {
                Toggle("Two-button grading (Again / Good)", isOn: $model.settings.twoButtonGrading)
                Text("FSRS works well with two buttons, and it removes the habit of pressing Hard when you actually forgot.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Speed focus: auto-reveal answer", selection: $model.settings.autoRevealSeconds) {
                    Text("Off").tag(0.0); Text("10 s").tag(10.0); Text("15 s").tag(15.0); Text("20 s").tag(20.0); Text("30 s").tag(30.0)
                }
            }
            Section("AI agents") {
                Text("MedDeck has a built-in MCP server. Add it to Claude or another agent with the command:")
                    .font(.callout)
                Text("\(Bundle.main.executablePath ?? "/Applications/MedDeck.app/Contents/MacOS/MedDeck") mcp")
                    .font(.caption.monospaced()).textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 680)
        .onChange(of: model.settings) { _, _ in model.saveSettings() }
    }
}
