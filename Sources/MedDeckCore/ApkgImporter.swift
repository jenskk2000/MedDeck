import Foundation

public struct ImportResult: Sendable {
    public var notes = 0
    public var cards = 0
    public var decks = 0
    public var media = 0
    public var noteTypes = 0
}

public enum ImportError: LocalizedError {
    case notAnAnkiPackage
    case zstdMissing
    case tool(String)

    public var errorDescription: String? {
        switch self {
        case .notAnAnkiPackage: return "This file doesn't look like an Anki deck package (.apkg / .colpkg)."
        case .zstdMissing: return "This deck uses Anki's newer compressed format. Install zstd (brew install zstd) and try again."
        case .tool(let m): return m
        }
    }
}

// MARK: - Minimal protobuf reader (for Anki's schema-18 config blobs)

enum ProtoValue {
    case varint(UInt64)
    case bytes(Data)
    case fixed(UInt64)

    var data: Data? { if case .bytes(let d) = self { return d } else { return nil } }
    var string: String? { data.map { String(decoding: $0, as: UTF8.self) } }
    var uint: UInt64? { if case .varint(let v) = self { return v } else { return nil } }
}

enum Proto {
    static func parse(_ data: Data) -> [Int: [ProtoValue]] {
        var out: [Int: [ProtoValue]] = [:]
        let bytes = [UInt8](data)
        var i = 0
        func varint() -> UInt64? {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while i < bytes.count {
                let b = bytes[i]; i += 1
                result |= UInt64(b & 0x7f) << shift
                if b & 0x80 == 0 { return result }
                shift += 7
                if shift > 63 { return nil }
            }
            return nil
        }
        while i < bytes.count {
            guard let key = varint() else { break }
            let field = Int(key >> 3)
            switch key & 7 {
            case 0:
                guard let v = varint() else { return out }
                out[field, default: []].append(.varint(v))
            case 1:
                guard i + 8 <= bytes.count else { return out }
                i += 8; out[field, default: []].append(.fixed(0))
            case 2:
                guard let len = varint(), i + Int(len) <= bytes.count else { return out }
                out[field, default: []].append(.bytes(Data(bytes[i..<(i + Int(len))])))
                i += Int(len)
            case 5:
                guard i + 4 <= bytes.count else { return out }
                i += 4; out[field, default: []].append(.fixed(0))
            default:
                return out
            }
        }
        return out
    }
}

// MARK: - External tools

