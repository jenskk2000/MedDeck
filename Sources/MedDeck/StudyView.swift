import MedDeckCore
import SwiftUI
import WebKit

struct StudyView: View {
    @EnvironmentObject var model: AppModel
    let scope: StudyScope
    let minimumDay: Bool

    @State private var card: StudyCard?
    @State private var rendered: RenderedCard?
    @State private var showingAnswer = false
    @State private var shownAt = Date()
    @State private var previews: [Rating: TimeInterval] = [:]
    @State private var counts = StudyCounts()
    @State private var history: [StudyCard] = []
    @State private var editing = false
    @State private var finished = false
    @State private var reviewedThisSession = 0
    @State private var hardPresses = 0
    @State private var hardNudgeShown = false
    @Environment(\.colorScheme) private var colorScheme

    var settings: SchedulingSettings { model.settings }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if finished {
                DoneView(reviewed: reviewedThisSession) { model.studyScope = nil; model.reload() }
            } else if let rendered {
                CardWebView(html: showingAnswer ? rendered.answer : rendered.question,
                            baseURL: model.library.mediaDirectory) { url in handleLink(url) }
                Divider()
                answerBar
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.background)
        .task { loadNext() }
        .onChange(of: colorScheme) { _, _ in rerender() }
        .sheet(isPresented: $editing, onDismiss: rerender) {
            if let card { NoteEditorSheet(noteID: card.noteID).environmentObject(model) }
        }
        .task(id: showingAnswer ? -1 : (card?.id ?? 0)) {
            // Speed focus: reveal automatically after N seconds.
            guard settings.autoRevealSeconds > 0, !showingAnswer, card != nil else { return }
            try? await Task.sleep(for: .seconds(settings.autoRevealSeconds))
            if !Task.isCancelled && !showingAnswer { showingAnswer = true }
        }
    }

    var header: some View {
        HStack(spacing: Space.l) {
            Button { model.studyScope = nil; model.reload() } label: { Label("Done", systemImage: "chevron.left") }
                .keyboardShortcut(.escape, modifiers: [])
            Spacer()
            HStack(spacing: Space.m) {
                let left = counts.new + counts.learning + counts.review
                ProgressBar(value: Double(reviewedThisSession) / Double(max(reviewedThisSession + left, 1)))
                    .frame(maxWidth: 420)
                Text("\(reviewedThisSession) done · \(left) left")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.muted)
                    .fixedSize()
                    .help("New \(counts.new) · Learning \(counts.learning) · Review \(counts.review)")
                if minimumDay { Chip(text: "Minimum day", accent: true) }
            }
            Spacer()
            Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .help("Undo last answer (⌘Z)").keyboardShortcut("z", modifiers: [.command]).disabled(history.isEmpty)
            Button { editing = true } label: { Image(systemName: "pencil") }
                .help("Edit this note (E)").keyboardShortcut("e", modifiers: []).disabled(card == nil)
            Button { suspend() } label: { Image(systemName: "pause.circle") }
                .help("Suspend this card (@)").keyboardShortcut("2", modifiers: [.shift]).disabled(card == nil)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Theme.muted)
        .padding(.horizontal, Space.inset).padding(.vertical, Space.group)
    }

    @ViewBuilder var answerBar: some View {
        HStack(spacing: Space.m) {
            if !showingAnswer {
                Button { showingAnswer = true } label: { Text("Show answer") }
                .buttonStyle(PillButtonStyle(minWidth: 260))
                .keyboardShortcut(.space, modifiers: [])
            } else {
                gradeButton(.again, key: "1")
                if !settings.twoButtonGrading { gradeButton(.hard, key: "2") }
                gradeButton(.good, key: "3", primary: true, extraKey: .space)
                if !settings.twoButtonGrading { gradeButton(.easy, key: "4") }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.inset)
        .background(Theme.background)
        .overlay(alignment: .top) {
            if hardNudgeShown {
                Text("Tip: Hard means you remembered with effort. If you forgot, press Again; FSRS learns faster from honest Agains.")
                    .font(.callout).padding(.horizontal, Space.group).padding(.vertical, Space.stack).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .offset(y: -54)
                    .onTapGesture { hardNudgeShown = false }
            }
        }
    }

    func gradeButton(_ rating: Rating, key: Character, primary: Bool = false, extraKey: KeyEquivalent? = nil) -> some View {
        Button { answer(rating) } label: {
            VStack(spacing: Space.xxs) {
                Text(LocalizedStringKey(rating.label)).font(.system(size: 15, weight: .semibold))
                Text("\(extraKey != nil ? "\(key) / " + String(localized: "Space") : String(key)) · \(previews[rating].map(formatInterval) ?? "")")
                    .font(.caption).opacity(0.7)
            }
        }
        .buttonStyle(PillButtonStyle(kind: primary ? .primary : .secondary,
                                     minWidth: settings.twoButtonGrading ? 200 : 130))
        .keyboardShortcut(KeyEquivalent(key), modifiers: [])
        .background { if let extraKey { Button("") { answer(rating) }.keyboardShortcut(extraKey, modifiers: []).hidden() } }
    }

    // MARK: - Actions

    func loadNext() {
        let lib = model.library
        counts = (try? lib.counts(scope: scope)) ?? StudyCounts()
        if minimumDay { counts.new = 0 }
        guard let next = try? lib.nextCard(scope: scope, minimumDay: minimumDay) else {
            finished = true
            card = nil
            return
        }
        card = next
        showingAnswer = false
        shownAt = Date()
        previews = lib.scheduler(forCard: next.id).preview(next.schedule, now: Date())
        rerender()
    }

    func rerender() {
        guard let card else { return }
        rendered = try? model.library.render(card, nightMode: colorScheme == .dark)
    }

    func answer(_ rating: Rating) {
        guard let card, showingAnswer else { return }
        do {
            try model.library.answer(card, rating: rating, duration: min(Date().timeIntervalSince(shownAt), 120))
            history.append(card)
            reviewedThisSession += 1
            if rating == .hard { hardPresses += 1 }
            if reviewedThisSession >= 20, Double(hardPresses) / Double(reviewedThisSession) > 0.2, !UserDefaults.standard.bool(forKey: "hardNudgeShown") {
                UserDefaults.standard.set(true, forKey: "hardNudgeShown")
                hardNudgeShown = true
            }
            loadNext()
        } catch {
            model.errorMessage = error.localizedDescription
        }
    }

    func undo() {
        guard let prev = history.popLast() else { return }
        try? model.library.undo(prev)
        reviewedThisSession = max(0, reviewedThisSession - 1)
        finished = false
        card = prev
        showingAnswer = false
        previews = model.library.scheduler(forCard: prev.id).preview(prev.schedule, now: Date())
        counts = (try? model.library.counts(scope: scope)) ?? counts
        rerender()
    }

    func suspend() {
        guard let card else { return }
        try? model.library.setSuspended(cardID: card.id, true)
        model.toast = String(localized: "Card suspended")
        loadNext()
    }

    func handleLink(_ url: URL) {
        // meddeck://lecture/<id>/<page> opens the source slide.
        guard url.scheme == "meddeck", url.host == "lecture" else { NSWorkspace.shared.open(url); return }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard let id = parts.first.flatMap({ Int64($0) }) else { return }
        let page = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        model.studyScope = nil
        model.selection = .lectures
        model.openLecture = LectureTarget(id: id, page: page)
    }
}

