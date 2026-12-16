import Foundation

// MARK: - Safe re-import of an updated shared deck (e.g. a new AnKing version)

/// One field that an update would change, for the diff screen.
public struct FieldChange: Identifiable, Sendable, Equatable {
    public let id: Int
    public let noteID: Int64
    public let field: String
    public let before: String
    public let after: String
}

public struct DeckUpdateSummary: Sendable, Equatable {
    /// Notes the update adds.
    public var newNotes = 0
    /// Existing notes whose content or tags change.
    public var updatedNotes = 0
    public var unchangedNotes = 0
    /// Notes you edited yourself: their content is kept, only new tags are added.
    public var keptLocalEdits = 0
    /// New cards: from new notes, or new cloze numbers on existing notes.
    public var newCards = 0
    public var media = 0
    /// Fields that are never overwritten (personal notes etc.) that this deck has.
    public var protectedFields: [String] = []
    /// A sample of what changes.
    public var samples: [FieldChange] = []
    public var applied = false

    public init() {}
}

extension ApkgImporter {
    /// Field names that hold the student's own content and are never overwritten by an update.
    public static func isPersonalField(_ name: String) -> Bool {
        let n = name.lowercased()
        return ["personal", "lecture notes", "missed", "my ", "mine ", "egne", "noter"].contains { n.contains($0) } || n == "notes"
    }

