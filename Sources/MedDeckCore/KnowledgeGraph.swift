import Foundation

// Obsidian-style links between notes, and the "links map": every note and how it relates to
// the others through shared tags, shared lectures and explicit links, coloured by mastery.

/// Where a note came from in a lecture PDF, read from its `meddeck://lecture/<id>/<page>` source link.
public struct LectureRef: Hashable, Sendable {
    public let lectureID: Int64
    /// Zero-based page index.
    public let page: Int

    public var url: URL { URL(string: "meddeck://lecture/\(lectureID)/\(page)")! }

    /// Finds the first lecture link in a note's fields.
    public static func find(in text: String) -> LectureRef? {
        guard let r = text.range(of: #"meddeck://lecture/(\d+)(/(\d+))?"#, options: .regularExpression) else { return nil }
        let parts = text[r].dropFirst("meddeck://lecture/".count).split(separator: "/")
        guard let id = parts.first.flatMap({ Int64($0) }) else { return nil }
        return LectureRef(lectureID: id, page: parts.count > 1 ? Int(parts[1]) ?? 0 : 0)
    }
}

/// How well a note is known now: the average recall probability of its studied cards.
public enum MasteryLevel: Sendable, Equatable {
    case suspended, new
    case studied(Double)

    public var recall: Double? { if case .studied(let r) = self { return r } else { return nil } }
}

public struct GraphNode: Identifiable, Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case note, tag, lecture }
    /// "n:<note id>", "t:<tag>" or "l:<lecture id>".
    public let id: String
    public let kind: Kind
    public let label: String
    public var noteID: Int64?
    public var lectureID: Int64?
    public var tag: String?
    public var mastery: MasteryLevel
    /// Notes attached to a tag or lecture hub; 1 for a note.
    public var size: Int
}

public struct GraphEdge: Sendable, Equatable, Hashable {
    public enum Kind: Sendable, Equatable, Hashable { case tag, lecture, link }
    public let from: Int
    public let to: Int
    public let kind: Kind
}

public struct KnowledgeGraph: Sendable {
    public var nodes: [GraphNode] = []
    public var edges: [GraphEdge] = []
    /// True when the scope held more notes than `GraphOptions.maxNotes` and some were left out.
    public var truncated = false
    public var totalNotes = 0

    public func neighbours(of index: Int) -> [Int] {
        edges.compactMap { $0.from == index ? $0.to : ($0.to == index ? $0.from : nil) }
    }

    public init() {}
}

public struct GraphOptions: Sendable, Equatable {
    public var scope: StudyScope = .all
    public var showTags = true
    public var showLectures = true
    public var showLinks = true
    /// Cut hierarchical tags to this many `::` levels (nil keeps the full tag), so cards group by topic.
    public var tagDepth: Int? = nil
    /// Tags shared by fewer notes than this relate nothing and are left out.
    public var minTagNotes = 2
    public var includeSuspended = false
    public var maxNotes = 800

    public init() {}
}

extension Library {
    // MARK: - Explicit links

    func ensureLinksTable() throws {
        try db.exec("""
        CREATE TABLE IF NOT EXISTS note_links (from_note INTEGER NOT NULL, to_note INTEGER NOT NULL, created REAL NOT NULL,
            PRIMARY KEY (from_note, to_note));
        CREATE INDEX IF NOT EXISTS note_links_to ON note_links(to_note);
        """)
    }

    /// Links one note to another, like an Obsidian `[[link]]`. The other note shows it as a backlink.
    public func linkNotes(from: Int64, to: Int64) throws {
        guard from != to else { return }
        try ensureLinksTable()
        try db.run("INSERT OR IGNORE INTO note_links (from_note, to_note, created) VALUES (?,?,?)", [from, to, Date().timeIntervalSince1970])
    }

    public func unlinkNotes(from: Int64, to: Int64) throws {
        try ensureLinksTable()
        try db.run("DELETE FROM note_links WHERE (from_note=? AND to_note=?) OR (from_note=? AND to_note=?)", [from, to, to, from])
    }

