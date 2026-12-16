import Foundation

public struct DeckInfo: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let name: String
    public var components: [String] { name.components(separatedBy: "::") }
    public var leafName: String { components.last ?? name }
}

public struct StudyCounts: Sendable, Equatable {
    public var new: Int = 0
    public var learning: Int = 0
    public var review: Int = 0
    public var total: Int = 0
    public var totalDue: Int { new + learning + review }
    public init() {}
}

public struct NoteType: Sendable {
    public enum Kind: Int, Sendable { case normal = 0, cloze = 1, imageOcclusion = 2 }
    public let id: Int64
    public let name: String
    public let kind: Kind
    public let css: String
}

public struct StudyCard: Identifiable, Sendable, Equatable {
    public let id: Int64
    public let noteID: Int64
    public let deckID: Int64
    public let ord: Int
    public var schedule: CardSchedule
}

public struct NoteContent: Sendable {
    public let noteID: Int64
    public let noteType: NoteType
    public let fieldNames: [String]
    public var fields: [String]
    public var tags: [String]
}

/// Which cards a study session draws from.
public enum StudyScope: Hashable, Sendable {
    case all
    case decks(Set<Int64>)
    case tag(String)
    case exam(Int64)
}

public struct DayActivity: Sendable, Equatable {
    public let day: Date
    public let reviews: Int
}

public struct RetentionStats: Sendable, Equatable {
    public var passed: Int
    public var total: Int
    public var rate: Double? { total == 0 ? nil : Double(passed) / Double(total) }
    public init(passed: Int, total: Int) { self.passed = passed; self.total = total }
}

/// MedDeck's own collection. Completely separate from any Anki collection.
public final class Library: @unchecked Sendable {
    public let db: SQLiteDB
    public let directory: URL
    public var mediaDirectory: URL { directory.appendingPathComponent("media", isDirectory: true) }
    public var lecturesDirectory: URL { directory.appendingPathComponent("lectures", isDirectory: true) }
    public var databaseURL: URL { directory.appendingPathComponent("library.sqlite") }

    public static let basicNoteTypeID: Int64 = 1001
    public static let clozeNoteTypeID: Int64 = 1002
    public static let imageOcclusionNoteTypeID: Int64 = 1003
    public static let defaultDeckID: Int64 = 1

