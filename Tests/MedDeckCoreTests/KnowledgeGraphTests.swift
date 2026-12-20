import XCTest
@testable import MedDeckCore

final class KnowledgeGraphTests: XCTestCase {
    var dir: URL!
    var lib: Library!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("meddeck-graph-\(UUID().uuidString)")
        lib = try Library(directory: dir)
        try lib.db.run("INSERT INTO lectures (id, title, filename, added) VALUES (7, 'Renal physiology', 'renal.pdf', 0)")
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    func source(_ page: Int) -> String { "<a href=\"meddeck://lecture/7/\(page)\">Renal physiology · slide \(page + 1)</a>" }

    @discardableResult
    func basic(_ front: String, _ back: String, tags: [String], source: String = "") throws -> Int64 {
        try lib.addNote(noteTypeID: Library.basicNoteTypeID, fields: [front, back, "", source], tags: tags)
    }

    func testLectureRefParsesSourceLinks() {
        XCTAssertEqual(LectureRef.find(in: source(4)), LectureRef(lectureID: 7, page: 4))
        XCTAssertEqual(LectureRef.find(in: "meddeck://lecture/12"), LectureRef(lectureID: 12, page: 0))
        XCTAssertNil(LectureRef.find(in: "no link here"))
    }

    func testLinksAndBacklinks() throws {
        let a = try basic("Loop of Henle", "concentrates urine", tags: [])
        let b = try basic("ADH", "inserts aquaporin-2", tags: [])
        try lib.linkNotes(from: a, to: b)
        try lib.linkNotes(from: a, to: b)
        try lib.linkNotes(from: a, to: a)
        XCTAssertEqual(try lib.outgoingLinks(of: a), [b])
        XCTAssertEqual(try lib.backlinks(of: b), [a])
        XCTAssertEqual(try lib.backlinks(of: a), [])
        try lib.unlinkNotes(from: b, to: a)
        XCTAssertEqual(try lib.outgoingLinks(of: a), [])
    }

    func testGraphConnectsSharedTagsLecturesAndLinks() throws {
        let a = try basic("Loop of Henle", "x", tags: ["Renal::Tubule", "Lecture::Renal"], source: source(2))
        let b = try basic("Macula densa", "y", tags: ["Renal::Tubule"], source: source(2))
        let c = try basic("Lonely card", "z", tags: ["Unique"])
        try lib.linkNotes(from: c, to: a)

        let g = try lib.knowledgeGraph()
        XCTAssertEqual(g.nodes.filter { $0.kind == .note }.count, 3)
        // "Unique" has one note so relates nothing; "Lecture::Renal" repeats the lecture hub.
        XCTAssertEqual(g.nodes.filter { $0.kind == .tag }.map(\.tag), ["Renal::Tubule"])
        let lecture = try XCTUnwrap(g.nodes.firstIndex { $0.kind == .lecture })
        XCTAssertEqual(g.nodes[lecture].label, "Renal physiology")
        XCTAssertEqual(g.nodes[lecture].size, 2)
        XCTAssertEqual(g.edges.filter { $0.kind == .tag }.count, 2)
        XCTAssertEqual(g.edges.filter { $0.kind == .lecture }.count, 2)
        let link = try XCTUnwrap(g.edges.first { $0.kind == .link })
        XCTAssertEqual(g.nodes[link.from].noteID, c)
        XCTAssertEqual(g.nodes[link.to].noteID, a)
        XCTAssertEqual(try lib.lectureSiblings(of: a), [b])

        var opts = GraphOptions()
        opts.tagDepth = 1
        opts.showLectures = false
        opts.showLinks = false
        let g2 = try lib.knowledgeGraph(opts)
        XCTAssertEqual(Set(g2.nodes.filter { $0.kind == .tag }.compactMap(\.tag)), ["Renal"])
        XCTAssertTrue(g2.edges.allSatisfy { $0.kind == .tag })
    }

    func testMasteryReflectsReviews() throws {
        let a = try basic("Studied", "x", tags: [])
        let b = try basic("Unseen", "y", tags: [])
        let card = try XCTUnwrap(try lib.db.query("SELECT \(Library.cardColumns) FROM cards c WHERE note_id=?", [a], Library.readCard).first)
        try lib.answer(card, rating: .good)
        let m = try lib.noteMastery()
        XCTAssertGreaterThan(try XCTUnwrap(m[a]?.recall), 0.9)
        XCTAssertEqual(m[b], .new)
        try lib.db.run("UPDATE cards SET suspended=1 WHERE note_id=?", [b])
        XCTAssertEqual(try lib.noteMastery()[b], .suspended)
        XCTAssertEqual(try lib.knowledgeGraph().nodes.filter { $0.kind == .note }.count, 1)
    }