    /// Notes this note links to.
    public func outgoingLinks(of noteID: Int64) throws -> [Int64] {
        try ensureLinksTable()
        return try db.query("SELECT to_note FROM note_links WHERE from_note=? AND to_note IN (SELECT id FROM notes) ORDER BY created",
                            [noteID]) { $0.int(0) }
    }

    /// Notes that link to this note.
    public func backlinks(of noteID: Int64) throws -> [Int64] {
        try ensureLinksTable()
        return try db.query("SELECT from_note FROM note_links WHERE to_note=? AND from_note IN (SELECT id FROM notes) ORDER BY created",
                            [noteID]) { $0.int(0) }
    }

    /// Notes made from the same lecture slide (or, with `samePageOnly` false, the same lecture), not counting this one.
    public func lectureSiblings(of noteID: Int64, samePageOnly: Bool = true) throws -> [Int64] {
        guard let note = try noteContent(noteID: noteID), let ref = LectureRef.find(in: note.fields.joined(separator: " ")) else { return [] }
        let pattern = samePageOnly ? "%meddeck://lecture/\(ref.lectureID)/\(ref.page)\"%" : "%meddeck://lecture/\(ref.lectureID)/%"
        return try db.query("SELECT id FROM notes WHERE fields LIKE ? AND id <> ? ORDER BY id", [pattern, noteID]) { $0.int(0) }
    }

    /// A short, plain-text title for a note: its first non-empty field.
    public func noteTitle(_ noteID: Int64) -> String {
        guard let note = try? noteContent(noteID: noteID) else { return "Note \(noteID)" }
        return Self.title(fieldNames: note.fieldNames, fields: note.fields)
    }

