import XCTest
@testable import MedDeckCore

/// Builds a small legacy .apkg with a note type that has a personal field.
func makePackage(in work: URL, name: String, notes: [(id: Int64, guid: String, mod: Int, tags: String, fields: [String])],
                 cards: [(id: Int64, nid: Int64, ord: Int)]) throws -> URL {
    let fm = FileManager.default
    let pkg = work.appendingPathComponent("pkg-\(name)")
    try? fm.removeItem(at: pkg)
    try fm.createDirectory(at: pkg, withIntermediateDirectories: true)
    let col = try SQLiteDB(path: pkg.appendingPathComponent("collection.anki2").path)
    let models = #"{"555":{"id":555,"name":"AnKingOverhaul","type":1,"css":"","flds":[{"name":"Text","ord":0},{"name":"Extra","ord":1},{"name":"Personal Notes","ord":2}],"tmpls":[{"name":"Cloze","ord":0,"qfmt":"{{cloze:Text}}","afmt":"{{cloze:Text}}"}]}}"#
    let decks = #"{"1":{"id":1,"name":"Default"},"77":{"id":77,"name":"AnKing::Renal"}}"#
    try col.exec("""
        CREATE TABLE col (crt INTEGER, models TEXT, decks TEXT);
        CREATE TABLE notes (id INTEGER, guid TEXT, mid INTEGER, mod INTEGER, tags TEXT, flds TEXT);
        CREATE TABLE cards (id INTEGER, nid INTEGER, did INTEGER, odid INTEGER, ord INTEGER, type INTEGER, queue INTEGER,
                            due INTEGER, ivl INTEGER, reps INTEGER, lapses INTEGER, data TEXT, flags INTEGER);
        """)
    try col.run("INSERT INTO col VALUES (?,?,?)", [1_600_000_000, models, decks])
    for n in notes {
        try col.run("INSERT INTO notes VALUES (?,?,555,?,?,?)", [n.id, n.guid, n.mod, n.tags, n.fields.joined(separator: "\u{1f}")])
    }
    for c in cards { try col.run("INSERT INTO cards VALUES (?, ?, 77, 0, ?, 0, 0, 1, 0, 0, 0, '', 0)", [c.id, c.nid, c.ord]) }
    let apkg = work.appendingPathComponent("\(name).apkg")
    try? fm.removeItem(at: apkg)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    p.arguments = ["-c", "-k", pkg.path, apkg.path]
    try p.run(); p.waitUntilExit()
    return apkg
}

final class DeckUpdateTests: XCTestCase {
    func testUpdateKeepsPersonalWorkAndProgress() throws {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("upd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let v1 = try makePackage(in: work, name: "v1", notes: [
            (10, "g1", 1_700_000_000, " Renal::K ", ["{{c1::K+}} is intracellular", "old extra", ""]),
            (20, "g2", 1_700_000_000, " Renal::Na ", ["{{c1::Na+}} is extracellular", "", ""]),
        ], cards: [(11, 10, 0), (21, 20, 0)])
        let lib = try Library(directory: work.appendingPathComponent("lib"))
        let importer = ApkgImporter(library: lib)
        _ = try importer.importPackage(at: v1, premade: true)

        // The student unlocks and studies note 10, writes a personal note on it, and edits note 20 by hand.
        _ = try lib.unlock(scope: .tag("Renal::K"))
        let card = try XCTUnwrap(lib.card(id: 11))
        _ = try lib.answer(card, rating: .good)
        try lib.updateNote(noteID: 10, fields: ["{{c1::K+}} is intracellular", "old extra", "seen in lecture 4"], tags: ["Renal::K", "AU::B4::Fysiologi"])
        try lib.db.run("UPDATE notes SET source_mtime = mtime WHERE id=10") // personal field only: treat as not edited
        try lib.updateNote(noteID: 20, fields: ["{{c1::Na+}} is mostly extracellular (my wording)", "", ""])

