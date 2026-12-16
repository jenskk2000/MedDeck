import AppKit
import MedDeckCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct Lecture: Identifiable, Hashable {
    let id: Int64
    var title: String
    let filename: String
    var lastPage: Int
    var tag: String
}

extension Library {
    func lectures() throws -> [Lecture] {
        try db.query("SELECT id, title, filename, last_page, tag FROM lectures ORDER BY added DESC") {
            Lecture(id: $0.int(0), title: $0.string(1), filename: $0.string(2), lastPage: Int($0.int(3)), tag: $0.string(4))
        }
    }

    func addLecture(from url: URL) throws -> Int64 {
        let fm = FileManager.default
        let name = "\(UUID().uuidString.prefix(8))-\(url.lastPathComponent)"
        try fm.copyItem(at: url, to: lecturesDirectory.appendingPathComponent(name))
        try db.run("INSERT INTO lectures (title, filename, added) VALUES (?,?,?)",
                   [url.deletingPathExtension().lastPathComponent, name, Date().timeIntervalSince1970])
        return db.lastInsertRowID
    }

    func lectureNote(_ lecture: Int64, page: Int) -> String {
        (try? db.query("SELECT text FROM lecture_notes WHERE lecture_id=? AND page=?", [lecture, page]) { $0.string(0) })?.first ?? ""
    }

    func setLectureNote(_ lecture: Int64, page: Int, text: String) {
        try? db.run("INSERT OR REPLACE INTO lecture_notes (lecture_id, page, text) VALUES (?,?,?)", [lecture, page, text])
    }
}

/// Lecture PDFs: read, highlight, take notes per slide and make cards straight from the slide.
struct LecturesView: View {
    @EnvironmentObject var model: AppModel
    @State private var lectures: [Lecture] = []
    @State private var selected: Int64?

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(lectures, selection: $selected) { l in
                    VStack(alignment: .leading, spacing: Space.pair) {
                        Text(l.title).lineLimit(2)
                        if !l.tag.isEmpty { Text(l.tag).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    }.tag(l.id)
                }
                Divider()
                Button { model.showLectureImporter = true } label: { Label("Add lecture PDF", systemImage: "plus") }
                    .buttonStyle(.borderless)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Space.group).padding(.vertical, Space.s + Space.xxs)
            }
            .frame(minWidth: 200, idealWidth: 240, maxWidth: 320)

            Group {
                if let id = selected, let lecture = lectures.first(where: { $0.id == id }) {
                    LectureReader(lecture: lecture) { load() }.id(id)
                } else {
                    ContentUnavailableView {
                        Label("Your lectures", systemImage: "doc.richtext")
                    } description: {
                        Text("Add a lecture PDF to read it, highlight it, take notes per slide and turn slides into cards.")
                    } actions: {
                        Button("Add lecture PDF") { model.showLectureImporter = true }.buttonStyle(.borderedProminent)
                    }
                }
            }
            .frame(minWidth: 600, maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: model.revision) { load() }
        .fileImporter(isPresented: $model.showLectureImporter, allowedContentTypes: [.pdf]) { result in
            guard case .success(let url) = result else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let id = try model.library.addLecture(from: url)
                load()
                selected = id
            } catch { model.errorMessage = error.localizedDescription }
        }
        .onChange(of: model.openLecture) { _, target in openTarget(target) }
        .onAppear { openTarget(model.openLecture) }
    }

    func load() { lectures = (try? model.library.lectures()) ?? [] }

    func openTarget(_ target: LectureTarget?) {
        guard let target else { return }
        load()
        selected = target.id
        try? model.library.db.run("UPDATE lectures SET last_page=? WHERE id=?", [target.page, target.id])
        model.openLecture = nil
        load()
    }
}

final class PDFController: ObservableObject {
    weak var view: PDFView?
    @Published var pageIndex = 0
    @Published var hasSelection = false
}

struct PDFKitView: NSViewRepresentable {
    let document: PDFDocument
    let controller: PDFController
    let startPage: Int

    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.document = document
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.backgroundColor = .underPageBackgroundColor
        controller.view = v
        if let page = document.page(at: min(startPage, max(document.pageCount - 1, 0))) { v.go(to: page) }
        NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: v, queue: .main) { _ in
            if let p = v.currentPage { controller.pageIndex = document.index(for: p) }
        }
        NotificationCenter.default.addObserver(forName: .PDFViewSelectionChanged, object: v, queue: .main) { _ in
            controller.hasSelection = !(v.currentSelection?.string ?? "").isEmpty
        }
        return v
    }

    func updateNSView(_ nsView: PDFView, context: Context) {}
}

struct LectureReader: View {
    @EnvironmentObject var model: AppModel
    @State var lecture: Lecture
    var onChange: () -> Void
    @StateObject private var controller = PDFController()
    @State private var document: PDFDocument?
    @State private var noteText = ""
    @State private var showNotes = true
    @State private var lockedCount = 0

