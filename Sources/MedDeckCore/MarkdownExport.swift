import Foundation

/// Exports notes and lectures as plain Markdown files with YAML front matter: an open format any editor can read,
/// and a folder Obsidian opens as a vault (tags, `[[links]]`, slide links and its own graph view all work).
public struct MarkdownExport {
    public struct Result: Sendable, Equatable {
        public var notes = 0
        public var lectures = 0
        public var media = 0
        public init() {}
    }

    let library: Library
    public var scope: StudyScope = .all
    /// Copy the images and lecture PDFs the notes use (hard links where the disk allows, so no extra space).
    public var includeFiles = true

    public init(library: Library, scope: StudyScope = .all, includeFiles: Bool = true) {
        self.library = library
        self.scope = scope
        self.includeFiles = includeFiles
    }

    public func export(to folder: URL, now: Date = Date()) throws -> Result {
        let fm = FileManager.default
        let cardsDir = folder.appendingPathComponent("Cards", isDirectory: true)
        let lecturesDir = folder.appendingPathComponent("Lectures", isDirectory: true)
        let mediaDir = folder.appendingPathComponent("media", isDirectory: true)
        for d in [cardsDir, lecturesDir, mediaDir] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }

        let db = library.db
        try library.ensureLinksTable()
        let (cond, args) = library.scopeCondition(scope)
        let ids = try db.query("SELECT DISTINCT n.id FROM notes n JOIN cards c ON c.note_id = n.id WHERE \(cond) ORDER BY n.id", args) { $0.int(0) }
        let mastery = try library.noteMastery(now: now)
        let lectures = try db.query("SELECT id, title, filename FROM lectures", []) { ($0.int(0), $0.string(1), $0.string(2)) }
        let lectureFile = Dictionary(uniqueKeysWithValues: lectures.map { ($0.0, Self.fileName($0.1, id: nil)) })

        // File names first, so links between notes resolve.
        var fileFor: [Int64: String] = [:]
        var notes: [Int64: NoteContent] = [:]
        for id in ids {
            guard let n = try library.noteContent(noteID: id) else { continue }
            notes[id] = n
            fileFor[id] = Self.fileName(Library.title(fieldNames: n.fieldNames, fields: n.fields), id: id)
        }
        var result = Result()
        var media = Set<String>()
        var cardsBySlide: [Int64: [Int: [Int64]]] = [:]

        for id in ids {
            guard let note = notes[id], let file = fileFor[id] else { continue }
            let deck = try db.query("SELECT d.name FROM cards c JOIN decks d ON d.id = c.deck_id WHERE c.note_id=? LIMIT 1", [id]) { $0.string(0) }.first ?? ""
            let joined = note.fields.joined(separator: " ")
            let ref = LectureRef.find(in: joined)
            if let ref { cardsBySlide[ref.lectureID, default: [:]][ref.page, default: []].append(id) }

            var yaml = ["id: \(id)", "type: \(Self.yamlString(note.noteType.name))", "deck: \(Self.yamlString(deck))"]
            let tags = note.tags.map(Self.obsidianTag).filter { !$0.isEmpty }
            if !tags.isEmpty { yaml.append("tags:\n" + tags.map { "  - \(Self.yamlString($0))" }.joined(separator: "\n")) }
            switch mastery[id] ?? .new {
            case .new: yaml.append("mastery: new")
            case .suspended: yaml.append("mastery: suspended")
            case .studied(let r): yaml.append("mastery: \(String(format: "%.2f", r))")
            }
            if let ref, let lf = lectureFile[ref.lectureID] {
                yaml.append("lecture: \(Self.yamlString("[[Lectures/\(lf)]]"))")
                yaml.append("slide: \(ref.page + 1)")
            }

            var body = "# \(Library.title(fieldNames: note.fieldNames, fields: note.fields))\n"
            for (i, name) in note.fieldNames.enumerated() where i < note.fields.count {
                if name == "Masks" { continue }
                let md = Self.markdown(note.fields[i], lectureFile: lectureFile, media: &media)
                if md.isEmpty { continue }
                body += "\n## \(name)\n\n\(md)\n"
            }
            let out = try library.outgoingLinks(of: id).compactMap { fileFor[$0] }
            if !out.isEmpty { body += "\n## Links\n\n" + out.map { "- [[Cards/\($0)]]" }.joined(separator: "\n") + "\n" }

            let text = "---\n" + yaml.joined(separator: "\n") + "\n---\n\n" + body
            try text.write(to: cardsDir.appendingPathComponent(file + ".md"), atomically: true, encoding: .utf8)
            result.notes += 1
        }

