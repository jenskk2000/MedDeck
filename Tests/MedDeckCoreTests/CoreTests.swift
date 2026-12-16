import XCTest
@testable import MedDeckCore

final class FSRSTests: XCTestCase {
    let fsrs = FSRS()

    func testInitialStateUsesFirstFourWeights() {
        let m = fsrs.nextState(current: nil, elapsedDays: 0, rating: .good)
        XCTAssertEqual(m.stability, FSRS.defaultWeights[2], accuracy: 1e-9)
        XCTAssertTrue((1...10).contains(m.difficulty))
    }

    func testRetrievabilityIsNinetyPercentAtStability() {
        XCTAssertEqual(fsrs.retrievability(elapsedDays: 10, stability: 10), 0.9, accuracy: 1e-9)
        XCTAssertEqual(fsrs.interval(stability: 10), 10, accuracy: 1e-6)
    }

    func testSuccessfulReviewGrowsStabilityAndLapseShrinksIt() {
        let m = MemoryState(stability: 10, difficulty: 5)
        let good = fsrs.nextState(current: m, elapsedDays: 10, rating: .good)
        let again = fsrs.nextState(current: m, elapsedDays: 10, rating: .again)
        XCTAssertGreaterThan(good.stability, 10)
        XCTAssertLessThan(again.stability, 10)
        XCTAssertGreaterThan(again.difficulty, good.difficulty)
    }

    func testHigherRetentionGivesShorterIntervals() {
        let strict = FSRS(desiredRetention: 0.95)
        XCTAssertLessThan(strict.interval(stability: 10), fsrs.interval(stability: 10))
    }
}

final class SchedulerTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testNewCardWalksThroughLearningSteps() {
        let s = Scheduler()
        let c1 = s.schedule(CardSchedule(), rating: .good, now: now)
        XCTAssertEqual(c1.state, .learning)
        XCTAssertEqual(c1.due.timeIntervalSince(now), 600, accuracy: 1)
        let c2 = s.schedule(c1, rating: .good, now: c1.due)
        XCTAssertEqual(c2.state, .review)
        XCTAssertGreaterThanOrEqual(c2.due.timeIntervalSince(c1.due), 86400)
    }

    func testAgainOnReviewGoesToRelearning() {
        let s = Scheduler()
        let review = CardSchedule(state: .review, due: now, stability: 20, difficulty: 5, lastReview: now.addingTimeInterval(-20 * 86400), reps: 5)
        let c = s.schedule(review, rating: .again, now: now)
        XCTAssertEqual(c.state, .relearning)
        XCTAssertEqual(c.lapses, 1)
    }

    func testReviewIntervalsAreOrdered() {
        let s = Scheduler()
        let review = CardSchedule(state: .review, due: now, stability: 20, difficulty: 5, lastReview: now.addingTimeInterval(-20 * 86400), reps: 5)
        let p = s.preview(review, now: now)
        XCTAssertLessThan(p[.hard]!, p[.good]!)
        XCTAssertLessThan(p[.good]!, p[.easy]!)
        XCTAssertLessThan(p[.again]!, p[.hard]!)
    }
}

final class RenderingTests: XCTestCase {
    func testClozeRendering() {
        let text = "{{c1::Aldosterone}} acts on the {{c2::principal cells::cell type}}"
        XCTAssertEqual(Cloze.numbers(in: text), [1, 2])
        let q2 = Cloze.render(text, number: 2, answer: false)
        XCTAssertTrue(q2.contains("[cell type]"))
        XCTAssertTrue(q2.contains("Aldosterone"))
        let a2 = Cloze.render(text, number: 2, answer: true)
        XCTAssertTrue(a2.contains("principal cells"))
    }

    func testNestedCloze() {
        XCTAssertEqual(Cloze.numbers(in: "{{c1::outer {{c2::inner}} text}}"), [1, 2])
    }

    func testTemplateSectionsAndFrontSide() {
        let r = TemplateRenderer(fields: ["Front": "Q", "Back": "A", "Extra": ""])
        let q = r.render("{{Front}}{{#Extra}}EXTRA{{/Extra}}{{^Extra}}none{{/Extra}}", answer: false)
        XCTAssertEqual(q, "Qnone")
        XCTAssertEqual(r.render("{{FrontSide}}|{{Back}}", answer: true, frontSide: q), "Qnone|A")
    }
}

