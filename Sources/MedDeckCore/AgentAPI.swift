import Foundation

/// Tools exposed to AI agents, both over MCP (`meddeck mcp`) and the command line (`meddeck tool <name> '<json>'`).
public struct AgentTool {
    public let name: String
    public let description: String
    public let schema: [String: Any]
    public var schemaJSON: [String: Any] { schema }
}

public final class AgentAPI: @unchecked Sendable {
    let library: Library

    public init(library: Library) { self.library = library }

    static func obj(_ props: [String: [String: Any]], required: [String] = []) -> [String: Any] {
        ["type": "object", "properties": props, "required": required]
    }

    public let tools: [AgentTool] = [
        AgentTool(name: "study_overview",
                  description: "Today's study status: cards due, new cards allowed, workload budget, backlog state, streak and true retention.",
                  schema: obj([:])),
        AgentTool(name: "list_decks", description: "List all decks with due/new counts.", schema: obj([:])),
        AgentTool(name: "list_tags", description: "List tags, optionally only those starting with a prefix (hierarchy uses ::).",
                  schema: obj(["prefix": ["type": "string"]])),
        AgentTool(name: "search_notes",
                  description: "Search notes. Words must all match the note text or tags. Use tag:Name or deck:Name to filter.",
                  schema: obj(["query": ["type": "string"], "limit": ["type": "integer"]], required: ["query"])),
        AgentTool(name: "get_note", description: "Get one note's fields and tags.",
                  schema: obj(["note_id": ["type": "integer"]], required: ["note_id"])),
        AgentTool(name: "add_note",
                  description: "Add a card. type is 'basic' (front/back) or 'cloze' (text with {{c1::...}}). Optional extra, source, tags, deck (A::B).",
                  schema: obj(["type": ["type": "string", "enum": ["basic", "cloze"]], "front": ["type": "string"], "back": ["type": "string"],
                               "text": ["type": "string"], "extra": ["type": "string"], "source": ["type": "string"],
                               "tags": ["type": "array", "items": ["type": "string"]], "deck": ["type": "string"]],
                              required: ["type"])),
        AgentTool(name: "update_note", description: "Change fields (by field name) and/or replace the tags of a note.",
                  schema: obj(["note_id": ["type": "integer"], "fields": ["type": "object"],
                               "tags": ["type": "array", "items": ["type": "string"]]], required: ["note_id"])),
        AgentTool(name: "unlock_cards",
                  description: "Unsuspend premade cards for a tag or deck (lecture sync). With dry_run (default true) it only counts them.",
                  schema: obj(["tag": ["type": "string"], "deck": ["type": "string"], "dry_run": ["type": "boolean"]])),
        AgentTool(name: "leeches", description: "The leech inbox: cards forgotten 8+ times, and slow cards (over 20 s on each of the last 3 reviews), that need rewriting.", schema: obj([:])),
        AgentTool(name: "list_exams",
                  description: "Planned exams with date, format, linked tags/decks, whether exam mode is active, and readiness (predicted recall on exam morning, cards still suspended or unseen).",
                  schema: obj([:])),
        AgentTool(name: "add_exam",
                  description: "Plan an exam. From ramp_days (default 14) before the date, its cards aim for a higher retention and intervals never jump past the exam. format: written, mcq, oral, osce, practical, assignment. date as YYYY-MM-DD. Link cards with tags and/or decks. au_course takes an Aarhus University course name and fills in its tag.",
                  schema: obj(["name": ["type": "string"], "date": ["type": "string"], "format": ["type": "string"],
                               "tags": ["type": "array", "items": ["type": "string"]], "decks": ["type": "array", "items": ["type": "string"]],
                               "au_course": ["type": "string"], "retention": ["type": "number"], "ramp_days": ["type": "integer"]],
                              required: ["date"])),
        AgentTool(name: "au_curriculum", description: "Aarhus University medicine: semesters and courses (bachelor B1-B6, kandidat K1-K6) with suggested tags and decks.",
                  schema: obj([:])),
        AgentTool(name: "missed_questions",
                  description: "Q-bank workflow: give the ids of questions answered wrong. Cards tagged with those ids are unlocked and tagged #missed::<date>. dry_run (default true) only counts.",
                  schema: obj(["ids": ["type": "string"], "dry_run": ["type": "boolean"]], required: ["ids"])),
        AgentTool(name: "update_apkg",
                  description: "Safely update a shared deck (e.g. a new AnKing version) from a local .apkg: changes upstream content and adds new notes/cards, but never touches personal fields, notes the user edited, the user's tags, suspension or review history. dry_run (default true) returns the diff only.",
                  schema: obj(["path": ["type": "string"], "dry_run": ["type": "boolean"], "premade": ["type": "boolean"]], required: ["path"])),
        AgentTool(name: "link_notes",
                  description: "Link two related notes (like an Obsidian [[link]]). The target shows it as a backlink. unlink=true removes the link in either direction.",
                  schema: obj(["from_note": ["type": "integer"], "to_note": ["type": "integer"], "unlink": ["type": "boolean"]],
                              required: ["from_note", "to_note"])),
        AgentTool(name: "note_links",
                  description: "A note's links, backlinks, the lecture slide it came from and other notes from that slide.",
                  schema: obj(["note_id": ["type": "integer"]], required: ["note_id"])),
        AgentTool(name: "links_map",
                  description: "The links map as data: notes, tag and lecture hubs with mastery (recall probability now), and edges (tag, lecture, link). Optional tag or deck scope, tag_depth to group by broader tags, max_notes (default 300).",
                  schema: obj(["tag": ["type": "string"], "deck": ["type": "string"], "tag_depth": ["type": "integer"], "max_notes": ["type": "integer"]])),
        AgentTool(name: "export_markdown",
                  description: "Export notes (optionally one tag or deck) and lectures as Markdown files with YAML front matter into a new folder at path. The folder opens as an Obsidian vault.",
                  schema: obj(["path": ["type": "string"], "tag": ["type": "string"], "deck": ["type": "string"], "include_files": ["type": "boolean"]],
                              required: ["path"])),
        AgentTool(name: "import_apkg",
                  description: "Import an Anki .apkg file from a local path. premade=true imports it suspended (for AnKing-style decks).",
                  schema: obj(["path": ["type": "string"], "premade": ["type": "boolean"]], required: ["path"])),
    ]