    func testGraphCapsLargeScopesKeepingLinkedNotes() throws {
        var ids: [Int64] = []
        for i in 0..<12 { ids.append(try basic("Card \(i)", "", tags: ["T"])) }
        try lib.linkNotes(from: ids[10], to: ids[11])
        var opts = GraphOptions()
        opts.maxNotes = 4
        let g = try lib.knowledgeGraph(opts)
        XCTAssertTrue(g.truncated)
        XCTAssertEqual(g.totalNotes, 12)
        let shown = Set(g.nodes.compactMap(\.noteID))
        XCTAssertEqual(shown.count, 4)
        XCTAssertTrue(shown.contains(ids[10]) && shown.contains(ids[11]))
    }

    func testLayoutSeparatesNodesAndKeepsEdgesShort() throws {
        for i in 0..<40 { try basic("Card \(i)", "", tags: ["Group\(i % 4)"]) }
        let g = try lib.knowledgeGraph()
        var layout = ForceLayout(graph: g)
        layout.run(steps: 300)
        XCTAssertTrue(layout.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite })
        let p = layout.positions
        var minDist = Double.infinity
        for i in p.indices { for j in p.indices where j > i { minDist = min(minDist, ((p[i] - p[j]) * (p[i] - p[j])).sum().squareRoot()) } }
        XCTAssertGreaterThan(minDist, 2)
        let edgeLengths = g.edges.map { e -> Double in let d = p[e.from] - p[e.to]; return (d * d).sum().squareRoot() }
        XCTAssertLessThan(edgeLengths.reduce(0, +) / Double(edgeLengths.count), 200)
    }

    func testTitleStripsClozeAndHTML() {
        XCTAssertEqual(Library.title(fieldNames: ["Text"], fields: ["The <b>{{c1::kidney}}</b> filters&nbsp;blood"]), "The kidney filters blood")
    }

    func testMarkdownExport() throws {
        let a = try lib.addNote(noteTypeID: Library.clozeNoteTypeID,
                                fields: ["The {{c1::loop of Henle}} makes urine concentrated<br><img src=\"henle.png\">", "", source(2)],
                                tags: ["#AK_Step1::Renal", "Lecture::Renal"])
        let b = try basic("ADH acts on?", "Collecting duct", tags: ["Renal"])
        try lib.linkNotes(from: a, to: b)
        try lib.setLectureNoteForExportTest(lecture: 7, page: 2, text: "Countercurrent multiplier")
        try Data("png".utf8).write(to: lib.mediaDirectory.appendingPathComponent("henle.png"))
        try Data("%PDF".utf8).write(to: lib.lecturesDirectory.appendingPathComponent("renal.pdf"))

        let out = dir.appendingPathComponent("export")
        let r = try MarkdownExport(library: lib).export(to: out)
        XCTAssertEqual(r.notes, 2)
        XCTAssertEqual(r.lectures, 1)
        XCTAssertEqual(r.media, 2)

        let cards = try FileManager.default.contentsOfDirectory(atPath: out.appendingPathComponent("Cards").path)
        let aFile = try XCTUnwrap(cards.first { $0.hasSuffix("(\(a)).md") })
        let text = try String(contentsOf: out.appendingPathComponent("Cards/\(aFile)"), encoding: .utf8)
        XCTAssertTrue(text.hasPrefix("---\nid: \(a)\n"))
        XCTAssertTrue(text.contains("  - \"AK_Step1/Renal\""))
        XCTAssertTrue(text.contains("lecture: \"[[Lectures/Renal physiology]]\""))
        XCTAssertTrue(text.contains("slide: 3"))
        XCTAssertTrue(text.contains("==loop of Henle=="))
        XCTAssertTrue(text.contains("![[media/henle.png]]"))
        XCTAssertTrue(text.contains("[[Lectures/Renal physiology#Slide 3|Renal physiology · slide 3]]"))
        XCTAssertTrue(text.contains("## Links\n\n- [[Cards/ADH acts on (\(b))]]"))

        let lecture = try String(contentsOf: out.appendingPathComponent("Lectures/Renal physiology.md"), encoding: .utf8)
        XCTAssertTrue(lecture.contains("## Slide 3"))
        XCTAssertTrue(lecture.contains("Countercurrent multiplier"))
        XCTAssertTrue(lecture.contains("[[media/renal.pdf#page=3|Open slide 3]]"))
        XCTAssertTrue(lecture.contains("- [[Cards/\(aFile.dropLast(3))]]"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.appendingPathComponent("media/henle.png").path))
    }
}

extension Library {
    func setLectureNoteForExportTest(lecture: Int64, page: Int, text: String) throws {
        try db.run("INSERT OR REPLACE INTO lecture_notes (lecture_id, page, text) VALUES (?,?,?)", [lecture, page, text])
    }
}
