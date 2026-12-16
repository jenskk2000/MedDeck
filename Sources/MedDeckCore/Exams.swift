import Foundation

// MARK: - Exams and exam-date mode

/// Exam formats used at Danish medical schools.
public enum ExamFormat: String, CaseIterable, Codable, Sendable, Identifiable {
    case written      // skriftlig (open questions, often 4 hours)
    case mcq          // multiple choice
    case oral         // mundtlig, often with a drawn question
    case osce         // OSCE stations
    case practical    // praktisk / klinisk (e.g. histology microscopy, dissection room)
    case assignment   // opgave / projekt

    public var id: String { rawValue }

    /// The Danish name students use.
    public var danishName: String {
        switch self {
        case .written: return "Skriftlig"
        case .mcq: return "MCQ"
        case .oral: return "Mundtlig"
        case .osce: return "OSCE"
        case .practical: return "Praktisk"
        case .assignment: return "Opgave"
        }
    }

    public var englishName: String {
        switch self {
        case .written: return "Written"
        case .mcq: return "Multiple choice"
        case .oral: return "Oral"
        case .osce: return "OSCE"
        case .practical: return "Practical"
        case .assignment: return "Assignment"
        }
    }

    /// Retention to aim for in the final two weeks. Recall-heavy formats get a higher target.
    public var suggestedRetention: Double {
        switch self {
        case .mcq: return 0.92
        case .written, .oral, .practical: return 0.94
        case .osce: return 0.93
        case .assignment: return 0.90
        }
    }
}

public struct Exam: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: Int64
    public var name: String
    /// The exam day (any time on that day).
    public var date: Date
    public var format: ExamFormat
    /// Cards with one of these tags (or a subtag) count towards the exam.
    public var tags: [String]
    /// Cards in one of these decks (or a subdeck) count towards the exam.
    public var deckIDs: [Int64]
    /// Retention to aim for during the ramp.
    public var retention: Double
    /// Days before the exam that exam mode starts.
    public var rampDays: Int

    public init(id: Int64 = 0, name: String, date: Date, format: ExamFormat = .written, tags: [String] = [], deckIDs: [Int64] = [],
                retention: Double? = nil, rampDays: Int = 14) {
        self.id = id
        self.name = name
        self.date = date
        self.format = format
        self.tags = tags
        self.deckIDs = deckIDs
        self.retention = retention ?? format.suggestedRetention
        self.rampDays = rampDays
    }

    /// End of the exam day; after this the exam no longer changes scheduling.
    public var endOfExamDay: Date { Calendar.current.startOfDay(for: date).addingTimeInterval(86400) }
    /// Start of the exam morning, the moment intervals are capped to.
    public var examMorning: Date { Calendar.current.startOfDay(for: date).addingTimeInterval(6 * 3600) }
    public var rampStart: Date { Calendar.current.startOfDay(for: date).addingTimeInterval(-Double(rampDays) * 86400) }

    public func isActive(at now: Date) -> Bool { now >= rampStart && now < endOfExamDay }
    public func isOver(at now: Date) -> Bool { now >= endOfExamDay }

    public func daysLeft(from now: Date) -> Int {
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: date)).day ?? 0
    }
}

/// How ready a student is for an exam.
public struct ExamReadiness: Sendable, Equatable {
    /// All cards linked to the exam, suspended or not.
    public var totalCards: Int
    /// Cards still suspended (premade cards not unlocked yet).
    public var suspendedCards: Int
    /// Unlocked cards never studied.
    public var unseenCards: Int
    /// Cards studied at least once.
    public var studiedCards: Int
    /// Average predicted recall on exam morning over studied cards.
    public var predictedRecallStudied: Double?
    /// Average predicted recall over every unlocked card (unseen cards count as 0).
    public var predictedRecallAll: Double?

    public init(totalCards: Int = 0, suspendedCards: Int = 0, unseenCards: Int = 0, studiedCards: Int = 0,
                predictedRecallStudied: Double? = nil, predictedRecallAll: Double? = nil) {
        self.totalCards = totalCards
        self.suspendedCards = suspendedCards
        self.unseenCards = unseenCards
        self.studiedCards = studiedCards
        self.predictedRecallStudied = predictedRecallStudied
        self.predictedRecallAll = predictedRecallAll
    }
}

extension Library {
    func migrateExams() throws {
        try db.exec("""
        CREATE TABLE IF NOT EXISTS exams (
            id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, date REAL NOT NULL, format TEXT NOT NULL,
            tags TEXT NOT NULL DEFAULT '', deck_ids TEXT NOT NULL DEFAULT '', retention REAL NOT NULL DEFAULT 0.93,
            ramp_days INTEGER NOT NULL DEFAULT 14);
        """)
    }