struct DoneView: View {
    let reviewed: Int
    let close: () -> Void
    var body: some View {
        VStack(spacing: Space.cards) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 54)).foregroundStyle(Theme.accent)
            VStack(spacing: Space.stack) {
                Text("Done for now").font(.system(size: 34, weight: .bold)).tracking(-0.6)
                Text(reviewed > 0 ? "You answered ^[\(reviewed) card](inflect: true) this session." : "Nothing is due here right now.")
                    .foregroundStyle(Theme.muted)
            }
            Button("Back to Today", action: close).buttonStyle(.pill).keyboardShortcut(.return, modifiers: [])
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A WKWebView that never takes keyboard focus, so study shortcuts always work.
final class PassiveWebView: WKWebView {
    override var acceptsFirstResponder: Bool { false }
}

struct CardWebView: NSViewRepresentable {
    let html: String
    let baseURL: URL
    var onLink: (URL) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(onLink: onLink) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.preferences.isElementFullscreenEnabled = false
        let web = PassiveWebView(frame: .zero, configuration: config)
        web.setValue(false, forKey: "drawsBackground")
        web.navigationDelegate = context.coordinator
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        context.coordinator.onLink = onLink
        guard context.coordinator.lastHTML != html else { return }
        context.coordinator.lastHTML = html
        let file = baseURL.appendingPathComponent("_meddeck_card.html")
        try? html.write(to: file, atomically: true, encoding: .utf8)
        web.loadFileURL(file, allowingReadAccessTo: baseURL)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastHTML = ""
        var onLink: (URL) -> Void
        init(onLink: @escaping (URL) -> Void) { self.onLink = onLink }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url, !url.isFileURL || url.fragment == nil {
                if url.isFileURL { decisionHandler(.allow); return }
                onLink(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}

struct NoteEditorSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let noteID: Int64
    @State private var note: NoteContent?
    @State private var tagText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Space.inset) {
            Text("Edit note").font(.title2.bold())
            if let note {
                Text(note.noteType.name).font(.caption).foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.block) {
                        ForEach(note.fieldNames.indices, id: \.self) { i in
                            if note.noteType.kind != .imageOcclusion || note.fieldNames[i] != "Masks" {
                                VStack(alignment: .leading, spacing: Space.xs) {
                                    Text(note.fieldNames[i]).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    TextEditor(text: Binding(get: { self.note?.fields[i] ?? "" }, set: { self.note?.fields[i] = $0 }))
                                        .font(.body.monospaced())
                                        .frame(minHeight: 54)
                                        .scrollContentBackground(.hidden)
                                        .padding(Space.s)
                                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                                }
                            }
                        }
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text("Tags (space separated)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            TextField("Tags", text: $tagText).textFieldStyle(.roundedBorder)
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut("s", modifiers: [.command]).buttonStyle(.borderedProminent)
            }
        }
        .padding(Space.cards)
        .frame(width: 620, height: 520)
        .onAppear {
            note = try? model.library.noteContent(noteID: noteID)
            tagText = note?.tags.joined(separator: " ") ?? ""
        }
    }

    func save() {
        guard let note else { return }
        try? model.library.updateNote(noteID: noteID, fields: note.fields, tags: tagText.split(separator: " ").map(String.init))
        model.reload()
        dismiss()
    }
}
