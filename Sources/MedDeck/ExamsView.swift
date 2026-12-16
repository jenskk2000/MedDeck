import MedDeckCore
import SwiftUI

// MARK: - Exam plan

struct ExamsView: View {
    @EnvironmentObject var model: AppModel
    @State private var exams: [Exam] = []
    @State private var readiness: [Int64: ExamReadiness] = [:]
    @State private var editing: Exam?
    @State private var semesterSetup = false
    @State private var confirmUnlock: Exam?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.cards) {
                VStack(alignment: .leading, spacing: Space.stack) {
                    ScreenTitle(title: "Exams")
                    Text("Add your exams and link them to tags or decks. Two weeks before an exam, its cards aim for a higher retention and no interval jumps past the exam day. Afterwards everything goes back to normal.")
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: 640, alignment: .leading)
                }
                HStack(spacing: Space.group) {
                    Button {
                        editing = Exam(name: "", date: Calendar.current.date(byAdding: .day, value: 30, to: .now) ?? .now)
                    } label: { Label("Add exam", systemImage: "plus") }
                        .buttonStyle(.pill)
                    Button { semesterSetup = true } label: { Label("Set up my AU semester…", systemImage: "graduationcap") }
                        .buttonStyle(.pillSecondary)
                }

                if exams.isEmpty {
                    ContentUnavailableView("No exams yet", systemImage: "calendar.badge.clock",
                                           description: Text("Pick your semester at Aarhus University to add its courses, or add an exam by hand."))
                        .frame(maxWidth: .infinity).padding(.top, Space.section)
                }
                ForEach(exams) { exam in
                    ExamCard(exam: exam, readiness: readiness[exam.id],
                             study: { model.startStudy(.exam(exam.id)) },
                             edit: { editing = exam },
                             unlock: { confirmUnlock = exam })
                }
            }
            .screenContainer()
        }
        .background(Theme.background)
        .task(id: model.revision) { load() }
        .sheet(item: $editing) { exam in ExamEditor(exam: exam) { load() }.environmentObject(model) }
        .sheet(isPresented: $semesterSetup) { SemesterSetupSheet { load() }.environmentObject(model) }
        .confirmationDialog("Unlock the suspended cards for this exam?", isPresented: Binding(get: { confirmUnlock != nil }, set: { if !$0 { confirmUnlock = nil } })) {
            Button("Unlock cards") {
                if let e = confirmUnlock {
                    let n = (try? model.library.unlockExamCards(e)) ?? 0
                    model.toast = String(localized: "Unlocked \(n) cards. A snapshot was saved first.")
                    model.reload()
                }
            }
        } message: {
            Text("They become new cards. Only unlock what has been taught: new cards close to an exam cost a lot of reviews.")
        }
    }

    func load() {
        exams = (try? model.library.upcomingExams()) ?? []
        var r: [Int64: ExamReadiness] = [:]
        for e in exams { r[e.id] = try? model.library.examReadiness(e) }
        readiness = r
    }
}

struct ExamCard: View {
    let exam: Exam
    let readiness: ExamReadiness?
    var study: () -> Void
    var edit: () -> Void
    var unlock: () -> Void