    public enum APIError: LocalizedError {
        case unknownTool(String), missing(String), notFound(String)
        public var errorDescription: String? {
            switch self {
            case .unknownTool(let t): return "Unknown tool: \(t)"
            case .missing(let a): return "Missing argument: \(a)"
            case .notFound(let w): return "Not found: \(w)"
            }
        }
    }

    /// Runs a tool and returns a JSON-serialisable result.
    public func call(_ name: String, _ args: [String: Any]) throws -> Any {
        let lib = library
        switch name {
        case "study_overview":
            let c = try lib.counts(scope: .all)
            let w = try lib.workload()
            let week = try lib.trueRetention(since: Date().addingTimeInterval(-7 * 86400))
            return ["due_reviews": c.review, "learning": c.learning, "new_allowed": c.new, "total_cards": c.total,
                    "minutes_needed_today": Int(w.reviewMinutesToday.rounded()), "budget_minutes": w.budgetMinutes,
                    "in_backlog": w.inBacklog, "overdue": w.overdue, "backlog_days_to_clear": w.backlogDaysToClear,
                    "streak_days": try lib.streak(), "true_retention_7d": week.rate as Any,
                    "leeches": try lib.leeches().count,
                    "active_exams": try lib.activeExams().map { ["name": $0.name, "days_left": $0.daysLeft(from: Date())] as [String: Any] }] as [String: Any]
        case "list_decks":
            return try lib.decks().map { d -> [String: Any] in
                let c = try lib.counts(scope: .decks(try lib.deckFamily(d.id)))
                return ["id": d.id, "name": d.name, "due": c.review + c.learning, "new": c.new, "cards": c.total]
            }
        case "list_tags":
            let prefix = args["prefix"] as? String ?? ""
            return try lib.allTags().filter { prefix.isEmpty || $0.hasPrefix(prefix) }.prefix(500).map { $0 }
        case "search_notes":
            guard let q = args["query"] as? String else { throw APIError.missing("query") }
            let notes = try lib.searchNotes(q, limit: (args["limit"] as? Int) ?? 50)
            return try notes.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) }
        case "get_note":
            guard let id = Self.int(args["note_id"]) else { throw APIError.missing("note_id") }
            guard let n = try lib.noteContent(noteID: id) else { throw APIError.notFound("note \(id)") }
            return ["id": id, "type": n.noteType.name,
                    "fields": Dictionary(uniqueKeysWithValues: zip(n.fieldNames, n.fields)), "tags": n.tags] as [String: Any]
        case "add_note":
            let type = args["type"] as? String ?? "basic"
            let tags = args["tags"] as? [String] ?? []
            let deck = try lib.ensureDeck(named: args["deck"] as? String ?? "Default")
            let extra = args["extra"] as? String ?? ""
            let source = args["source"] as? String ?? ""
            let id: Int64
            if type == "cloze" {
                guard let text = args["text"] as? String, !Cloze.numbers(in: text).isEmpty else { throw APIError.missing("text with {{c1::...}}") }
                id = try lib.addNote(noteTypeID: Library.clozeNoteTypeID, fields: [text, extra, source], tags: tags, deckID: deck)
            } else {
                guard let front = args["front"] as? String else { throw APIError.missing("front") }
                id = try lib.addNote(noteTypeID: Library.basicNoteTypeID, fields: [front, args["back"] as? String ?? "", extra, source], tags: tags, deckID: deck)
            }
            return ["note_id": id]
        case "update_note":
            guard let id = Self.int(args["note_id"]) else { throw APIError.missing("note_id") }
            guard var n = try lib.noteContent(noteID: id) else { throw APIError.notFound("note \(id)") }
            for (k, v) in (args["fields"] as? [String: Any]) ?? [:] {
                if let i = n.fieldNames.firstIndex(of: k) { n.fields[i] = "\(v)" }
            }
            try lib.updateNote(noteID: id, fields: n.fields, tags: args["tags"] as? [String])
            return ["ok": true]
        case "unlock_cards":
            let scope: StudyScope
            if let t = args["tag"] as? String { scope = .tag(t) }
            else if let d = args["deck"] as? String, let deck = try lib.decks().first(where: { $0.name == d }) { scope = .decks(try lib.deckFamily(deck.id)) }
            else { throw APIError.missing("tag or deck") }
            let dry = args["dry_run"] as? Bool ?? true
            let n = dry ? try lib.suspendedCount(scope: scope) : try lib.unlock(scope: scope)
            return [dry ? "would_unlock" : "unlocked": n]
        case "link_notes":
            guard let a = Self.int(args["from_note"]), let b = Self.int(args["to_note"]) else { throw APIError.missing("from_note and to_note") }
            for id in [a, b] where try lib.noteContent(noteID: id) == nil { throw APIError.notFound("note \(id)") }
            if args["unlink"] as? Bool == true { try lib.unlinkNotes(from: a, to: b) } else { try lib.linkNotes(from: a, to: b) }
            return ["ok": true]
        case "note_links":
            guard let id = Self.int(args["note_id"]) else { throw APIError.missing("note_id") }
            guard let note = try lib.noteContent(noteID: id) else { throw APIError.notFound("note \(id)") }
            let brief: (Int64) -> [String: Any] = { ["id": $0, "title": lib.noteTitle($0)] }
            var out: [String: Any] = ["links": try lib.outgoingLinks(of: id).map(brief), "backlinks": try lib.backlinks(of: id).map(brief),
                                      "same_slide": try lib.lectureSiblings(of: id).map(brief)]
            if let ref = LectureRef.find(in: note.fields.joined(separator: " ")) {
                out["lecture"] = ["lecture_id": ref.lectureID, "slide": ref.page + 1, "url": ref.url.absoluteString]
            }
            return out
        case "links_map":
            var opts = GraphOptions()
            opts.scope = try Self.scope(args, lib) ?? .all
            opts.tagDepth = Self.int(args["tag_depth"]).map(Int.init)
            opts.maxNotes = Self.int(args["max_notes"]).map(Int.init) ?? 300
            let g = try lib.knowledgeGraph(opts)
            let nodes: [[String: Any]] = g.nodes.enumerated().map { i, n in
                var d: [String: Any] = ["index": i, "kind": "\(n.kind)", "label": n.label, "size": n.size]
                if let id = n.noteID { d["note_id"] = id }
                if let t = n.tag { d["tag"] = t }
                if let l = n.lectureID { d["lecture_id"] = l }
                switch n.mastery {
                case .new: d["mastery"] = "new"
                case .suspended: d["mastery"] = "suspended"
                case .studied(let r): d["mastery"] = (r * 1000).rounded() / 1000
                }
                return d
            }
            return ["nodes": nodes, "edges": g.edges.map { ["from": $0.from, "to": $0.to, "kind": "\($0.kind)"] },
                    "truncated": g.truncated, "total_notes": g.totalNotes] as [String: Any]
        case "export_markdown":
            guard let path = args["path"] as? String else { throw APIError.missing("path") }
            let folder = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
            let r = try MarkdownExport(library: lib, scope: try Self.scope(args, lib) ?? .all,
                                       includeFiles: args["include_files"] as? Bool ?? true).export(to: folder)
            return ["notes": r.notes, "lectures": r.lectures, "files": r.media, "folder": folder.path] as [String: Any]
        case "leeches":
            return try lib.leeches().map { ["card_id": $0.id, "note_id": $0.noteID, "lapses": $0.lapses, "preview": $0.preview, "slow_seconds": $0.slowSeconds as Any] as [String: Any] }
        case "list_exams":
            let now = Date()
            return try lib.exams().map { e -> [String: Any] in
                let r = try lib.examReadiness(e)
                return ["id": e.id, "name": e.name, "date": Self.day.string(from: e.date), "format": e.format.rawValue,
                        "tags": e.tags, "deck_ids": e.deckIDs, "retention": e.retention, "ramp_days": e.rampDays,
                        "days_left": e.daysLeft(from: now), "exam_mode_active": e.isActive(at: now),
                        "cards": r.totalCards, "suspended": r.suspendedCards, "unseen": r.unseenCards, "studied": r.studiedCards,
                        "predicted_recall_studied": r.predictedRecallStudied as Any, "predicted_recall_all": r.predictedRecallAll as Any]
            }
        case "add_exam":
            guard let ds = args["date"] as? String, let date = Self.day.date(from: ds) else { throw APIError.missing("date (YYYY-MM-DD)") }
            var tags = args["tags"] as? [String] ?? []
            var name = args["name"] as? String ?? ""
            if let c = args["au_course"] as? String {
                guard let course = AUCurriculum.courses.first(where: { $0.name.localizedCaseInsensitiveCompare(c) == .orderedSame })
                        ?? AUCurriculum.courses.first(where: { $0.name.localizedCaseInsensitiveContains(c) }) else { throw APIError.notFound("AU course \(c)") }
                tags.append(course.tag)
                if name.isEmpty { name = course.name }
            }
            var deckIDs: [Int64] = []
            for d in args["decks"] as? [String] ?? [] {
                guard let deck = try lib.decks().first(where: { $0.name == d }) else { throw APIError.notFound("deck \(d)") }
                deckIDs.append(deck.id)
            }
            let format = ExamFormat(rawValue: args["format"] as? String ?? "") ?? .written
            let exam = Exam(name: name.isEmpty ? "Exam" : name, date: date, format: format, tags: tags, deckIDs: deckIDs,
                            retention: (args["retention"] as? NSNumber)?.doubleValue, rampDays: (args["ramp_days"] as? Int) ?? 14)
            return ["exam_id": try lib.saveExam(exam)]
        case "au_curriculum":
            return AUCurriculum.semesters.map { s -> [String: Any] in
                ["semester": s.id, "title": s.title,
                 "courses": s.courses.map { ["name": $0.name, "ects": $0.ects, "tag": $0.tag, "deck": $0.deckName] as [String: Any] }]
            }
        case "missed_questions":
            guard let ids = args["ids"] as? String ?? (args["ids"] as? [Any])?.map({ "\($0)" }).joined(separator: " ") else { throw APIError.missing("ids") }
            let r = try lib.markMissedQuestions(ids, apply: !(args["dry_run"] as? Bool ?? true))
            return ["matched_ids": r.matchedIDs, "unmatched_ids": r.unmatchedIDs, "notes": r.notes, "cards": r.cards,
                    "suspended_cards_unlocked": r.unlocked, "tag": r.tag]
        case "update_apkg":
            guard let path = args["path"] as? String else { throw APIError.missing("path") }
            let dry = args["dry_run"] as? Bool ?? true
            let r = try ApkgImporter(library: lib).updatePackage(at: URL(fileURLWithPath: (path as NSString).expandingTildeInPath),
                                                                 apply: !dry, premade: args["premade"] as? Bool ?? true)
            return ["applied": r.applied, "new_notes": r.newNotes, "updated_notes": r.updatedNotes, "unchanged_notes": r.unchangedNotes,
                    "kept_your_edits": r.keptLocalEdits, "new_cards": r.newCards, "protected_fields": r.protectedFields,
                    "sample_changes": r.samples.prefix(10).map { ["note_id": $0.noteID, "field": $0.field, "before": $0.before, "after": $0.after] as [String: Any] }]
        case "import_apkg":
            guard let path = args["path"] as? String else { throw APIError.missing("path") }
            let r = try ApkgImporter(library: lib).importPackage(at: URL(fileURLWithPath: (path as NSString).expandingTildeInPath),
                                                                  premade: args["premade"] as? Bool ?? false)
            return ["notes": r.notes, "cards": r.cards, "decks": r.decks, "media": r.media]
        default:
            throw APIError.unknownTool(name)
        }
    }

    static let day: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    /// A tag or deck scope from tool arguments, or nil for everything.
    static func scope(_ args: [String: Any], _ lib: Library) throws -> StudyScope? {
        if let t = args["tag"] as? String, !t.isEmpty { return .tag(t) }
        if let d = args["deck"] as? String, !d.isEmpty {
            guard let deck = try lib.decks().first(where: { $0.name == d }) else { throw APIError.notFound("deck \(d)") }
            return .decks(try lib.deckFamily(deck.id))
        }
        return nil
    }

    static func int(_ v: Any?) -> Int64? {
        if let i = v as? Int { return Int64(i) }
        if let i = v as? Int64 { return i }
        if let d = v as? Double { return Int64(d) }
        if let s = v as? String { return Int64(s) }
        return nil
    }

    // MARK: - MCP over stdio (JSON-RPC 2.0, one message per line)

    public func handleMCP(_ line: String) -> String? {
        guard let data = line.data(using: .utf8),
              let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let method = msg["method"] as? String else { return nil }
        let id = msg["id"]
        if id == nil { return nil } // notification
        var result: Any = [String: Any]()
        var error: [String: Any]?
        switch method {
        case "initialize":
            result = ["protocolVersion": (msg["params"] as? [String: Any])?["protocolVersion"] as? String ?? "2025-06-18",
                      "capabilities": ["tools": [String: Any]()],
                      "serverInfo": ["name": "meddeck", "version": "0.2.0"],
                      "instructions": "MedDeck is a spaced-repetition app for medical students. Use study_overview first. Never unlock cards or edit notes the user did not ask for."]
        case "ping":
            result = [String: Any]()
        case "tools/list":
            result = ["tools": tools.map { ["name": $0.name, "description": $0.description, "inputSchema": $0.schema] }]
        case "tools/call":
            let params = msg["params"] as? [String: Any] ?? [:]
            let name = params["name"] as? String ?? ""
            do {
                let out = try call(name, params["arguments"] as? [String: Any] ?? [:])
                result = ["content": [["type": "text", "text": Self.json(out)]]]
            } catch {
                result = ["content": [["type": "text", "text": error.localizedDescription]], "isError": true]
            }
        default:
            error = ["code": -32601, "message": "Method not found: \(method)"]
        }
        var resp: [String: Any] = ["jsonrpc": "2.0", "id": id!]
        if let error { resp["error"] = error } else { resp["result"] = result }
        return Self.json(resp)
    }

    public func runMCPServer() {
        while let line = readLine(strippingNewline: true) {
            if let out = handleMCP(line) {
                FileHandle.standardOutput.write(Data((out + "\n").utf8))
            }
        }
    }

    public static func json(_ v: Any) -> String {
        guard JSONSerialization.isValidJSONObject(v) || v is String || v is NSNumber,
              let d = try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes]) else {
            return "\(v)"
        }
        return String(decoding: d, as: UTF8.self)
    }
}
