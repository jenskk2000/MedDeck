import MedDeckCore
import SwiftUI

struct BrowseView: View {
    @EnvironmentObject var model: AppModel
    @State private var query = ""
    @State private var results: [Library.NoteSummary] = []
    @State private var selected: Int64?

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                HStack(spacing: Space.stack) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search cards. Try: nephron  ·  tag:Cardio  ·  deck:Step1", text: $query)
                        .textFieldStyle(.plain)
                        .onSubmit(search)
                }
                .padding(.horizontal, Space.group).padding(.vertical, Space.s + Space.xxs)
                Divider()
                List(results, selection: $selected) { note in
                    VStack(alignment: .leading, spacing: Space.pair) {
                        Text(firstField(note)).lineLimit(2)
                        HStack(spacing: Space.s) {
                            Text(note.noteType).foregroundStyle(.secondary)
                            if note.suspendedCards > 0 { Label("locked", systemImage: "lock").foregroundStyle(.orange) }
                            Text(note.tags.prefix(2).joined(separator: " ")).foregroundStyle(.tertiary).lineLimit(1)
                        }.font(.caption)
                    }
                    .padding(.vertical, Space.xs)
                    .tag(note.id)
                }
            }
            .frame(minWidth: 320, idealWidth: 380)

            Group {
                if let selected {
                    NoteInspector(noteID: selected) { search() }.id(selected)
                } else {
                    ContentUnavailableView("Select a card", systemImage: "rectangle.on.rectangle",
                                           description: Text("Search by text, tag:Name or deck:Name."))
                }
            }
            .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(250))
            search()
        }
    }

    func firstField(_ n: Library.NoteSummary) -> String {
        let key = ["Text", "Front", "Header", "Image"].first { n.fields[$0]?.isEmpty == false }
        return stripHTML(key.flatMap { n.fields[$0] } ?? n.fields.values.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func search() { results = (try? model.library.searchNotes(query, limit: 300)) ?? [] }
}

struct NoteInspector: View {
    @EnvironmentObject var model: AppModel
    let noteID: Int64
    var onChange: () -> Void
    @State private var note: NoteContent?
    @State private var tagText = ""
    @State private var preview: RenderedCard?
    @State private var cards: [StudyCard] = []
    @State private var suspendedCount = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let preview {
                CardWebView(html: preview.answer, baseURL: model.library.mediaDirectory)
                    .frame(minHeight: 220)
                Divider()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Space.block) {
                    if let note {
                        HStack {
                            Text(note.noteType.name).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            if suspendedCount > 0 {
                                Button("Unlock") { setSuspended(false) }
                            } else {
                                Button("Suspend") { setSuspended(true) }
                            }
                        }
                        ForEach(note.fieldNames.indices, id: \.self) { i in
                            if note.noteType.kind != .imageOcclusion || note.fieldNames[i] != "Masks" {
                                VStack(alignment: .leading, spacing: Space.pair) {
                                    Text(note.fieldNames[i]).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    TextEditor(text: Binding(get: { self.note?.fields[i] ?? "" }, set: { self.note?.fields[i] = $0 }))
                                        .font(.callout.monospaced()).frame(minHeight: 44).scrollContentBackground(.hidden)
                                        .padding(Space.s).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                                }
                            }
                        }
                        VStack(alignment: .leading, spacing: Space.pair) {
                            Text("Tags").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            TextField("Tags", text: $tagText).textFieldStyle(.roundedBorder)
                        }
                        HStack {
                            Spacer()
                            Button("Save") { save() }.keyboardShortcut("s", modifiers: [.command]).buttonStyle(.borderedProminent)
                        }
                        Divider()
                        NoteLinksSection(noteID: noteID)
                    }
                }.padding(Space.ml)
            }
        }
        .onAppear(perform: load)
    }

    func load() {
        note = try? model.library.noteContent(noteID: noteID)
        tagText = note?.tags.joined(separator: " ") ?? ""
        cards = (try? model.library.db.query("SELECT \(Library.cardColumns) FROM cards c WHERE c.note_id=?", [noteID], Library.readCard)) ?? []
        suspendedCount = Int((try? model.library.db.scalarInt("SELECT COUNT(*) FROM cards WHERE note_id=? AND suspended=1", [noteID])) ?? 0)
        if let first = cards.first { preview = try? model.library.render(first) }
    }

    func save() {
        guard let note else { return }
        try? model.library.updateNote(noteID: noteID, fields: note.fields, tags: tagText.split(separator: " ").map(String.init))
        model.reload()
        load()
        onChange()
    }

    func setSuspended(_ s: Bool) {
        for c in cards { try? model.library.setSuspended(cardID: c.id, s) }
        model.reload()
        load()
        onChange()
    }
}