    var fileURL: URL { model.library.lecturesDirectory.appendingPathComponent(lecture.filename) }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            HSplitView {
                if let document {
                    PDFKitView(document: document, controller: controller, startPage: lecture.lastPage)
                        .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if showNotes { notesPanel.frame(minWidth: 220, idealWidth: 280, maxWidth: 380) }
            }
        }
        .onAppear {
            document = PDFDocument(url: fileURL)
            noteText = model.library.lectureNote(lecture.id, page: lecture.lastPage)
            refreshLocked()
        }
        .onChange(of: controller.pageIndex) { old, new in
            model.library.setLectureNote(lecture.id, page: old, text: noteText)
            noteText = model.library.lectureNote(lecture.id, page: new)
            try? model.library.db.run("UPDATE lectures SET last_page=? WHERE id=?", [new, lecture.id])
        }
        .onDisappear {
            model.library.setLectureNote(lecture.id, page: controller.pageIndex, text: noteText)
            saveDocument()
        }
    }

    var toolbar: some View {
        HStack(spacing: Space.s) {
            Text(lecture.title).font(.headline).lineLimit(1)
            Text("Slide \(controller.pageIndex + 1) of \(document?.pageCount ?? 0)").foregroundStyle(.secondary).monospacedDigit()
            Spacer()
            Button { highlight(.yellow) } label: { Label("Highlight", systemImage: "highlighter") }
                .disabled(!controller.hasSelection).help("Highlight the selected text")
            Menu {
                Button("Cloze from selection") { makeCard(cloze: true) }
                Button("Question with selection as answer") { makeCard(cloze: false) }
                Button("Blank card for this slide") { model.composer = ComposerRequest(source: sourceHTML, tags: lectureTags) }
                Divider()
                Button("Image occlusion of this slide") { occludeSlide() }
            } label: { Label("Make card", systemImage: "rectangle.badge.plus") }
            .fixedSize()
            .help("Turn this slide into cards. Each card links back here.")
            Toggle(isOn: $showNotes) { Image(systemName: "sidebar.right") }.toggleStyle(.button).help("Slide notes")
        }
        .padding(.horizontal, Space.ml).padding(.vertical, Space.group)
    }

    var notesPanel: some View {
        VStack(alignment: .leading, spacing: Space.group) {
            Text("Notes for slide \(controller.pageIndex + 1)").font(.headline)
            TextEditor(text: $noteText)
                .font(.body).scrollContentBackground(.hidden).padding(Space.s)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
            Divider().padding(.vertical, Space.xs)
            VStack(alignment: .leading, spacing: Space.stack) {
                VStack(alignment: .leading, spacing: Space.pair) {
                Text("Lecture sync").font(.headline)
                Text("Link this lecture to a tag from your premade deck to unlock the cards you were just taught.")
                    .font(.caption).foregroundStyle(.secondary)
                }
                TextField("Tag, e.g. #AK_Step1_v12::#B&B::Cardio", text: $lecture.tag)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(saveTag)
                if lockedCount > 0 {
                    Button { unlock() } label: { Label("Unlock \(lockedCount) matching cards", systemImage: "lock.open") }
                        .buttonStyle(.borderedProminent)
                } else if !lecture.tag.isEmpty {
                    Text("No locked cards for this tag.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(Space.ml)
    }

    var lectureTags: [String] {
        let base = lecture.title.replacingOccurrences(of: " ", with: "_")
        return ["Lecture::\(base)"]
    }

    var sourceHTML: String {
        "<a href=\"meddeck://lecture/\(lecture.id)/\(controller.pageIndex)\">\(lecture.title) · slide \(controller.pageIndex + 1)</a>"
    }

    func highlight(_ color: NSColor) {
        guard let sel = controller.view?.currentSelection else { return }
        for line in sel.selectionsByLine() {
            guard let page = line.pages.first else { continue }
            let a = PDFAnnotation(bounds: line.bounds(for: page), forType: .highlight, withProperties: nil)
            a.color = color.withAlphaComponent(0.45)
            page.addAnnotation(a)
        }
        controller.view?.clearSelection()
        saveDocument()
    }

    func makeCard(cloze: Bool) {
        let text = (controller.view?.currentSelection?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if cloze {
            model.composer = ComposerRequest(front: "{{c1::\(text)}}", cloze: true, source: sourceHTML, tags: lectureTags)
        } else {
            model.composer = ComposerRequest(front: "", back: text, cloze: false, source: sourceHTML, tags: lectureTags)
        }
    }

    func occludeSlide() {
        guard let page = controller.view?.currentPage else { return }
        let bounds = page.bounds(for: .mediaBox)
        let scale: CGFloat = 2
        let image = page.thumbnail(of: NSSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox)
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        do {
            let name = try model.addMedia(data: png, preferredName: "\(lecture.title)-slide\(controller.pageIndex + 1).png".replacingOccurrences(of: "/", with: "-"))
            model.occlusion = OcclusionRequest(imageFilename: name, source: sourceHTML, tags: lectureTags)
        } catch { model.errorMessage = error.localizedDescription }
    }

    func saveDocument() { document?.write(to: fileURL) }

    func saveTag() {
        try? model.library.db.run("UPDATE lectures SET tag=? WHERE id=?", [lecture.tag.trimmingCharacters(in: .whitespaces), lecture.id])
        refreshLocked()
        onChange()
    }

    func refreshLocked() {
        let t = lecture.tag.trimmingCharacters(in: .whitespaces)
        lockedCount = t.isEmpty ? 0 : ((try? model.library.suspendedCount(scope: .tag(t))) ?? 0)
    }

    func unlock() {
        saveTag()
        let n = (try? model.library.unlock(scope: .tag(lecture.tag.trimmingCharacters(in: .whitespaces)))) ?? 0
        model.toast = String(localized: "Unlocked \(n) cards for \(lecture.title)")
        model.reload()
        refreshLocked()
    }
}