    static func title(fieldNames: [String], fields: [String]) -> String {
        let preferred = ["Text", "Front", "Header"]
        var candidates: [String] = []
        for name in preferred { if let i = fieldNames.firstIndex(of: name), i < fields.count { candidates.append(fields[i]) } }
        candidates += fields
        for raw in candidates {
            var t = raw.replacingOccurrences(of: #"\{\{c\d+::(.*?)(::[^}]*)?\}\}"#, with: "$1", options: .regularExpression)
            t = stripHTML(t.replacingOccurrences(of: "<br>", with: " "))
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .replacingOccurrences(of: "&amp;", with: "&")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            if !t.isEmpty, !t.hasPrefix("[") || !t.hasSuffix("]") {
                return t.count > 90 ? String(t.prefix(88)) + "…" : t
            }
        }
        return "Untitled note"
    }

    // MARK: - Mastery

    /// Mastery of each note now: suspended if every card is suspended, new if none is studied,
    /// otherwise the mean recall probability of its studied, active cards.
    public func noteMastery(now: Date = Date()) throws -> [Int64: MasteryLevel] {
        let fsrs = scheduler.fsrs
        var acc: [Int64: (studied: Int, sum: Double, active: Int)] = [:]
        try db.query("SELECT note_id, state, stability, last_review, suspended FROM cards", []) { s -> Void in
            let note = s.int(0)
            var e = acc[note] ?? (0, 0, 0)
            if s.int(4) == 0 {
                e.active += 1
                if s.int(1) != 0, let st = s.optDouble(2), let last = s.optDouble(3) {
                    e.studied += 1
                    e.sum += fsrs.retrievability(elapsedDays: max(0, now.timeIntervalSince1970 - last) / 86400, stability: st)
                }
            }
            acc[note] = e
        }
        return acc.mapValues { e in
            if e.active == 0 { return .suspended }
            if e.studied == 0 { return .new }
            return .studied(e.sum / Double(e.studied))
        }
    }

    // MARK: - The links map

    public func knowledgeGraph(_ options: GraphOptions = GraphOptions(), now: Date = Date()) throws -> KnowledgeGraph {
        try ensureLinksTable()
        let (cond, args) = scopeCondition(options.scope)
        let susp = options.includeSuspended ? "" : " AND c.suspended = 0"
        let ids = try db.query("""
            SELECT DISTINCT n.id FROM notes n JOIN cards c ON c.note_id = n.id WHERE \(cond)\(susp) ORDER BY n.id
            """, args) { $0.int(0) }
        var graph = KnowledgeGraph()
        graph.totalNotes = ids.count
        let mastery = try noteMastery(now: now)

        // Keep the notes that relate to something first when the scope is too large to draw.
        var chosen = ids
        if ids.count > options.maxNotes {
            graph.truncated = true
            let linked = Set(try db.query("SELECT from_note FROM note_links UNION SELECT to_note FROM note_links", []) { $0.int(0) })
            chosen = ids.filter { linked.contains($0) } + ids.filter { !linked.contains($0) }
            chosen = Array(chosen.prefix(options.maxNotes)).sorted()
        }
        let chosenSet = Set(chosen)

        let names = try Dictionary(grouping: db.query("SELECT notetype_id, name FROM fields ORDER BY notetype_id, ord", []) {
            ($0.int(0), $0.string(1))
        }, by: \.0).mapValues { $0.map(\.1) }
        let lectureTitles = Dictionary(uniqueKeysWithValues: ((try? db.query("SELECT id, title FROM lectures", []) {
            ($0.int(0), $0.string(1))
        }) ?? []))

        var index: [String: Int] = [:]
        var tagMembers: [String: [Int]] = [:]
        var lectureMembers: [Int64: [Int]] = [:]

        let placeholders = chosen.isEmpty ? "NULL" : chosen.map(String.init).joined(separator: ",")
        let rows = try db.query("SELECT id, notetype_id, fields, tags FROM notes WHERE id IN (\(placeholders)) ORDER BY id", []) {
            ($0.int(0), $0.int(1), $0.string(2), $0.string(3))
        }
        for (id, type, fieldText, tagText) in rows {
            let fields = fieldText.components(separatedBy: "\u{1f}")
            let i = graph.nodes.count
            index["n:\(id)"] = i
            graph.nodes.append(GraphNode(id: "n:\(id)", kind: .note, label: Self.title(fieldNames: names[type] ?? [], fields: fields),
                                         noteID: id, mastery: mastery[id] ?? .new, size: 1))
            let lecture = LectureRef.find(in: fieldText)
            if options.showLectures, let lecture { lectureMembers[lecture.lectureID, default: []].append(i) }
            if options.showTags {
                var seen = Set<String>()
                for raw in tagText.split(separator: " ").map(String.init) where !raw.isEmpty {
                    // Lecture tags repeat the lecture hub.
                    if options.showLectures, lecture != nil, raw.hasPrefix("Lecture::") { continue }
                    var tag = raw
                    if let d = options.tagDepth, d > 0 { tag = raw.components(separatedBy: "::").prefix(d).joined(separator: "::") }
                    if seen.insert(tag).inserted { tagMembers[tag, default: []].append(i) }
                }
            }
        }

        func hubMastery(_ members: [Int]) -> MasteryLevel {
            let rs = members.compactMap { graph.nodes[$0].mastery.recall }
            if rs.isEmpty { return members.allSatisfy { graph.nodes[$0].mastery == .suspended } ? .suspended : .new }
            return .studied(rs.reduce(0, +) / Double(rs.count))
        }

        for (tag, members) in tagMembers.sorted(by: { $0.key < $1.key }) where members.count >= max(1, options.minTagNotes) {
            let h = graph.nodes.count
            let leaf = tag.components(separatedBy: "::").last ?? tag
            graph.nodes.append(GraphNode(id: "t:\(tag)", kind: .tag, label: "#" + leaf, tag: tag,
                                         mastery: hubMastery(members), size: members.count))
            for m in members { graph.edges.append(GraphEdge(from: m, to: h, kind: .tag)) }
        }
        for (lecture, members) in lectureMembers.sorted(by: { $0.key < $1.key }) {
            let h = graph.nodes.count
            graph.nodes.append(GraphNode(id: "l:\(lecture)", kind: .lecture, label: lectureTitles[lecture] ?? "Lecture \(lecture)",
                                         lectureID: lecture, mastery: hubMastery(members), size: members.count))
            for m in members { graph.edges.append(GraphEdge(from: m, to: h, kind: .lecture)) }
        }
        if options.showLinks {
            let links = try db.query("SELECT from_note, to_note FROM note_links", []) { ($0.int(0), $0.int(1)) }
            for (a, b) in links where chosenSet.contains(a) && chosenSet.contains(b) {
                if let ia = index["n:\(a)"], let ib = index["n:\(b)"] { graph.edges.append(GraphEdge(from: ia, to: ib, kind: .link)) }
            }
        }
        return graph
    }
}

// MARK: - Layout

/// A force-directed layout (springs along edges, repulsion between nearby nodes, gentle pull to the centre),
/// the same idea as Obsidian's graph view. Repulsion uses a spatial grid, so large graphs stay fast.
public struct ForceLayout: Sendable {
    public var positions: [SIMD2<Double>]
    var velocities: [SIMD2<Double>]
    let edges: [(Int, Int)]
    let weights: [Double]
    public var linkDistance = 42.0
    public var repulsion = 1600.0
    public var gravity = 0.012
    public var cutoff = 180.0
    public var alpha = 1.0