    public func exams() throws -> [Exam] {
        try db.query("SELECT id, name, date, format, tags, deck_ids, retention, ramp_days FROM exams ORDER BY date") { s in
            Exam(id: s.int(0), name: s.string(1), date: Date(timeIntervalSince1970: s.double(2)),
                 format: ExamFormat(rawValue: s.string(3)) ?? .written,
                 tags: s.string(4).split(separator: " ").map(String.init),
                 deckIDs: s.string(5).split(separator: ",").compactMap { Int64($0) },
                 retention: s.double(6), rampDays: Int(s.int(7)))
        }
    }

    public func exam(id: Int64) throws -> Exam? { try exams().first { $0.id == id } }

    /// Saves an exam (inserts when `id` is 0) and returns its id.
    @discardableResult
    public func saveExam(_ exam: Exam) throws -> Int64 {
        let tags = exam.tags.map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "_") }
            .filter { !$0.isEmpty }.joined(separator: " ")
        let decks = exam.deckIDs.map(String.init).joined(separator: ",")
        let retention = min(max(exam.retention, 0.8), 0.97)
        if exam.id == 0 {
            try db.run("INSERT INTO exams (name, date, format, tags, deck_ids, retention, ramp_days) VALUES (?,?,?,?,?,?,?)",
                       [exam.name, exam.date.timeIntervalSince1970, exam.format.rawValue, tags, decks, retention, exam.rampDays])
            return db.lastInsertRowID
        }
        try db.run("UPDATE exams SET name=?, date=?, format=?, tags=?, deck_ids=?, retention=?, ramp_days=? WHERE id=?",
                   [exam.name, exam.date.timeIntervalSince1970, exam.format.rawValue, tags, decks, retention, exam.rampDays, exam.id])
        return exam.id
    }

    public func deleteExam(id: Int64) throws {
        try db.run("DELETE FROM exams WHERE id=?", [id])
    }

    /// Exams whose two-week ramp is running now, soonest first.
    public func activeExams(now: Date = Date()) throws -> [Exam] {
        try exams().filter { $0.isActive(at: now) }
    }

    /// Exams that have not happened yet, soonest first.
    public func upcomingExams(now: Date = Date()) throws -> [Exam] {
        try exams().filter { !$0.isOver(at: now) }
    }

    /// SQL condition matching an exam's cards (on `c` and `n`).
    func examCondition(_ exam: Exam) throws -> (String, [Any?]) {
        var parts: [String] = []
        var args: [Any?] = []
        for tag in exam.tags {
            parts.append("(instr(n.tags, ?) > 0 OR instr(n.tags, ?) > 0)")
            args += [" \(tag) ", " \(tag)::"]
        }
        var deckIDs = Set<Int64>()
        for id in exam.deckIDs { deckIDs.formUnion(try deckFamily(id)) }
        if !deckIDs.isEmpty { parts.append("c.deck_id IN (\(deckIDs.map(String.init).joined(separator: ",")))") }
        if parts.isEmpty { return ("0", []) }
        return ("(" + parts.joined(separator: " OR ") + ")", args)
    }

    /// The soonest active exam a card belongs to, if any.
    public func activeExam(forCard cardID: Int64, now: Date = Date()) throws -> Exam? {
        for exam in try activeExams(now: now) {
            let (cond, args) = try examCondition(exam)
            if try db.scalarInt("SELECT COUNT(*) FROM cards c JOIN notes n ON n.id = c.note_id WHERE c.id=? AND \(cond)", [cardID] + args) > 0 {
                return exam
            }
        }
        return nil
    }

    /// The scheduler to use for one card: in exam mode it aims for the exam's retention and caps intervals at the exam.
    public func scheduler(forCard cardID: Int64, now: Date = Date()) -> Scheduler {
        var settings = schedulingSettings
        guard let exam = try? activeExam(forCard: cardID, now: now) else { return Scheduler(settings: settings) }
        settings.desiredRetention = max(settings.desiredRetention, exam.retention)
        var s = Scheduler(settings: settings)
        s.examDate = exam.examMorning
        return s
    }

    public func examReadiness(_ exam: Exam) throws -> ExamReadiness {
        let (cond, args) = try examCondition(exam)
        let base = "FROM cards c JOIN notes n ON n.id = c.note_id WHERE \(cond)"
        var r = ExamReadiness()
        r.totalCards = Int(try db.scalarInt("SELECT COUNT(*) \(base)", args))
        r.suspendedCards = Int(try db.scalarInt("SELECT COUNT(*) \(base) AND c.suspended=1", args))
        r.unseenCards = Int(try db.scalarInt("SELECT COUNT(*) \(base) AND c.suspended=0 AND c.state=0", args))
        let fsrs = scheduler.fsrs
        let at = exam.examMorning.timeIntervalSince1970
        var sum = 0.0
        var n = 0
        for (stability, last) in try db.query("SELECT c.stability, c.last_review \(base) AND c.suspended=0 AND c.state<>0", args, { ($0.optDouble(0), $0.optDouble(1)) }) {
            guard let s = stability, let l = last else { continue }
            sum += fsrs.retrievability(elapsedDays: max(0, at - l) / 86400, stability: s)
            n += 1
        }
        r.studiedCards = n
        if n > 0 { r.predictedRecallStudied = sum / Double(n) }
        let unlocked = n + r.unseenCards
        if unlocked > 0 { r.predictedRecallAll = sum / Double(unlocked) }
        return r
    }

    /// Unlocks every suspended card that belongs to an exam. Takes a snapshot first.
    @discardableResult
    public func unlockExamCards(_ exam: Exam) throws -> Int {
        try snapshot(reason: "unlock-exam")
        let (cond, args) = try examCondition(exam)
        try db.run("UPDATE cards SET suspended=0 WHERE suspended=1 AND id IN (SELECT c.id FROM cards c JOIN notes n ON n.id = c.note_id WHERE \(cond))", args)
        return db.changes
    }
}