enum Tools {
    static func run(_ path: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            throw ImportError.tool("\((path as NSString).lastPathComponent) failed: \(String(decoding: errData, as: UTF8.self))")
        }
    }

    static var zstdPath: String? {
        ["/opt/homebrew/bin/zstd", "/usr/local/bin/zstd", "/usr/bin/zstd"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func isZstd(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        let magic = (try? h.read(upToCount: 4)) ?? Data()
        return magic == Data([0x28, 0xB5, 0x2F, 0xFD])
    }

    static func zstdDecompress(_ input: URL, to output: URL) throws {
        guard let z = zstdPath else { throw ImportError.zstdMissing }
        try run(z, ["-d", "-q", "-f", input.path, "-o", output.path])
    }
}

// MARK: - Importer

public final class ApkgImporter {
    let library: Library

    public init(library: Library) {
        self.library = library
    }

    /// - Parameter premade: a shared deck such as AnKing. Its cards arrive suspended so you can unlock
///   them lecture by lecture, and its decks get the "premade" preset.
    public func importPackage(at url: URL, premade: Bool = false, progress: @escaping (String) -> Void = { _ in }) throws -> ImportResult {
        try? library.snapshot(reason: "import")
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("meddeck-import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        progress("Unpacking \(url.lastPathComponent)…")
        try Tools.run("/usr/bin/ditto", ["-x", "-k", url.path, tmp.path])

        let collectionURL: URL
        if fm.fileExists(atPath: tmp.appendingPathComponent("collection.anki21b").path) {
            collectionURL = tmp.appendingPathComponent("collection.sqlite")
            try Tools.zstdDecompress(tmp.appendingPathComponent("collection.anki21b"), to: collectionURL)
        } else if fm.fileExists(atPath: tmp.appendingPathComponent("collection.anki21").path) {
            collectionURL = tmp.appendingPathComponent("collection.anki21")
        } else if fm.fileExists(atPath: tmp.appendingPathComponent("collection.anki2").path) {
            collectionURL = tmp.appendingPathComponent("collection.anki2")
        } else {
            throw ImportError.notAnAnkiPackage
        }

        // A private temp copy: open read-write so WAL-mode collections can be read.
        let src = try SQLiteDB(path: collectionURL.path)
        var result = ImportResult()
        progress("Reading note types and decks…")
        let crt = try src.scalarInt("SELECT crt FROM col")
        let modern = try src.tableExists("notetypes")
        let deckMap = try importDecksAndNoteTypes(src, modern: modern, result: &result)

        progress("Importing notes…")
        try importNotesAndCards(src, crt: Double(crt), deckMap: deckMap, premade: premade, result: &result, progress: progress)
        for id in Set(deckMap.values) {
            try library.db.run("UPDATE decks SET preset=? WHERE id=?", [premade ? "premade" : "own", id])
        }

        progress("Copying images and media…")
        result.media = try importMedia(from: tmp, progress: progress)
        progress("Done")
        return result
    }

    /// Returns a map from the package's deck ids to library deck ids.
    func importDecksAndNoteTypes(_ src: SQLiteDB, modern: Bool, result: inout ImportResult) throws -> [Int64: Int64] {
        var deckMap: [Int64: Int64] = [:]
        try library.db.transaction {
            if modern {
                let fields = try src.query("SELECT ntid, ord, name FROM fields ORDER BY ntid, ord") { ($0.int(0), $0.string(2)) }
                let templates = try src.query("SELECT ntid, ord, name, config FROM templates ORDER BY ntid, ord") { s -> (Int64, String, String, String) in
                    let cfg = Proto.parse(s.blob(3))
                    return (s.int(0), s.string(2), cfg[1]?.first?.string ?? "", cfg[2]?.first?.string ?? "")
                }
                for (id, name, config) in try src.query("SELECT id, name, config FROM notetypes", [], { ($0.int(0), $0.string(1), $0.blob(2)) }) {
                    let cfg = Proto.parse(config)
                    let kind: NoteType.Kind = cfg[1]?.first?.uint == 1 ? .cloze : .normal
                    try library.upsertNoteType(id: id, name: name, kind: kind, css: cfg[3]?.first?.string ?? "",
                                               fields: fields.filter { $0.0 == id }.map(\.1),
                                               templates: templates.filter { $0.0 == id }.map { ($0.1, $0.2, $0.3) })
                    result.noteTypes += 1
                }
                for (id, name) in try src.query("SELECT id, name FROM decks", [], { ($0.int(0), $0.string(1)) }) {
                    deckMap[id] = try library.ensureDeck(named: name.replacingOccurrences(of: "\u{1f}", with: "::"))
                }
            } else {
                let row = try src.query("SELECT models, decks FROM col") { ($0.string(0), $0.string(1)) }.first ?? ("{}", "{}")
                let models = (try JSONSerialization.jsonObject(with: Data(row.0.utf8)) as? [String: Any]) ?? [:]
                for (_, value) in models {
                    guard let m = value as? [String: Any] else { continue }
                    let id = (m["id"] as? NSNumber)?.int64Value ?? Int64(m["id"] as? String ?? "") ?? 0
                    let flds = ((m["flds"] as? [[String: Any]]) ?? []).sorted { ($0["ord"] as? Int ?? 0) < ($1["ord"] as? Int ?? 0) }
                    let tmpls = ((m["tmpls"] as? [[String: Any]]) ?? []).sorted { ($0["ord"] as? Int ?? 0) < ($1["ord"] as? Int ?? 0) }
                    try library.upsertNoteType(
                        id: id, name: m["name"] as? String ?? "Imported", kind: (m["type"] as? Int) == 1 ? .cloze : .normal,
                        css: m["css"] as? String ?? "",
                        fields: flds.map { $0["name"] as? String ?? "" },
                        templates: tmpls.map { ($0["name"] as? String ?? "", $0["qfmt"] as? String ?? "", $0["afmt"] as? String ?? "") })
                    result.noteTypes += 1
                }
                let decks = (try JSONSerialization.jsonObject(with: Data(row.1.utf8)) as? [String: Any]) ?? [:]
                for (key, value) in decks {
                    guard let d = value as? [String: Any], let name = d["name"] as? String, let id = Int64(key) else { continue }
                    deckMap[id] = try library.ensureDeck(named: name)
                }
            }
        }
        result.decks = Set(deckMap.values).count
        return deckMap
    }

    func importNotesAndCards(_ src: SQLiteDB, crt: Double, deckMap: [Int64: Int64], premade: Bool, result: inout ImportResult,
                             progress: (String) -> Void) throws {
        let db = library.db
        let total = try src.scalarInt("SELECT COUNT(*) FROM notes")
        let basePosition = try db.scalarInt("SELECT COALESCE(MAX(new_position), 0) FROM cards")
        try db.transaction {
            let insNote = try db.prepare("INSERT OR IGNORE INTO notes (id, guid, notetype_id, fields, tags, mtime, source_mtime) VALUES (?,?,?,?,?,?,?)")
            let notes = try src.prepare("SELECT id, guid, mid, mod, tags, flds FROM notes")
            var n = 0
            var importedNotes = Set<Int64>()
            while try notes.step() {
                let tags = notes.string(4).split(separator: " ").map(String.init)
                try insNote.bind([notes.int(0), notes.string(1), notes.int(2), notes.string(5), Library.tagString(tags), notes.double(3), notes.double(3)])
                while try insNote.step() {}
                if db.changes > 0 { result.notes += 1; importedNotes.insert(notes.int(0)) }
                n += 1
                if n % 5000 == 0 { progress("Importing notes… \(n) of \(total)") }
            }

            progress("Importing cards…")
            let insCard = try db.prepare("""
                INSERT OR IGNORE INTO cards (id, note_id, deck_id, ord, state, due, stability, difficulty, last_review, reps, lapses, step, new_position, suspended, flag)
                VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                """)
            let cards = try src.prepare("SELECT id, nid, did, odid, ord, type, queue, due, ivl, reps, lapses, data, flags FROM cards")
            let now = Date().timeIntervalSince1970
            while try cards.step() {
                let noteID = cards.int(1)
                guard importedNotes.contains(noteID) else { continue }
                let odid = cards.int(3)
                let ankiDeck = odid != 0 ? odid : cards.int(2)
                let deck = deckMap[ankiDeck] ?? Library.defaultDeckID
                let type = Int(cards.int(5)), queue = Int(cards.int(6))
                let ankiDue = cards.int(7)
                let ivl = Double(max(cards.int(8), 0))
                let memory = Self.parseMemory(cards.string(11))
                var state: CardState = .new
                var due: Double = 0
                var stability: Double? = memory?.stability
                var difficulty: Double? = memory?.difficulty
                var lastReview: Double? = nil
                var newPosition = basePosition
                switch type {
                case 2:
                    state = .review
                    due = crt + Double(ankiDue) * 86400
                    stability = stability ?? max(ivl, 1)
                    difficulty = difficulty ?? 5
                    lastReview = due - max(ivl, 1) * 86400
                case 1, 3:
                    state = type == 1 ? .learning : .relearning
                    due = now
                    if type == 3 { stability = stability ?? max(ivl, 1); difficulty = difficulty ?? 5; lastReview = now - 86400 }
                default:
                    state = .new
                    newPosition = basePosition + max(ankiDue, 0)
                }
                if state == .learning && stability == nil { state = .new }
                try insCard.bind([cards.int(0), noteID, deck, cards.int(4), state.rawValue, due, stability, difficulty,
                                  lastReview, cards.int(9), cards.int(10), 0, newPosition, queue == -1 || (premade && state == .new), cards.int(12) & 7])
                while try insCard.step() {}
                if db.changes > 0 { result.cards += 1 }
            }
        }
    }

    /// FSRS memory state that Anki stores in cards.data, e.g. {"s":12.3,"d":5.1}.
    static func parseMemory(_ data: String) -> MemoryState? {
        guard !data.isEmpty, let obj = try? JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any],
              let s = (obj["s"] as? NSNumber)?.doubleValue, let d = (obj["d"] as? NSNumber)?.doubleValue else { return nil }
        return MemoryState(stability: s, difficulty: d)
    }

    func importMedia(from dir: URL, progress: (String) -> Void) throws -> Int {
        let fm = FileManager.default
        let mediaFile = dir.appendingPathComponent("media")
        guard fm.fileExists(atPath: mediaFile.path) else { return 0 }
        var entries: [(index: String, name: String)] = []
        if let json = try? JSONSerialization.jsonObject(with: Data(contentsOf: mediaFile)) as? [String: String] {
            entries = json.map { ($0.key, $0.value) }
        } else {
            // Newer packages: zstd-compressed protobuf MediaEntries { repeated MediaEntry entries = 1; } with name = 1.
            let raw = dir.appendingPathComponent("media.pb")
            try Tools.zstdDecompress(mediaFile, to: raw)
            let list = Proto.parse(try Data(contentsOf: raw))[1] ?? []
            for (i, entry) in list.enumerated() {
                if let d = entry.data, let name = Proto.parse(d)[1]?.first?.string { entries.append((String(i), name)) }
            }
        }

        let dest = library.mediaDirectory
        var copied = 0
        var compressed: [(URL, URL)] = []
        for (i, (index, rawName)) in entries.enumerated() {
            let name = (rawName as NSString).lastPathComponent
            guard !name.isEmpty, !name.hasPrefix(".") else { continue }
            let from = dir.appendingPathComponent(index)
            let to = dest.appendingPathComponent(name)
            guard fm.fileExists(atPath: from.path) else { continue }
            if fm.fileExists(atPath: to.path) { copied += 1; continue }
            if Tools.isZstd(from) {
                compressed.append((from, to))
            } else {
                try? fm.moveItem(at: from, to: to)
                copied += 1
            }
            if i % 2000 == 0 && i > 0 { progress("Copying media… \(i) of \(entries.count)") }
        }

        // Decompress zstd media in batches using the zstd CLI.
        if !compressed.isEmpty {
            guard let z = Tools.zstdPath else { throw ImportError.zstdMissing }
            let out = dir.appendingPathComponent("media-out", isDirectory: true)
            try fm.createDirectory(at: out, withIntermediateDirectories: true)
            var renamed: [(URL, URL, URL)] = []
            for (from, to) in compressed {
                let zst = from.appendingPathExtension("zst")
                try fm.moveItem(at: from, to: zst)
                renamed.append((zst, out.appendingPathComponent(from.lastPathComponent), to))
            }
            for start in stride(from: 0, to: renamed.count, by: 400) {
                let batch = renamed[start..<min(start + 400, renamed.count)]
                try Tools.run(z, ["-d", "-q", "-f", "--output-dir-flat", out.path] + batch.map { $0.0.path })
                progress("Decompressing media… \(min(start + 400, renamed.count)) of \(renamed.count)")
            }
            for (_, outFile, to) in renamed where fm.fileExists(atPath: outFile.path) {
                try? fm.moveItem(at: outFile, to: to)
                copied += 1
            }
        }
        return copied
    }
}