        let v2 = try makePackage(in: work, name: "v2", notes: [
            (10, "g1", 1_800_000_000, " Renal::K #AK_v13 ", ["{{c1::K+}} is intracellular{{c2::(~98%)}}", "new extra", ""]),
            (20, "g2", 1_800_000_000, " Renal::Na ", ["{{c1::Na+}} is extracellular (fixed)", "", ""]),
            (30, "g3", 1_800_000_000, " Renal::Ca ", ["{{c1::Ca2+}} new note", "", ""]),
        ], cards: [(11, 10, 0), (12, 10, 1), (21, 20, 0), (31, 30, 0)])

        let preview = try importer.updatePackage(at: v2, apply: false)
        XCTAssertEqual(preview.newNotes, 1)
        XCTAssertEqual(preview.updatedNotes, 1)          // note 10 (note 20 is kept as you edited it)
        XCTAssertEqual(preview.keptLocalEdits, 1)
        XCTAssertEqual(preview.newCards, 2)              // c2 on note 10 + note 30
        XCTAssertEqual(preview.protectedFields, ["Personal Notes"])
        XCTAssertFalse(preview.applied)
        XCTAssertEqual(try lib.noteContent(noteID: 10)?.fields[1], "old extra", "preview must not write")

        let applied = try importer.updatePackage(at: v2, apply: true)
        XCTAssertTrue(applied.applied)
        let n10 = try XCTUnwrap(lib.noteContent(noteID: 10))
        XCTAssertEqual(n10.fields, ["{{c1::K+}} is intracellular{{c2::(~98%)}}", "new extra", "seen in lecture 4"])
        XCTAssertEqual(Set(n10.tags), ["Renal::K", "AU::B4::Fysiologi", "#AK_v13"])
        XCTAssertEqual(try lib.noteContent(noteID: 20)?.fields[0], "{{c1::Na+}} is mostly extracellular (my wording)")
        XCTAssertNotNil(try lib.noteContent(noteID: 30))
        // Progress and suspension are untouched; new cards arrive suspended.
        let studied = try XCTUnwrap(lib.card(id: 11))
        XCTAssertEqual(studied.schedule.reps, 1)
        XCTAssertEqual(try lib.db.scalarInt("SELECT suspended FROM cards WHERE id=11"), 0)
        XCTAssertEqual(try lib.db.scalarInt("SELECT suspended FROM cards WHERE id=12"), 1)
        XCTAssertEqual(try lib.db.scalarInt("SELECT COUNT(*) FROM cards"), 4)

        // Running the same update again changes nothing.
        let again = try importer.updatePackage(at: v2, apply: false)
        XCTAssertEqual(again.newNotes + again.updatedNotes + again.newCards, 0)
    }
}

final class ExamTests: XCTestCase {
    var lib: Library!
    override func setUpWithError() throws {
        lib = try Library(directory: FileManager.default.temporaryDirectory.appendingPathComponent("exam-\(UUID().uuidString)"))
    }

    func testIntervalCapHalvesTimeLeft() {
        var s = Scheduler()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        s.examDate = now.addingTimeInterval(10 * 86400)
        XCTAssertEqual(s.capped(30, now: now), 5)
        XCTAssertEqual(s.capped(3, now: now), 3)    // lands before the exam: unchanged
        s.examDate = nil
        XCTAssertEqual(s.capped(30, now: now), 30)
    }