// MARK: - Aarhus University medicine (bachelor + kandidat)

/// The courses of the medical degree at Aarhus University, by semester, from bachelor.au.dk/medicin and
/// kandidat.au.dk/medicin (studieordning in force 2026). Used to suggest exams, decks and tags.
public enum AUCurriculum {
    public struct Course: Identifiable, Sendable, Hashable {
        public let semester: String   // e.g. "B2" (bachelor, 2nd semester) or "K4"
        public let name: String
        public let ects: Int
        public var id: String { semester + name }
        /// Suggested tag, e.g. "AU::B2::Funktionel_anatomi_og_histologi".
        public var tag: String { "AU::\(semester)::" + name.replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: ",", with: "") }
        /// Suggested deck, e.g. "AU Medicin::B2 Funktionel anatomi og histologi".
        public var deckName: String { "AU Medicin::\(semester) \(name)" }
    }

    public struct Semester: Identifiable, Sendable, Hashable {
        public let id: String
        public let title: String
        public let courses: [Course]
    }

    static func sem(_ id: String, _ title: String, _ courses: [(String, Int)]) -> Semester {
        Semester(id: id, title: title, courses: courses.map { Course(semester: id, name: $0.0, ects: $0.1) })
    }

    public static let semesters: [Semester] = [
        sem("B1", "Bachelor, 1. semester", [("Cellebiologi", 10), ("Genetik og personlig medicin", 10), ("Sundhedspsykologi", 10)]),
        sem("B2", "Bachelor, 2. semester", [("Funktionel anatomi og histologi", 30)]),
        sem("B3", "Bachelor, 3. semester", [("Medicinsk biokemi", 20), ("Neuroscience", 10)]),
        sem("B4", "Bachelor, 4. semester", [("Epidemiologi og biostatistik", 10), ("Medicinsk fysiologi", 20)]),
        sem("B5", "Bachelor, 5. semester", [("Medicinsk mikrobiologi og immunologi", 10), ("Farmakologi", 15)]),
        sem("B6", "Bachelor, 6. semester", [("Menneske, sundhed og samfund", 10), ("Patologi", 10)]),
        sem("K1", "Kandidat, 1. semester", [("Klinik 1 og sygdomslære 1", 25), ("Arbejdsmedicin og samfundsmedicin", 5)]),
        sem("K2", "Kandidat, 2. semester", [("Sygdomslære 2", 20)]),
        sem("K3", "Kandidat, 3. semester", [("Klinik 2", 20)]),
        sem("K4", "Kandidat, 4. semester", [("Hoved og nervesystem", 10), ("Psykiatri", 10)]),
        sem("K5", "Kandidat, 5. semester", [("Gynækologi, obstetrik og pædiatri", 25), ("Retsmedicin", 5)]),
        sem("K6", "Kandidat, 6. semester", [("Klinik 3 og sygdomslære 3", 25), ("Almen medicin", 5)]),
    ]

    public static var courses: [Course] { semesters.flatMap(\.courses) }
}