final class LibraryTests: XCTestCase {
    var dir: URL!
    var lib: Library!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("meddeck-test-\(UUID().uuidString)")
        lib = try Library(directory: dir)
    }

    override func tearDownWithError() throws {
        lib = nil
        try? FileManager.default.removeItem(at: dir)
    }

    func testAddClozeNoteCreatesOneCardPerCloze() throws {
        let note = try lib.addNote(noteTypeID: Library.clozeNoteTypeID, fields: ["{{c1::K+}} and {{c2::Na+}}", "", ""], tags: ["Renal"])
        let count = try lib.db.scalarInt("SELECT COUNT(*) FROM cards WHERE note_id=?", [note])
        XCTAssertEqual(count, 2)
        let counts = try lib.counts(scope: .tag("Renal"))
        XCTAssertEqual(counts.new, 2)
    }

    func testStudyLoopAndStats() throws {
        try lib.addNote(noteTypeID: Library.basicNoteTypeID, fields: ["Front", "Back", "", ""])
        let card = try XCTUnwrap(lib.nextCard(scope: .all))
        let rendered = try lib.render(card)
        XCTAssertTrue(rendered.question.contains("Front"))
        XCTAssertTrue(rendered.answer.contains("Back"))
        try lib.answer(card, rating: .good)
        XCTAssertEqual(try lib.reviewsCount(since: Date().addingTimeInterval(-60)), 1)
        XCTAssertEqual(try lib.streak(), 1)
    }

    func testImageOcclusionCards() throws {
        let masks = [OcclusionMask(x: 0.1, y: 0.1, w: 0.2, h: 0.1, group: 0, label: "Aorta"),
                     OcclusionMask(x: 0.5, y: 0.5, w: 0.2, h: 0.1, group: 1, label: "IVC")]
        let json = String(decoding: try JSONEncoder().encode(masks), as: UTF8.self)
        let note = try lib.addNote(noteTypeID: Library.imageOcclusionNoteTypeID, fields: ["heart.png", json, "Heart", "", ""])
        XCTAssertEqual(try lib.db.scalarInt("SELECT COUNT(*) FROM cards WHERE note_id=?", [note]), 2)
        let card = try XCTUnwrap(lib.nextCard(scope: .all))
        let r = try lib.render(card)
        XCTAssertTrue(r.question.contains("io-target"))
        XCTAssertTrue(r.answer.contains("Aorta") || r.answer.contains("IVC"))
    }

    func testDeckHierarchy() throws {
        let child = try lib.ensureDeck(named: "Step 1::Cardio")
        let parent = try XCTUnwrap(try lib.decks().first { $0.name == "Step 1" })
        XCTAssertTrue(try lib.deckFamily(parent.id).contains(child))
    }
}

final class ImportTests: XCTestCase {
    /// Builds a tiny legacy (schema 11) .apkg and imports it.
    func testLegacyApkgImport() throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("apkg-\(UUID().uuidString)")
        let pkg = work.appendingPathComponent("pkg")
        try fm.createDirectory(at: pkg, withIntermediateDirectories: true)
        let col = try SQLiteDB(path: pkg.appendingPathComponent("collection.anki2").path)
        let models = #"{"555":{"id":555,"name":"Cloze+","type":1,"css":".card{}","flds":[{"name":"Text","ord":0},{"name":"Extra","ord":1}],"tmpls":[{"name":"Cloze","ord":0,"qfmt":"{{cloze:Text}}","afmt":"{{cloze:Text}}<br>{{Extra}}"}]}}"#
        let decks = #"{"1":{"id":1,"name":"Default"},"77":{"id":77,"name":"Step1::Renal"}}"#
        try col.exec("""
            CREATE TABLE col (crt INTEGER, models TEXT, decks TEXT);
            CREATE TABLE notes (id INTEGER, guid TEXT, mid INTEGER, mod INTEGER, tags TEXT, flds TEXT);
            CREATE TABLE cards (id INTEGER, nid INTEGER, did INTEGER, odid INTEGER, ord INTEGER, type INTEGER, queue INTEGER,
                                due INTEGER, ivl INTEGER, reps INTEGER, lapses INTEGER, data TEXT, flags INTEGER);
            """)
        try col.run("INSERT INTO col VALUES (?,?,?)", [1_600_000_000, models, decks])
        try col.run("INSERT INTO notes VALUES (10, 'g1', 555, 1700000000, ' Renal::K ', ?)", ["{{c1::Potassium}} is mostly intracellular\u{1f}extra"])
        try col.run("INSERT INTO cards VALUES (11, 10, 77, 0, 0, 0, 0, 5, 0, 0, 0, '', 0)")
        try col.run("INSERT INTO cards VALUES (12, 10, 77, 0, 1, 2, 2, 100, 30, 4, 0, '{\"s\":42.0,\"d\":6.5}', 0)")
        try #"{"0":"img.png"}"#.write(to: pkg.appendingPathComponent("media"), atomically: true, encoding: .utf8)
        try Data([1, 2, 3]).write(to: pkg.appendingPathComponent("0"))
        let apkg = work.appendingPathComponent("deck.apkg")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-c", "-k", pkg.path, apkg.path]
        try p.run(); p.waitUntilExit()

        let lib = try Library(directory: work.appendingPathComponent("lib"))
        let r = try ApkgImporter(library: lib).importPackage(at: apkg, premade: true)
        XCTAssertEqual(r.notes, 1)
        XCTAssertEqual(r.cards, 2)
        XCTAssertEqual(r.media, 1)
        let note = try XCTUnwrap(lib.noteContent(noteID: 10))
        XCTAssertEqual(note.fields[0], "{{c1::Potassium}} is mostly intracellular")
        XCTAssertEqual(note.tags, ["Renal::K"])
        XCTAssertTrue(try lib.decks().contains { $0.name == "Step1::Renal" })
        // The new card arrives suspended (premade); the review card keeps its FSRS memory.
        XCTAssertEqual(try lib.suspendedCount(scope: .tag("Renal")), 1)
        let review = try XCTUnwrap(lib.card(id: 12))
        XCTAssertEqual(review.schedule.state, .review)
        XCTAssertEqual(review.schedule.stability, 42.0)
        XCTAssertEqual(try lib.unlock(scope: .tag("Renal")), 1)
        try? fm.removeItem(at: work)
    }

    func testMCPToolsList() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mcp-\(UUID().uuidString)")
        let api = AgentAPI(library: try Library(directory: dir))
        let resp = try XCTUnwrap(api.handleMCP(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#))
        XCTAssertTrue(resp.contains("search_notes"))
        let add = try XCTUnwrap(api.handleMCP(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"add_note","arguments":{"type":"basic","front":"Q","back":"A"}}}"#))
        XCTAssertTrue(add.contains("note_id"))
        XCTAssertFalse(add.contains("isError"))
    }
}