    public init(graph: KnowledgeGraph, seed: UInt64 = 7) {
        var rng = SplitMix(seed: seed)
        let n = graph.nodes.count
        let radius = 30 * Double(n).squareRoot() + 20
        positions = (0..<n).map { _ in
            let a = rng.unit() * 2 * .pi, r = radius * rng.unit().squareRoot()
            return SIMD2(cos(a) * r, sin(a) * r)
        }
        velocities = Array(repeating: .zero, count: n)
        edges = graph.edges.map { ($0.from, $0.to) }
        weights = graph.nodes.map { 1 + log2(Double(max(1, $0.size))) }
    }

    public var isSettled: Bool { alpha < 0.02 }

    /// One simulation tick.
    public mutating func step() {
        let n = positions.count
        guard n > 0 else { return }
        var force = Array(repeating: SIMD2<Double>.zero, count: n)

        // Repulsion between nodes in neighbouring grid cells.
        var grid: [SIMD2<Int>: [Int]] = [:]
        for i in 0..<n { grid[cell(positions[i]), default: []].append(i) }
        // Each pair (i, j > i) is met once: j sits in exactly one of the nine cells around i.
        for i in 0..<n {
            let c = cell(positions[i])
            for dx in -1...1 { for dy in -1...1 {
                guard let others = grid[c &+ SIMD2(dx, dy)] else { continue }
                for j in others where j > i {
                    var d = positions[i] - positions[j]
                    var dist2 = (d * d).sum()
                    if dist2 < 0.01 { d = SIMD2(0.1 * Double(j - i), 0.1); dist2 = (d * d).sum() }
                    guard dist2 < cutoff * cutoff else { continue }
                    let push = d / dist2.squareRoot() * (repulsion * weights[i] * weights[j] / dist2)
                    force[i] += push
                    force[j] -= push
                }
            } }
        }
        // Springs.
        for (a, b) in edges {
            let d = positions[b] - positions[a]
            let dist = max((d * d).sum().squareRoot(), 0.01)
            let target = linkDistance * (0.6 + 0.4 * (weights[a] + weights[b]) / 2)
            let f = (dist - target) * 0.06
            let pull = d / dist * f
            force[a] += pull
            force[b] -= pull
        }
        for i in 0..<n {
            force[i] -= positions[i] * gravity * weights[i]
            velocities[i] = (velocities[i] + force[i] * alpha) * 0.55
            let speed = (velocities[i] * velocities[i]).sum().squareRoot()
            if speed > 30 { velocities[i] *= 30 / speed }
            positions[i] += velocities[i]
        }
        alpha *= 0.985
    }

    public mutating func run(steps: Int) { for _ in 0..<steps { step() } }

    /// Moves one node (e.g. while dragging it) and wakes the simulation a little.
    public mutating func pin(_ i: Int, at p: SIMD2<Double>) {
        guard positions.indices.contains(i) else { return }
        positions[i] = p
        velocities[i] = .zero
        alpha = max(alpha, 0.2)
    }

    func cell(_ p: SIMD2<Double>) -> SIMD2<Int> { SIMD2(Int((p.x / cutoff).rounded(.down)), Int((p.y / cutoff).rounded(.down))) }
}

struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}