/// Add a Basic or Cloze card, with live card-quality hints.
struct CardComposer: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var request: ComposerRequest
    @State private var extra = ""
    @State private var tagText = ""
    @State private var deckName = "Default"
    @State private var added = 0

    init(request: ComposerRequest) {
        _request = State(initialValue: request)
        _tagText = State(initialValue: request.tags.joined(separator: " "))
    }

    var warnings: [String] {
        CardLinter.warnings(front: request.front, back: request.back, cloze: request.cloze, library: model.library)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.block) {
            HStack {
                Text("Add card").font(.title2.bold())
                Spacer()
                Picker("", selection: $request.cloze) {
                    Text("Question / Answer").tag(false)
                    Text("Cloze").tag(true)
                }.pickerStyle(.segmented).frame(width: 260)
            }
            field(request.cloze ? "Text: wrap what to hide in {{c1::…}}" : "Question", text: $request.front, height: 90)
            if request.cloze {
                HStack {
                    Button("Cloze selection…") { request.front += " {{c\(nextCloze)::}}" }
                        .help("Adds the next cloze number")
                    Text("⇧⌘C in most editors; here, type {{c\(nextCloze)::answer}}").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                field("Answer", text: $request.back, height: 70)
            }
            field("Extra (shown on the back)", text: $extra, height: 50)
            HStack(spacing: Space.group) {
                TextField("Tags", text: $tagText).textFieldStyle(.roundedBorder)
                Picker("Deck", selection: $deckName) {
                    ForEach(model.decks.map(\.name), id: \.self) { Text($0).tag($0) }
                }.frame(width: 260)
            }
            if !request.source.isEmpty {
                Label { Text(stripHTML(request.source)) } icon: { Image(systemName: "link") }.font(.caption).foregroundStyle(.secondary)
            }
            if !warnings.isEmpty {
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(warnings, id: \.self) { w in
                        Label(w, systemImage: "lightbulb").font(.callout).foregroundStyle(.orange)
                    }
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: Space.group) {
                if added > 0 { Text("Added \(added)").foregroundStyle(.green) }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") { add() }.keyboardShortcut(.return, modifiers: [.command]).buttonStyle(.borderedProminent)
            }
        }
        .controlSize(.large)
        .padding(Space.cards)
        .frame(width: 640, height: 560)
    }

    var nextCloze: Int { (Cloze.numbers(in: request.front).max() ?? 0) + 1 }

    func field(_ label: String, text: Binding<String>, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(LocalizedStringKey(label)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            TextEditor(text: text).font(.body).frame(height: height).scrollContentBackground(.hidden)
                .padding(Space.s).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
        }
    }

    func add() {
        do {
            let deck = try model.library.ensureDeck(named: deckName)
            let tags = tagText.split(separator: " ").map(String.init)
            if request.cloze {
                guard !Cloze.numbers(in: request.front).isEmpty else { model.errorMessage = String(localized: "Add a cloze like {{c1::answer}} first."); return }
                try model.library.addNote(noteTypeID: Library.clozeNoteTypeID, fields: [request.front, extra, request.source], tags: tags, deckID: deck)
            } else {
                try model.library.addNote(noteTypeID: Library.basicNoteTypeID, fields: [request.front, request.back, extra, request.source], tags: tags, deckID: deck)
            }
            added += 1
            request.front = ""
            request.back = ""
            extra = ""
            model.reload()
        } catch {
            model.errorMessage = error.localizedDescription
        }
    }
}