    func testExamModeRaisesRetentionAndCaps() throws {
        let noteID = try lib.addNote(noteTypeID: Library.basicNoteTypeID, fields: ["Q", "A", "", ""], tags: ["AU::B2::Anatomi"], deckID: Library.defaultDeckID)
        let cardID = try lib.db.scalarInt("SELECT id FROM cards WHERE note_id=?", [noteID])
        let now = Date()
        let exam = Exam(name: "Anatomi", date: now.addingTimeInterval(6 * 86400), format: .oral, tags: ["AU::B2"])
        let id = try lib.saveExam(exam)
        XCTAssertEqual(try lib.activeExam(forCard: cardID, now: now)?.id, id)
        let sched = lib.scheduler(forCard: cardID, now: now)
        XCTAssertEqual(sched.settings.desiredRetention, 0.94, accuracy: 0.0001)
        XCTAssertNotNil(sched.examDate)

        // A mature card due in months comes back before the exam.
        var card = try XCTUnwrap(lib.card(id: cardID))
        card.schedule = CardSchedule(state: .review, due: now, stability: 200, difficulty: 5, lastReview: now.addingTimeInterval(-100 * 86400), reps: 5)
        let next = try lib.answer(card, rating: .good, now: now)
        XCTAssertLessThan(next.schedule.due, exam.examMorning)

        // Outside the ramp, no exam applies.
        XCTAssertNil(try lib.activeExam(forCard: cardID, now: now.addingTimeInterval(-30 * 86400)))
        XCTAssertNil(try lib.activeExam(forCard: cardID, now: now.addingTimeInterval(8 * 86400)))

        let r = try lib.examReadiness(try XCTUnwrap(lib.exam(id: id)))
        XCTAssertEqual(r.totalCards, 1)
        XCTAssertEqual(r.studiedCards, 1)
        XCTAssertNotNil(r.predictedRecallStudied)
        XCTAssertEqual(try lib.counts(scope: .exam(id)).total, 1)
    }

    func testAUCurriculum() {
        XCTAssertEqual(AUCurriculum.semesters.count, 12)
        let anatomy = AUCurriculum.courses.first { $0.name == "Funktionel anatomi og histologi" }
        XCTAssertEqual(anatomy?.tag, "AU::B2::Funktionel_anatomi_og_histologi")
    }
}

final class StudyToolTests: XCTestCase {
    func testMissedQuestionsAndSlowCards() throws {
        let lib = try Library(directory: FileManager.default.temporaryDirectory.appendingPathComponent("miss-\(UUID().uuidString)"))
        let a = try lib.addNote(noteTypeID: Library.basicNoteTypeID, fields: ["Q1", "A1", "", ""], tags: ["#AK_Step1_v12::#UWorld::Step::12345"])
        _ = try lib.addNote(noteTypeID: Library.basicNoteTypeID, fields: ["Q2", "A2", "", ""], tags: ["#AK_Step1_v12::#UWorld::Step::999"])
        try lib.suspendAll(scope: .all)
        let dry = try lib.markMissedQuestions("12345, 777", apply: false)
        XCTAssertEqual(dry.matchedIDs, ["12345"])
        XCTAssertEqual(dry.unmatchedIDs, ["777"])
        XCTAssertEqual(dry.unlocked, 1)
        XCTAssertEqual(try lib.suspendedCount(scope: .all), 2)
        let r = try lib.markMissedQuestions("12345 777")
        XCTAssertEqual(r.unlocked, 1)
        XCTAssertEqual(try lib.suspendedCount(scope: .all), 1)
        XCTAssertTrue(try XCTUnwrap(lib.noteContent(noteID: a)).tags.contains(r.tag))

        // Slow card: three reviews over 20 s each.
        var card = try XCTUnwrap(lib.nextCard(scope: .all))
        let t0 = Date().addingTimeInterval(-10 * 86400)
        for i in 0..<3 { card = try lib.answer(card, rating: .good, now: t0.addingTimeInterval(Double(i) * 86400), duration: 25) }
        let slow = try lib.slowCards()
        XCTAssertEqual(slow.map(\.id), [card.id])
        XCTAssertEqual(slow.first?.slowSeconds ?? 0, 25, accuracy: 0.01)
        XCTAssertEqual(try lib.leeches().count, 1)
    }

    func testAgentExamTools() throws {
        let api = AgentAPI(library: try Library(directory: FileManager.default.temporaryDirectory.appendingPathComponent("ag-\(UUID().uuidString)")))
        let out = try api.call("add_exam", ["date": "2027-01-20", "au_course": "anatomi", "format": "oral"]) as? [String: Any]
        XCTAssertNotNil(out?["exam_id"])
        let list = try XCTUnwrap(api.call("list_exams", [:]) as? [[String: Any]])
        XCTAssertEqual(list.first?["name"] as? String, "Funktionel anatomi og histologi")
        XCTAssertEqual(list.first?["tags"] as? [String], ["AU::B2::Funktionel_anatomi_og_histologi"])
    }
}