    var body: some View {
        let days = exam.daysLeft(from: .now)
        VStack(alignment: .leading, spacing: Space.block) {
            HStack(alignment: .firstTextBaseline, spacing: Space.block) {
                VStack(alignment: .leading, spacing: Space.pair) {
                    Text(exam.name).font(.title2.bold())
                    Text("\(exam.date.formatted(Date.FormatStyle(date: .complete, time: .omitted).locale(Locale(identifier: "da_DK")))) · \(formatName(exam.format))")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: Space.pair) {
                    Text(days == 0 ? String(localized: "Today") : days == 1 ? String(localized: "1 day") : String(localized: "\(days) days")).font(.title2.bold().monospacedDigit())
                    if exam.isActive(at: .now) {
                        Chip(text: "Exam mode", accent: true)
                    } else {
                        Text("Exam mode from \(exam.rampStart.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(Locale(identifier: "da_DK"))))").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let r = readiness {
                if r.totalCards == 0 {
                    Text("No cards are linked yet. Edit the exam and pick the tags or decks it covers.").foregroundStyle(.secondary)
                } else {
                    HStack(alignment: .top, spacing: Space.cards) {
                        Metric(value: r.predictedRecallAll.map { "\(Int(($0 * 100).rounded()))%" } ?? "–", label: "Expected recall on the day")
                        Metric(value: "\(r.studiedCards)", label: "Studied")
                        Metric(value: "\(r.unseenCards)", label: "Not seen yet")
                        Metric(value: "\(r.suspendedCards)", label: "Still suspended")
                    }
                    if let all = r.predictedRecallAll {
                        ProgressBar(value: all, tint: all >= exam.retention - 0.05 ? Theme.accent : Theme.warning)
                    }
                }
            }
            Text(tip(for: exam.format)).font(.callout).foregroundStyle(.secondary)
            HStack(spacing: Space.group) {
                Button(action: study) { Label("Study for this exam", systemImage: "play.fill") }
                    .buttonStyle(.pill)
                    .disabled((readiness?.totalCards ?? 0) == (readiness?.suspendedCards ?? 0))
                if (readiness?.suspendedCards ?? 0) > 0 {
                    Button(action: unlock) { Label("Unlock \(readiness?.suspendedCards ?? 0) cards", systemImage: "lock.open") }
                        .buttonStyle(.pillSecondary)
                }
                Spacer()
                Button("Edit", action: edit)
            }
        }
        .padding(Space.inset)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.border))
    }

    func tip(for format: ExamFormat) -> String {
        switch format {
        case .mcq: return String(localized: "MCQ: recognition is not enough. Do practice questions and send the ones you miss to your cards (Missed questions).")
        case .written: return String(localized: "Written: practise writing full answers to old exam questions. Cards keep the facts; old sets train the structure.")
        case .oral: return String(localized: "Oral: explain each topic out loud from a blank page. Use cards for the details you keep forgetting.")
        case .osce: return String(localized: "OSCE: rehearse stations with a fellow student. Cards for algorithms, red flags and normal values.")
        case .practical: return String(localized: "Practical: image occlusion of specimens and slides works well. Study the real thing in the lab too.")
        case .assignment: return String(localized: "Assignment: cards help less here. Keep your reviews short and spend the time writing.")
        }
    }
}

func formatName(_ f: ExamFormat) -> String {
    f.danishName
}

struct Metric: View {
    let value: String
    let label: LocalizedStringKey
    var body: some View {
        VStack(alignment: .leading, spacing: Space.pair) {
            Text(value).font(.title3.bold().monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct ExamEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State var exam: Exam
    var onSave: () -> Void
    @State private var tagText = ""
    @State private var course: String = ""

    init(exam: Exam, onSave: @escaping () -> Void) {
        _exam = State(initialValue: exam)
        _tagText = State(initialValue: exam.tags.joined(separator: " "))
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Picker("AU course", selection: $course) {
                    Text("None").tag("")
                    ForEach(AUCurriculum.semesters) { sem in
                        Section(sem.title) {
                            ForEach(sem.courses) { c in Text(c.name).tag(c.id) }
                        }
                    }
                }
                .onChange(of: course) { _, id in
                    guard let c = AUCurriculum.courses.first(where: { $0.id == id }) else { return }
                    if exam.name.isEmpty || AUCurriculum.courses.contains(where: { $0.name == exam.name }) { exam.name = c.name }
                    if !tagText.contains(c.tag) { tagText = (tagText + " " + c.tag).trimmingCharacters(in: .whitespaces) }
                }
                TextField("Name", text: $exam.name)
                DatePicker("Date", selection: $exam.date, displayedComponents: .date)
                Picker("Format", selection: $exam.format) {
                    ForEach(ExamFormat.allCases) { Text(formatName($0)).tag($0) }
                }
                .onChange(of: exam.format) { _, f in exam.retention = f.suggestedRetention }
                TextField("Tags (space separated)", text: $tagText, prompt: Text("e.g. AU::B2 Anatomy::Heart"))
                Picker("Deck", selection: Binding(get: { exam.deckIDs.first ?? 0 }, set: { exam.deckIDs = $0 == 0 ? [] : [$0] })) {
                    Text("None").tag(Int64(0))
                    ForEach(model.decks) { Text($0.name).tag($0.id) }
                }
                VStack(alignment: .leading) {
                    Slider(value: $exam.retention, in: 0.85...0.97, step: 0.01) {
                        Text("Target retention in exam mode: \(Int((exam.retention * 100).rounded()))%")
                    }
                    Text("Higher means more reviews in the last weeks. 93–94% is a good target for most exams.").font(.caption).foregroundStyle(.secondary)
                }
                Stepper("Exam mode starts \(exam.rampDays) days before", value: $exam.rampDays, in: 3...42)
            }
            .formStyle(.grouped)
            HStack(spacing: Space.group) {
                if exam.id != 0 {
                    Button("Delete exam", role: .destructive) {
                        try? model.library.deleteExam(id: exam.id)
                        onSave(); dismiss()
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    exam.tags = tagText.split(separator: " ").map(String.init)
                    if exam.name.trimmingCharacters(in: .whitespaces).isEmpty { exam.name = String(localized: "Exam") }
                    do { try model.library.saveExam(exam); onSave(); model.reload(); dismiss() }
                    catch { model.errorMessage = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 560, height: 560)
    }
}

/// "Which semester are you on?" — adds the semester's courses as exams and, if wanted, as decks.
struct SemesterSetupSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    var onDone: () -> Void
    @State private var semester = AUCurriculum.semesters[0].id
    @State private var dates: [String: Date] = [:]
    @State private var formats: [String: ExamFormat] = [:]
    @State private var createDecks = true

    var current: AUCurriculum.Semester { AUCurriculum.semesters.first { $0.id == semester } ?? AUCurriculum.semesters[0] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Picker("Semester", selection: $semester) {
                    ForEach(AUCurriculum.semesters) { Text($0.title).tag($0.id) }
                }
                Section("Exam dates") {
                    ForEach(current.courses) { c in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(c.name)
                                Text("\(c.ects) ECTS · #\(c.tag)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Picker("", selection: Binding(get: { formats[c.id] ?? .written }, set: { formats[c.id] = $0 })) {
                                ForEach(ExamFormat.allCases) { Text(formatName($0)).tag($0) }
                            }
                            .labelsHidden().frame(width: 120)
                            DatePicker("", selection: Binding(get: { dates[c.id] ?? defaultDate }, set: { dates[c.id] = $0 }), displayedComponents: .date)
                                .labelsHidden()
                        }
                    }
                    Text("Check the dates and formats in your exam plan on Brightspace / mitstudie.au.dk.").font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Also create a deck for each course", isOn: $createDecks)
            }
            .formStyle(.grouped)
            HStack(spacing: Space.group) {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add \(current.courses.count) exams") { save() }.keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 620, height: 520)
    }

    var defaultDate: Date {
        // Exams at AU fall in January and June.
        let cal = Calendar.current
        let now = Date.now
        let month = cal.component(.month, from: now)
        let year = cal.component(.year, from: now)
        let comps = month <= 1 ? DateComponents(year: year, month: 1, day: 15)
            : month <= 6 ? DateComponents(year: year, month: 6, day: 15)
            : DateComponents(year: year + 1, month: 1, day: 15)
        return cal.date(from: comps) ?? now
    }

    func save() {
        do {
            for c in current.courses {
                var decks: [Int64] = []
                if createDecks { decks = [try model.library.ensureDeck(named: c.deckName)] }
                try model.library.saveExam(Exam(name: c.name, date: dates[c.id] ?? defaultDate, format: formats[c.id] ?? .written,
                                                tags: [c.tag], deckIDs: decks))
            }
            model.reload()
            onDone()
            dismiss()
        } catch { model.errorMessage = error.localizedDescription }
    }
}

/// Shown on Today when an exam is coming up.
struct ExamBanner: View {
    @EnvironmentObject var model: AppModel
    @State private var exam: Exam?
    @State private var readiness: ExamReadiness?

    var body: some View {
        // A VStack (not Group) so the .task below runs even before an exam is loaded.
        VStack(spacing: 0) {
            if let exam {
                HStack(spacing: Space.group) {
                    Image(systemName: exam.isActive(at: .now) ? "flame.fill" : "calendar").font(.title2)
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: Space.pair) {
                        let days = exam.daysLeft(from: .now)
                        Text(days == 0 ? String(localized: "\(exam.name) is today")
                             : days == 1 ? String(localized: "\(exam.name) in 1 day")
                             : String(localized: "\(exam.name) in \(days) days")).font(.headline)
                        if let r = readiness?.predictedRecallAll {
                            Text("Expected recall on the day: \(Int((r * 100).rounded()))%").font(.callout).foregroundStyle(.secondary)
                        } else {
                            Text("No cards linked to this exam yet.").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Exams") { model.selection = .exams }.buttonStyle(.pillSecondary)
                    Button("Study for exam") { model.startStudy(.exam(exam.id)) }.buttonStyle(.pill)
                }
                .padding(Space.inset)
                .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            }
        }
        .task(id: model.revision) {
            exam = (try? model.library.upcomingExams())?.first { $0.daysLeft(from: .now) <= 30 }
            readiness = exam.flatMap { try? model.library.examReadiness($0) }
        }
    }
}

// MARK: - Safe deck update

struct DeckUpdateRequest: Identifiable {
    let id = UUID()
    let url: URL
}

struct DeckUpdateSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    let request: DeckUpdateRequest
    @State private var summary: DeckUpdateSummary?
    @State private var status = String(localized: "Comparing with your library…")
    @State private var working = true

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text("Update \(request.url.deletingPathExtension().lastPathComponent)").font(.title2.bold())
            Text("Updates the deck's own content and adds new cards. Your personal fields, notes you edited, your tags, suspended cards and all your review history stay as they are. A snapshot is saved first.")
                .foregroundStyle(.secondary)
            if let s = summary {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                    GridRow { Text("New notes"); Text("\(s.newNotes)").bold() }
                    GridRow { Text("Notes with changes"); Text("\(s.updatedNotes)").bold() }
                    GridRow { Text("Unchanged"); Text("\(s.unchangedNotes)").bold() }
                    GridRow { Text("Your edits kept"); Text("\(s.keptLocalEdits)").bold() }
                    GridRow { Text("New cards (arrive suspended)"); Text("\(s.newCards)").bold() }
                }
                if !s.protectedFields.isEmpty {
                    Text("Never overwritten: \(s.protectedFields.joined(separator: ", "))").font(.callout).foregroundStyle(.secondary)
                }
                if !s.samples.isEmpty {
                    Text("Examples of changes").font(.headline)
                    List(s.samples) { c in
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text(c.field).font(.caption.bold()).foregroundStyle(.secondary)
                            Text(c.before).strikethrough().foregroundStyle(.red.opacity(0.8)).lineLimit(3)
                            Text(c.after).foregroundStyle(.green).lineLimit(3)
                        }
                    }
                    .frame(minHeight: 160)
                }
                if s.applied { Label("Update applied", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            } else {
                HStack { ProgressView().controlSize(.small); Text(status) }
            }
            Spacer(minLength: 0)
            HStack(spacing: Space.group) {
                if working, summary != nil { ProgressView().controlSize(.small); Text(status).foregroundStyle(.secondary) }
                Spacer()
                Button(summary?.applied == true ? String(localized: "Done") : String(localized: "Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if summary?.applied != true {
                    Button("Apply update") { run(apply: true) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(working || summary == nil || (summary!.newNotes + summary!.updatedNotes + summary!.newCards) == 0)
                }
            }
        }
        .padding(Space.xl)
        .frame(width: 620, height: 560)
        .task { run(apply: false) }
    }

    func run(apply: Bool) {
        working = true
        let lib = model.library
        let url = request.url
        Task.detached {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let s = try ApkgImporter(library: lib).updatePackage(at: url, apply: apply) { msg in
                    Task { @MainActor in status = msg }
                }
                await MainActor.run {
                    summary = s
                    working = false
                    if apply { model.reload() }
                }
            } catch {
                await MainActor.run {
                    working = false
                    model.errorMessage = error.localizedDescription
                    dismiss()
                }
            }
        }
    }
}

// MARK: - Missed questions (Q-bank)

struct MissedQuestionsSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var input = ""
    @State private var preview: MissedQuestionsResult?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Missed questions").font(.title2.bold())
            Text("Paste the ids of the questions you got wrong in a question bank. Cards tagged with those ids (as in AnKing) are unlocked and tagged #missed with today's date, so you can study them as a group.")
                .foregroundStyle(.secondary)
            TextEditor(text: $input)
                .font(.body.monospaced())
                .frame(minHeight: 120)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                .onChange(of: input) { _, v in preview = try? model.library.markMissedQuestions(v, apply: false) }
            if let p = preview, !(p.matchedIDs.isEmpty && p.unmatchedIDs.isEmpty) {
                Text("\(p.matchedIDs.count) ids match \(p.cards) cards, \(p.unlocked) of them suspended.")
                if !p.unmatchedIDs.isEmpty {
                    Text("No cards for: \(p.unmatchedIDs.prefix(20).joined(separator: ", "))").font(.callout).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: Space.group) {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Unlock and tag") {
                    do {
                        let r = try model.library.markMissedQuestions(input)
                        model.reload()
                        model.toast = String(localized: "Unlocked \(r.unlocked) cards, tagged \(r.tag).")
                        dismiss()
                    } catch { model.errorMessage = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
                .disabled((preview?.cards ?? 0) == 0)
            }
        }
        .padding(Space.xl)
        .frame(width: 560, height: 420)
    }
}