        // One file per lecture: its slide notes and the cards made from each slide.
        for (lid, title, filename) in lectures {
            let slideNotes = try db.query("SELECT page, text FROM lecture_notes WHERE lecture_id=? AND text <> '' ORDER BY page", [lid]) {
                (Int($0.int(0)), $0.string(1))
            }
            let slides = cardsBySlide[lid] ?? [:]
            if slides.isEmpty && slideNotes.isEmpty && scope != .all { continue }
            guard let lf = lectureFile[lid] else { continue }
            var pdfName: String?
            if includeFiles {
                let src = library.lecturesDirectory.appendingPathComponent(filename)
                let dst = mediaDir.appendingPathComponent(filename)
                if fm.fileExists(atPath: src.path) { try Self.place(src, at: dst); pdfName = filename; result.media += 1 }
            }
            var text = "---\nlecture_id: \(lid)\ntitle: \(Self.yamlString(title))\ntags:\n  - lecture\n---\n\n# \(title)\n"
            if let pdfName { text += "\nPDF: [[media/\(pdfName)]]\n" }
            let pages = Set(slides.keys).union(slideNotes.map(\.0)).sorted()
            for page in pages {
                text += "\n## Slide \(page + 1)\n"
                if let pdfName { text += "\n[[media/\(pdfName)#page=\(page + 1)|Open slide \(page + 1)]]\n" }
                if let note = slideNotes.first(where: { $0.0 == page })?.1 { text += "\n\(note)\n" }
                let cards = (slides[page] ?? []).compactMap { fileFor[$0] }
                if !cards.isEmpty { text += "\n" + cards.map { "- [[Cards/\($0)]]" }.joined(separator: "\n") + "\n" }
            }
            try text.write(to: lecturesDir.appendingPathComponent(lf + ".md"), atomically: true, encoding: .utf8)
            result.lectures += 1
        }

        if includeFiles {
            for name in media.sorted() {
                let src = library.mediaDirectory.appendingPathComponent(name)
                guard fm.fileExists(atPath: src.path) else { continue }
                try Self.place(src, at: mediaDir.appendingPathComponent(name))
                result.media += 1
            }
        }
        let readme = """
        # MedDeck export

        Exported \(ISO8601DateFormatter().string(from: now)). \(result.notes) cards, \(result.lectures) lectures.

        Each card is one Markdown file in `Cards/` with its deck, tags, mastery (recall probability now) and source slide in the front matter.
        Lectures are in `Lectures/`, with slide notes and links to the cards made from each slide.
        Open this folder as a vault in Obsidian to browse it, or read it in any text editor.

        """
        try readme.write(to: folder.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        return result
    }

    // MARK: - Helpers

    static func place(_ src: URL, at dst: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
        do { try fm.linkItem(at: src, to: dst) } catch { try fm.copyItem(at: src, to: dst) }
    }

    /// A file name that is safe on every system and in Obsidian links, ending in the note id when given.
    static func fileName(_ title: String, id: Int64?) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|#^[]{}\n\r\t")
        var s = title.components(separatedBy: bad).joined(separator: " ")
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if s.count > 60 { s = String(s.prefix(60)).trimmingCharacters(in: .whitespaces) }
        if s.isEmpty { s = "Note" }
        return id.map { "\(s) (\($0))" } ?? s
    }

    /// Anki-style `A::B` tags become Obsidian nested tags `A/B`.
    static func obsidianTag(_ tag: String) -> String {
        var t = tag.replacingOccurrences(of: "::", with: "/")
        while t.hasPrefix("#") { t.removeFirst() }
        t = t.replacingOccurrences(of: "/#", with: "/")
        return t.components(separatedBy: CharacterSet(charactersIn: " ,\"'")).joined(separator: "_")
    }

    static func yamlString(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Card HTML to readable Markdown: clozes become highlights, images and slide links become Obsidian links.
    static func markdown(_ html: String, lectureFile: [Int64: String], media: inout Set<String>) -> String {
        var s = html
        // Slide links.
        let linkPattern = #"<a[^>]*href="meddeck://lecture/(\d+)(?:/(\d+))?"[^>]*>(.*?)</a>"#
        if let re = try? NSRegularExpression(pattern: linkPattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
            for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
                guard let r = Range(m.range, in: s), let idR = Range(m.range(at: 1), in: s), let lid = Int64(s[idR]) else { continue }
                let page = Range(m.range(at: 2), in: s).flatMap { Int(s[$0]) } ?? 0
                let label = Range(m.range(at: 3), in: s).map { stripHTML(String(s[$0])) } ?? "slide"
                let target = lectureFile[lid].map { "Lectures/\($0)#Slide \(page + 1)" } ?? "Lecture \(lid)"
                s.replaceSubrange(r, with: "[[\(target)|\(label)]]")
            }
        }
        // Images.
        if let re = try? NSRegularExpression(pattern: #"<img[^>]*src="([^"]+)"[^>]*>"#, options: .caseInsensitive) {
            for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
                guard let r = Range(m.range, in: s), let srcR = Range(m.range(at: 1), in: s) else { continue }
                let name = String(s[srcR])
                if name.contains("://") { s.replaceSubrange(r, with: "![](\(name))"); continue }
                media.insert(name)
                s.replaceSubrange(r, with: "![[media/\(name)]]")
            }
        }
        // A bare image file name (image occlusion's Image field).
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.contains(" "), !trimmed.contains("<"),
           ["png", "jpg", "jpeg", "gif", "webp", "svg"].contains((trimmed as NSString).pathExtension.lowercased()) {
            media.insert(trimmed)
            return "![[media/\(trimmed)]]"
        }
        s = s.replacingOccurrences(of: #"\{\{c\d+::(.*?)(::([^}]*))?\}\}"#, with: "==$1==", options: .regularExpression)
        s = s.replacingOccurrences(of: #"<br\s*/?>|</div>|</p>|</li>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"<li[^>]*>"#, with: "- ", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"</?(b|strong)>"#, with: "**", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"</?(i|em)>"#, with: "*", options: [.regularExpression, .caseInsensitive])
        s = stripHTML(s)
        for (entity, char) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
            s = s.replacingOccurrences(of: entity, with: char)
        }
        s = s.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