    /// Compares an updated deck package with what is in the library and, when `apply` is true, merges it in.
    ///
    /// Notes are matched by Anki's note guid. For existing notes the update changes content fields and adds new
    /// tags, but never: personal fields, notes you edited yourself, your own tags, suspension, flags,
    /// scheduling or review history. New notes and new cards are added (suspended for a premade deck).
    /// A snapshot of the library is taken before anything is written.
    public func updatePackage(at url: URL, apply: Bool, premade: Bool = true,
                              progress: @escaping (String) -> Void = { _ in }) throws -> DeckUpdateSummary {
        if apply { try? library.snapshot(reason: "update") }
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("meddeck-update-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        progress("Unpacking \(url.lastPathComponent)…")
        if apply {
            try Tools.run("/usr/bin/ditto", ["-x", "-k", url.path, tmp.path])
        } else {
            Tools.extractCollectionOnly(url, to: tmp)
        }
        let collectionURL = try Self.collectionFile(in: tmp)
        let src = try SQLiteDB(path: collectionURL.path)
        let modern = try src.tableExists("notetypes")
        let crt = Double(try src.scalarInt("SELECT crt FROM col"))
        _ = crt

        var summary = DeckUpdateSummary()
        let db = library.db

        // Field names before and after.
        let sourceFields = try Self.sourceFieldNames(src, modern: modern)
        var localFields: [Int64: [String]] = [:]
        for (nt, name) in try db.query("SELECT notetype_id, name FROM fields ORDER BY notetype_id, ord", [], { ($0.int(0), $0.string(1)) }) {
            localFields[nt, default: []].append(name)
        }
        summary.protectedFields = Array(Set(sourceFields.values.flatMap { $0 }.filter(Self.isPersonalField))).sorted()

        var deckMap: [Int64: Int64] = [:]
        if apply {
            var r = ImportResult()
            deckMap = try importDecksAndNoteTypes(src, modern: modern, result: &r)
        }

        progress("Comparing notes…")
        let total = try src.scalarInt("SELECT COUNT(*) FROM notes")
        var noteMap: [Int64: Int64] = [:]       // source note id -> library note id
        var newNoteIDs = Set<Int64>()

        let lib = library
        let work = { [self] in
            let findLocal = try db.prepare("SELECT id, notetype_id, fields, tags, mtime, COALESCE(source_mtime, mtime) FROM notes WHERE guid=?")
            let idTaken = try db.prepare("SELECT 1 FROM notes WHERE id=?")
            let notes = try src.prepare("SELECT id, guid, mid, mod, tags, flds FROM notes")
            var n = 0
            while try notes.step() {
                n += 1
                if n % 5000 == 0 { progress("Comparing notes… \(n) of \(total)") }
                let srcID = notes.int(0), guid = notes.string(1), mid = notes.int(2), mod = notes.double(3)
                let srcTags = notes.string(4).split(separator: " ").map(String.init)
                let srcValues = notes.string(5).components(separatedBy: "\u{1f}")

                try findLocal.bind([guid])
                if try findLocal.step() {
                    let localID = findLocal.int(0), localNT = findLocal.int(1)
                    let localValues = findLocal.string(2).components(separatedBy: "\u{1f}")
                    let localTags = findLocal.string(3).split(separator: " ").map(String.init)
                    let edited = abs(findLocal.double(4) - findLocal.double(5)) > 1
                    try findLocal.reset()
                    noteMap[srcID] = localID

                    let names = sourceFields[mid] ?? []
                    let oldNames = localFields[localNT] ?? []
                    var byName: [String: String] = [:]
                    for (i, name) in oldNames.enumerated() where i < localValues.count { byName[name] = localValues[i] }
                    var merged: [String] = []
                    var upstreamDiffersFromEdit = false
                    for (i, name) in names.enumerated() {
                        let up = i < srcValues.count ? srcValues[i] : ""
                        if Self.isPersonalField(name) {
                            merged.append(byName[name] ?? up)
                        } else if edited, let mine = byName[name] {
                            merged.append(mine)
                            if mine != up { upstreamDiffersFromEdit = true }
                        } else {
                            merged.append(up)
                        }
                    }
                    if names.isEmpty { merged = localValues }
                    var tagSet = Set(localTags)
                    let addedTags = srcTags.filter { !tagSet.contains($0) }
                    tagSet.formUnion(srcTags)
                    let tags = localTags + addedTags

                    // Compare by field name so a renamed or reordered note type alone is not a change.
                    let currentByNewNames = names.map { byName[$0] ?? "" }
                    let contentChanged = !names.isEmpty && (merged != currentByNewNames || localNT != mid || oldNames != names)
                    if edited && upstreamDiffersFromEdit { summary.keptLocalEdits += 1 }
                    if contentChanged || !addedTags.isEmpty {
                        summary.updatedNotes += 1
                        if summary.samples.count < 40 {
                            for (i, name) in names.enumerated() where merged[i] != currentByNewNames[i] {
                                summary.samples.append(FieldChange(id: summary.samples.count, noteID: localID, field: name,
                                                                   before: String(stripHTML(currentByNewNames[i]).prefix(240)),
                                                                   after: String(stripHTML(merged[i]).prefix(240))))
                                break
                            }
                        }
                        if apply {
                            try db.run("UPDATE notes SET fields=?, tags=?, notetype_id=?, source_mtime=?, mtime=? WHERE id=?",
                                       [merged.joined(separator: "\u{1f}"), Library.tagString(tags), mid, mod,
                                        edited ? self.findLocalMtime(db, localID) : mod, localID])
                        }
                    } else {
                        summary.unchangedNotes += 1
                    }
                } else {
                    try findLocal.reset()
                    var localID = srcID
                    try idTaken.bind([srcID])
                    if try idTaken.step() { localID = try lib.newID() + Int64(n) }
                    try idTaken.reset()
                    noteMap[srcID] = localID
                    newNoteIDs.insert(localID)
                    summary.newNotes += 1
                    if apply {
                        try db.run("INSERT INTO notes (id, guid, notetype_id, fields, tags, mtime, source_mtime) VALUES (?,?,?,?,?,?,?)",
                                   [localID, guid, mid, notes.string(5), Library.tagString(srcTags), mod, mod])
                    }
                }
            }

            progress("Adding new cards…")
            let hasCard = try db.prepare("SELECT 1 FROM cards WHERE note_id=? AND ord=?")
            let cardIDTaken = try db.prepare("SELECT 1 FROM cards WHERE id=?")
            var position = try db.scalarInt("SELECT COALESCE(MAX(new_position), 0) FROM cards")
            let cards = try src.prepare("SELECT id, nid, did, odid, ord FROM cards ORDER BY due")
            var k: Int64 = 0
            while try cards.step() {
                guard let localNote = noteMap[cards.int(1)] else { continue }
                let ord = cards.int(4)
                if !newNoteIDs.contains(localNote) {
                    try hasCard.bind([localNote, ord])
                    let exists = try hasCard.step()
                    try hasCard.reset()
                    if exists { continue }
                }
                summary.newCards += 1
                guard apply else { continue }
                var cardID = cards.int(0)
                try cardIDTaken.bind([cardID])
                if try cardIDTaken.step() { k += 1; cardID = try lib.newID() + k }
                try cardIDTaken.reset()
                let odid = cards.int(3)
                let deck = deckMap[odid != 0 ? odid : cards.int(2)] ?? Library.defaultDeckID
                position += 1
                try db.run("INSERT INTO cards (id, note_id, deck_id, ord, state, new_position, suspended) VALUES (?,?,?,?,0,?,?)",
                           [cardID, localNote, deck, ord, position, premade])
            }
        }
        if apply { try db.transaction(work) } else { try work() }

        if apply {
            progress("Copying images and media…")
            summary.media = try importMedia(from: tmp, progress: progress)
            summary.applied = true
        }
        progress("Done")
        return summary
    }

    func findLocalMtime(_ db: SQLiteDB, _ id: Int64) -> Double {
        (try? db.query("SELECT mtime FROM notes WHERE id=?", [id]) { $0.double(0) }.first) ?? Date().timeIntervalSince1970
    }

    static func collectionFile(in dir: URL) throws -> URL {
        let fm = FileManager.default
        if fm.fileExists(atPath: dir.appendingPathComponent("collection.anki21b").path) {
            let out = dir.appendingPathComponent("collection.sqlite")
            try Tools.zstdDecompress(dir.appendingPathComponent("collection.anki21b"), to: out)
            return out
        }
        for name in ["collection.anki21", "collection.anki2"] where fm.fileExists(atPath: dir.appendingPathComponent(name).path) {
            return dir.appendingPathComponent(name)
        }
        throw ImportError.notAnAnkiPackage
    }

    /// Field names per note type id, read from the package.
    static func sourceFieldNames(_ src: SQLiteDB, modern: Bool) throws -> [Int64: [String]] {
        var out: [Int64: [String]] = [:]
        if modern {
            for (nt, name) in try src.query("SELECT ntid, name FROM fields ORDER BY ntid, ord", [], { ($0.int(0), $0.string(1)) }) {
                out[nt, default: []].append(name)
            }
            return out
        }
        let json = try src.query("SELECT models FROM col") { $0.string(0) }.first ?? "{}"
        let models = (try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]) ?? [:]
        for (_, value) in models {
            guard let m = value as? [String: Any] else { continue }
            let id = (m["id"] as? NSNumber)?.int64Value ?? Int64(m["id"] as? String ?? "") ?? 0
            let flds = ((m["flds"] as? [[String: Any]]) ?? []).sorted { ($0["ord"] as? Int ?? 0) < ($1["ord"] as? Int ?? 0) }
            out[id] = flds.map { $0["name"] as? String ?? "" }
        }
        return out
    }
}

extension Tools {
    /// Extracts only the collection database from a package (fast even for multi-GB decks); falls back to a full unpack.
    static func extractCollectionOnly(_ url: URL, to dir: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-q", "-o", url.path, "collection.anki21b", "collection.anki21", "collection.anki2", "-d", dir.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
        if (try? ApkgImporter.collectionFile(in: dir)) == nil {
            try? run("/usr/bin/ditto", ["-x", "-k", url.path, dir.path])
        }
    }
}