    public static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("MedDeck", isDirectory: true)
    }

    public init(directory: URL = Library.defaultDirectory()) throws {
        self.directory = directory
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try fm.createDirectory(at: directory.appendingPathComponent("media"), withIntermediateDirectories: true)
        try fm.createDirectory(at: directory.appendingPathComponent("lectures"), withIntermediateDirectories: true)
        db = try SQLiteDB(path: directory.appendingPathComponent("library.sqlite").path)
        try migrate()
    }

    func migrate() throws {
        try db.exec("PRAGMA journal_mode=WAL; PRAGMA foreign_keys=OFF;")
        try db.exec("""
        CREATE TABLE IF NOT EXISTS notetypes (id INTEGER PRIMARY KEY, name TEXT NOT NULL, kind INTEGER NOT NULL, css TEXT NOT NULL DEFAULT '');
        CREATE TABLE IF NOT EXISTS fields (notetype_id INTEGER NOT NULL, ord INTEGER NOT NULL, name TEXT NOT NULL, PRIMARY KEY (notetype_id, ord));
        CREATE TABLE IF NOT EXISTS templates (notetype_id INTEGER NOT NULL, ord INTEGER NOT NULL, name TEXT NOT NULL, qfmt TEXT NOT NULL, afmt TEXT NOT NULL, PRIMARY KEY (notetype_id, ord));
        CREATE TABLE IF NOT EXISTS decks (id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, preset TEXT NOT NULL DEFAULT 'own');
        CREATE TABLE IF NOT EXISTS notes (id INTEGER PRIMARY KEY, guid TEXT NOT NULL UNIQUE, notetype_id INTEGER NOT NULL, fields TEXT NOT NULL, tags TEXT NOT NULL DEFAULT ' ', mtime REAL NOT NULL);
        CREATE TABLE IF NOT EXISTS cards (
            id INTEGER PRIMARY KEY, note_id INTEGER NOT NULL, deck_id INTEGER NOT NULL, ord INTEGER NOT NULL,
            state INTEGER NOT NULL DEFAULT 0, due REAL NOT NULL DEFAULT 0, stability REAL, difficulty REAL,
            last_review REAL, reps INTEGER NOT NULL DEFAULT 0, lapses INTEGER NOT NULL DEFAULT 0, step INTEGER NOT NULL DEFAULT 0,
            new_position INTEGER NOT NULL DEFAULT 0, suspended INTEGER NOT NULL DEFAULT 0, flag INTEGER NOT NULL DEFAULT 0,
            leech_ok INTEGER NOT NULL DEFAULT 0, source_lecture INTEGER, source_page INTEGER);
        CREATE INDEX IF NOT EXISTS cards_note ON cards(note_id);
        CREATE INDEX IF NOT EXISTS cards_sched ON cards(state, due);
        CREATE INDEX IF NOT EXISTS cards_deck ON cards(deck_id);
        CREATE TABLE IF NOT EXISTS revlog (
            id INTEGER PRIMARY KEY AUTOINCREMENT, card_id INTEGER NOT NULL, time REAL NOT NULL, rating INTEGER NOT NULL,
            state_before INTEGER NOT NULL, interval_days REAL NOT NULL, stability REAL, difficulty REAL, duration REAL NOT NULL DEFAULT 0);
        CREATE INDEX IF NOT EXISTS revlog_time ON revlog(time);
        CREATE INDEX IF NOT EXISTS revlog_card ON revlog(card_id);
        CREATE TABLE IF NOT EXISTS lectures (id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL, filename TEXT NOT NULL, added REAL NOT NULL, last_page INTEGER NOT NULL DEFAULT 0, deck_id INTEGER, tag TEXT NOT NULL DEFAULT '');
        CREATE TABLE IF NOT EXISTS lecture_notes (lecture_id INTEGER NOT NULL, page INTEGER NOT NULL, text TEXT NOT NULL, PRIMARY KEY (lecture_id, page));
        CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        INSERT OR IGNORE INTO decks (id, name) VALUES (1, 'Default');
        """)
        try installBuiltInNoteTypes()
        try migrateExams()
        try migrateNotesSource()
    }

    func columnExists(_ table: String, _ column: String) throws -> Bool {
        try db.query("PRAGMA table_info(\(table))") { $0.string(1) }.contains(column)
    }

    /// `source_mtime`: when the note last came from a shared deck. A note whose `mtime` differs was edited by you.
    func migrateNotesSource() throws {
        if try !columnExists("notes", "source_mtime") {
            try db.exec("ALTER TABLE notes ADD COLUMN source_mtime REAL; UPDATE notes SET source_mtime = mtime;")
        }
    }

    // MARK: - Built-in note types

    func installBuiltInNoteTypes() throws {
        try db.transaction {
            try upsertNoteType(id: Self.basicNoteTypeID, name: "MedDeck Basic", kind: .normal, css: BuiltInTemplates.css,
                               fields: ["Front", "Back", "Extra", "Source"],
                               templates: [("Card 1", BuiltInTemplates.basicFront, BuiltInTemplates.basicBack)])
            try upsertNoteType(id: Self.clozeNoteTypeID, name: "MedDeck Cloze", kind: .cloze, css: BuiltInTemplates.css,
                               fields: ["Text", "Extra", "Source"],
                               templates: [("Cloze", BuiltInTemplates.clozeFront, BuiltInTemplates.clozeBack)])
            try upsertNoteType(id: Self.imageOcclusionNoteTypeID, name: "MedDeck Image Occlusion", kind: .imageOcclusion,
                               css: BuiltInTemplates.css, fields: ["Image", "Masks", "Header", "Extra", "Source"],
                               templates: [("Occlusion", "", "")])
        }
    }

    public func upsertNoteType(id: Int64, name: String, kind: NoteType.Kind, css: String, fields: [String],
                               templates: [(String, String, String)]) throws {
        try db.run("INSERT OR REPLACE INTO notetypes (id, name, kind, css) VALUES (?,?,?,?)", [id, name, kind.rawValue, css])
        try db.run("DELETE FROM fields WHERE notetype_id=?", [id])
        try db.run("DELETE FROM templates WHERE notetype_id=?", [id])
        for (i, f) in fields.enumerated() {
            try db.run("INSERT INTO fields (notetype_id, ord, name) VALUES (?,?,?)", [id, i, f])
        }
        for (i, t) in templates.enumerated() {
            try db.run("INSERT INTO templates (notetype_id, ord, name, qfmt, afmt) VALUES (?,?,?,?,?)", [id, i, t.0, t.1, t.2])
        }
    }

    // MARK: - Settings

    public func setting(_ key: String) -> String? {
        (try? db.query("SELECT value FROM settings WHERE key=?", [key]) { $0.string(0) })?.first
    }

    public func setSetting(_ key: String, _ value: String) {
        try? db.run("INSERT OR REPLACE INTO settings (key, value) VALUES (?,?)", [key, value])
    }

    public var schedulingSettings: SchedulingSettings {
        get {
            var s = SchedulingSettings()
            if let v = setting("newCardsPerDay"), let n = Int(v) { s.newCardsPerDay = n }
            if let v = setting("desiredRetention"), let r = Double(v) { s.desiredRetention = r }
            if let v = setting("minutesPerDay"), let m = Int(v) { s.minutesPerDay = m }
            if let v = setting("twoButtonGrading") { s.twoButtonGrading = v == "1" }
            if let v = setting("maximumIntervalDays"), let d = Double(v) { s.maximumIntervalDays = d }
            if let v = setting("autoRevealSeconds"), let d = Double(v) { s.autoRevealSeconds = d }
            return s
        }
        set {
            setSetting("newCardsPerDay", String(newValue.newCardsPerDay))
            setSetting("desiredRetention", String(newValue.desiredRetention))
            setSetting("minutesPerDay", String(newValue.minutesPerDay))
            setSetting("twoButtonGrading", newValue.twoButtonGrading ? "1" : "0")
            setSetting("maximumIntervalDays", String(newValue.maximumIntervalDays))
            setSetting("autoRevealSeconds", String(newValue.autoRevealSeconds))
        }
    }

    public var scheduler: Scheduler { Scheduler(settings: schedulingSettings) }

    // MARK: - Decks & tags

    public func decks() throws -> [DeckInfo] {
        try db.query("SELECT id, name FROM decks ORDER BY name COLLATE NOCASE") { DeckInfo(id: $0.int(0), name: $0.string(1)) }
    }

    /// Creates a deck (and missing parents) and returns its id.
    @discardableResult
    public func ensureDeck(named name: String) throws -> Int64 {
        let parts = name.components(separatedBy: "::").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !parts.isEmpty else { return Self.defaultDeckID }
        var id: Int64 = Self.defaultDeckID
        for i in 1...parts.count {
            let full = parts[0..<i].joined(separator: "::")
            if let existing = try db.query("SELECT id FROM decks WHERE name=?", [full], { $0.int(0) }).first {
                id = existing
            } else {
                let newID = (try db.scalarInt("SELECT COALESCE(MAX(id), 1) FROM decks")) + 1
                try db.run("INSERT INTO decks (id, name) VALUES (?,?)", [newID, full])
                id = newID
            }
        }
        return id
    }

    /// Ids of a deck and all its subdecks.
    public func deckFamily(_ id: Int64) throws -> Set<Int64> {
        let all = try decks()
        guard let deck = all.first(where: { $0.id == id }) else { return [id] }
        return Set(all.filter { $0.id == id || $0.name.hasPrefix(deck.name + "::") }.map(\.id))
    }

    /// All distinct tags in the collection.
    public func allTags() throws -> [String] {
        var set = Set<String>()
        for t in try db.query("SELECT DISTINCT tags FROM notes", [], { $0.string(0) }) {
            for tag in t.split(separator: " ") where !tag.isEmpty { set.insert(String(tag)) }
        }
        return set.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    // MARK: - Scope SQL

    /// Returns a SQL condition on `c` (cards) / `n` (notes) and its arguments.
    func scopeCondition(_ scope: StudyScope) -> (String, [Any?]) {
        switch scope {
        case .all:
            return ("1=1", [])
        case .decks(let ids):
            if ids.isEmpty { return ("1=1", []) }
            return ("c.deck_id IN (\(ids.map(String.init).joined(separator: ",")))", [])
        case .tag(let tag):
            return ("(instr(n.tags, ?) > 0 OR instr(n.tags, ?) > 0)", [" \(tag) ", " \(tag)::"])
        case .exam(let id):
            guard let exam = try? self.exam(id: id), let c = try? examCondition(exam) else { return ("0", []) }
            return c
        }
    }

    // MARK: - Study queue

    public func counts(scope: StudyScope, now: Date = Date()) throws -> StudyCounts {
        let sched = scheduler
        let dayStart = sched.dayStart(for: now)
        let dayEnd = dayStart.addingTimeInterval(86400)
        let (cond, args) = scopeCondition(scope)
        let base = "FROM cards c JOIN notes n ON n.id = c.note_id WHERE c.suspended = 0 AND \(cond)"
        var counts = StudyCounts()
        counts.total = Int(try db.scalarInt("SELECT COUNT(*) \(base)", args))
        let newAvailable = Int(try db.scalarInt("SELECT COUNT(*) \(base) AND c.state = 0", args))
        counts.new = min(newAvailable, try newCardsAllowed(scope: scope, now: now))
        counts.learning = Int(try db.scalarInt("SELECT COUNT(*) \(base) AND c.state IN (1,3) AND c.due < ?", args + [dayEnd.timeIntervalSince1970]))
        counts.review = Int(try db.scalarInt("SELECT COUNT(*) \(base) AND c.state = 2 AND c.due < ?", args + [dayEnd.timeIntervalSince1970]))
        return counts
    }

    func newStudied(since: Date, scope: StudyScope) throws -> Int {
        let (cond, args) = scopeCondition(scope)
        return Int(try db.scalarInt("""
            SELECT COUNT(DISTINCT r.card_id) FROM revlog r JOIN cards c ON c.id = r.card_id JOIN notes n ON n.id = c.note_id
            WHERE r.state_before = 0 AND r.time >= ? AND \(cond)
            """, [since.timeIntervalSince1970] + args))
    }

    /// New cards still allowed today: the per-day limit, reduced by the workload budget, and zero in backlog mode.
    public func newCardsAllowed(scope: StudyScope, now: Date = Date()) throws -> Int {
        let w = try workload(now: now)
        if w.inBacklog { return 0 }
        let limit = min(scheduler.settings.newCardsPerDay, w.newCardsFittingBudget)
        return max(0, limit - (try newStudied(since: scheduler.dayStart(for: now), scope: scope)))
    }

    public static let cardColumns = "c.id, c.note_id, c.deck_id, c.ord, c.state, c.due, c.stability, c.difficulty, c.last_review, c.reps, c.lapses, c.step"

    public static func readCard(_ s: Statement) -> StudyCard {
        StudyCard(
            id: s.int(0), noteID: s.int(1), deckID: s.int(2), ord: Int(s.int(3)),
            schedule: CardSchedule(
                state: CardState(rawValue: Int(s.int(4))) ?? .new,
                due: Date(timeIntervalSince1970: s.double(5)),
                stability: s.optDouble(6), difficulty: s.optDouble(7),
                lastReview: s.optDouble(8).map { Date(timeIntervalSince1970: $0) },
                reps: Int(s.int(9)), lapses: Int(s.int(10)), step: Int(s.int(11))))
    }

    public func card(id: Int64) throws -> StudyCard? {
        try db.query("SELECT \(Self.cardColumns) FROM cards c WHERE c.id=?", [id], Self.readCard).first
    }

    /// Next card to study: due (re)learning cards, then reviews (most-likely-remembered first in a backlog),
    /// then new cards, then learning cards a little ahead. Siblings of cards seen today are buried.
    /// `minimumDay` skips new cards entirely.
    public func nextCard(scope: StudyScope, now: Date = Date(), excluding: Int64? = nil, minimumDay: Bool = false) throws -> StudyCard? {
        let sched = scheduler
        let dayStart = sched.dayStart(for: now)
        let dayEnd = dayStart.addingTimeInterval(86400)
        let (cond, args) = scopeCondition(scope)
        let ex = excluding.map { " AND c.id <> \($0)" } ?? ""
        let base = "SELECT \(Self.cardColumns) FROM cards c JOIN notes n ON n.id = c.note_id WHERE c.suspended = 0 AND \(cond)\(ex)"
        let bury = """
             AND NOT EXISTS (SELECT 1 FROM revlog r JOIN cards s ON s.id = r.card_id \
            WHERE s.note_id = c.note_id AND s.id <> c.id AND r.time >= \(dayStart.timeIntervalSince1970))
            """
        let t = now.timeIntervalSince1970

        if let c = try db.query("\(base) AND c.state IN (1,3) AND c.due <= ? ORDER BY c.due LIMIT 1", args + [t], Self.readCard).first { return c }
        let reviewOrder = try workload(now: now).inBacklog
            ? "ORDER BY (\(t) - COALESCE(c.last_review, 0)) / MAX(COALESCE(c.stability, 1), 0.1) ASC"
            : "ORDER BY c.due"
        if let c = try db.query("\(base) AND c.state = 2 AND c.due < ?\(bury) \(reviewOrder) LIMIT 1", args + [dayEnd.timeIntervalSince1970], Self.readCard).first { return c }
        if !minimumDay, try newCardsAllowed(scope: scope, now: now) > 0,
           let c = try db.query("\(base) AND c.state = 0\(bury) ORDER BY c.new_position, c.note_id, c.ord LIMIT 1", args, Self.readCard).first { return c }
        if let c = try db.query("\(base) AND c.state IN (1,3) AND c.due <= ? ORDER BY c.due LIMIT 1", args + [t + 20 * 60], Self.readCard).first { return c }
        return nil
    }

    @discardableResult
    public func answer(_ card: StudyCard, rating: Rating, now: Date = Date(), duration: TimeInterval = 0) throws -> StudyCard {
        let next = scheduler(forCard: card.id, now: now).schedule(card.schedule, rating: rating, now: now)
        var updated = card
        updated.schedule = next
        try db.transaction {
            try db.run("""
                UPDATE cards SET state=?, due=?, stability=?, difficulty=?, last_review=?, reps=?, lapses=?, step=? WHERE id=?
                """, [next.state.rawValue, next.due.timeIntervalSince1970, next.stability, next.difficulty,
                      next.lastReview?.timeIntervalSince1970, next.reps, next.lapses, next.step, card.id])
            try db.run("""
                INSERT INTO revlog (card_id, time, rating, state_before, interval_days, stability, difficulty, duration)
                VALUES (?,?,?,?,?,?,?,?)
                """, [card.id, now.timeIntervalSince1970, rating.rawValue, card.schedule.state.rawValue,
                      next.due.timeIntervalSince(now) / 86400, next.stability, next.difficulty, duration])
        }
        return updated
    }

    /// Restores a card to how it was before the last answer and removes that review.
    public func undo(_ previous: StudyCard) throws {
        let s = previous.schedule
        try db.transaction {
            try db.run("""
                UPDATE cards SET state=?, due=?, stability=?, difficulty=?, last_review=?, reps=?, lapses=?, step=? WHERE id=?
                """, [s.state.rawValue, s.due.timeIntervalSince1970, s.stability, s.difficulty,
                      s.lastReview?.timeIntervalSince1970, s.reps, s.lapses, s.step, previous.id])
            try db.run("DELETE FROM revlog WHERE id = (SELECT MAX(id) FROM revlog WHERE card_id=?)", [previous.id])
        }
    }

    public func setSuspended(cardID: Int64, _ suspended: Bool) throws {
        try db.run("UPDATE cards SET suspended=? WHERE id=?", [suspended, cardID])
    }

    // MARK: - Notes

    public func noteContent(noteID: Int64) throws -> NoteContent? {
        guard let row = try db.query("""
            SELECT n.fields, n.tags, t.id, t.name, t.kind, t.css FROM notes n JOIN notetypes t ON t.id = n.notetype_id WHERE n.id=?
            """, [noteID], { s in (s.string(0), s.string(1), s.int(2), s.string(3), Int(s.int(4)), s.string(5)) }).first
        else { return nil }
        let type = NoteType(id: row.2, name: row.3, kind: NoteType.Kind(rawValue: row.4) ?? .normal, css: row.5)
        let names = try db.query("SELECT name FROM fields WHERE notetype_id=? ORDER BY ord", [type.id]) { $0.string(0) }
        var values = row.0.components(separatedBy: "\u{1f}")
        while values.count < names.count { values.append("") }
        return NoteContent(noteID: noteID, noteType: type, fieldNames: names, fields: values,
                           tags: row.1.split(separator: " ").map(String.init))
    }

    public func updateNote(noteID: Int64, fields: [String], tags: [String]? = nil) throws {
        try db.run("UPDATE notes SET fields=?, mtime=? WHERE id=?", [fields.joined(separator: "\u{1f}"), Date().timeIntervalSince1970, noteID])
        if let tags { try db.run("UPDATE notes SET tags=? WHERE id=?", [Self.tagString(tags), noteID]) }
    }

    static func tagString(_ tags: [String]) -> String {
        let clean = tags.map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "_") }.filter { !$0.isEmpty }
        return " " + clean.joined(separator: " ") + " "
    }

    func newID() throws -> Int64 {
        let ms = Int64(Date().timeIntervalSince1970 * 1000)
        let maxNote = try db.scalarInt("SELECT COALESCE(MAX(id), 0) FROM notes")
        let maxCard = try db.scalarInt("SELECT COALESCE(MAX(id), 0) FROM cards")
        return max(ms, maxNote + 1, maxCard + 1)
    }

    /// Adds a note of one of the built-in (or imported) types and creates its cards. Returns the note id.
    @discardableResult
    public func addNote(noteTypeID: Int64, fields: [String], tags: [String] = [], deckID: Int64 = Library.defaultDeckID) throws -> Int64 {
        try db.transaction {
            let noteID = try newID()
            let kind = NoteType.Kind(rawValue: Int(try db.scalarInt("SELECT kind FROM notetypes WHERE id=?", [noteTypeID]))) ?? .normal
            try db.run("INSERT INTO notes (id, guid, notetype_id, fields, tags, mtime) VALUES (?,?,?,?,?,?)",
                       [noteID, UUID().uuidString, noteTypeID, fields.joined(separator: "\u{1f}"), Self.tagString(tags), Date().timeIntervalSince1970])
            let ords: [Int]
            switch kind {
            case .cloze:
                ords = Cloze.numbers(in: fields.joined(separator: " ")).map { $0 - 1 }
            case .imageOcclusion:
                let masks = (try? JSONDecoder().decode([OcclusionMask].self, from: Data((fields.count > 1 ? fields[1] : "[]").utf8))) ?? []
                ords = Array(Set(masks.map { $0.group })).sorted()
            case .normal:
                ords = Array(0..<max(1, Int(try db.scalarInt("SELECT COUNT(*) FROM templates WHERE notetype_id=?", [noteTypeID]))))
            }
            let pos = try db.scalarInt("SELECT COALESCE(MAX(new_position), 0) FROM cards") + 1
            for (i, ord) in ords.enumerated() {
                try db.run("INSERT INTO cards (id, note_id, deck_id, ord, new_position) VALUES (?,?,?,?,?)",
                           [noteID + Int64(i) + 1, noteID, deckID, ord, pos])
            }
            return noteID
        }
    }

    // MARK: - Statistics

    /// Reviews per study day since `since`.
    public func dailyActivity(since: Date, now: Date = Date()) throws -> [DayActivity] {
        let sched = scheduler
        let times = try db.query("SELECT time FROM revlog WHERE time >= ?", [since.timeIntervalSince1970]) { $0.double(0) }
        var buckets: [Date: Int] = [:]
        for t in times { buckets[sched.dayStart(for: Date(timeIntervalSince1970: t)), default: 0] += 1 }
        return buckets.map { DayActivity(day: $0.key, reviews: $0.value) }.sorted { $0.day < $1.day }
    }

    /// Consecutive study days ending today (or yesterday, if nothing yet today).
    public func streak(now: Date = Date()) throws -> Int {
        let sched = scheduler
        let days = Set(try dailyActivity(since: now.addingTimeInterval(-400 * 86400)).map(\.day))
        var day = sched.dayStart(for: now)
        if !days.contains(day) { day = day.addingTimeInterval(-86400) }
        var n = 0
        while days.contains(day) {
            n += 1
            day = Calendar.current.date(byAdding: .day, value: -1, to: day) ?? day.addingTimeInterval(-86400)
        }
        return n
    }

    /// True retention: share of mature-review answers that were not "Again" (Anki's "True Retention" add-on).
    public func trueRetention(since: Date) throws -> RetentionStats {
        let rows = try db.query("SELECT SUM(rating > 1), COUNT(*) FROM revlog WHERE state_before = 2 AND time >= ?",
                                [since.timeIntervalSince1970]) { (Int($0.int(0)), Int($0.int(1))) }
        return RetentionStats(passed: rows.first?.0 ?? 0, total: rows.first?.1 ?? 0)
    }

    public func reviewsCount(since: Date) throws -> Int {
        Int(try db.scalarInt("SELECT COUNT(*) FROM revlog WHERE time >= ?", [since.timeIntervalSince1970]))
    }

    /// Mastery per tag prefix: average recall probability now of studied cards, and how many are still new.
    public func tagMastery(tag: String, now: Date = Date()) throws -> (studied: Int, new: Int, averageRecall: Double?) {
        let (cond, args) = scopeCondition(.tag(tag))
        let rows = try db.query("SELECT c.state, c.stability, c.last_review FROM cards c JOIN notes n ON n.id = c.note_id WHERE c.suspended=0 AND \(cond)", args) {
            (Int($0.int(0)), $0.optDouble(1), $0.optDouble(2))
        }
        let fsrs = scheduler.fsrs
        var newCount = 0, studied = 0, sum = 0.0
        for (state, s, last) in rows {
            if state == 0 { newCount += 1; continue }
            guard let s, let last else { continue }
            studied += 1
            sum += fsrs.retrievability(elapsedDays: (now.timeIntervalSince1970 - last) / 86400, stability: s)
        }
        return (studied, newCount, studied == 0 ? nil : sum / Double(studied))
    }
}
