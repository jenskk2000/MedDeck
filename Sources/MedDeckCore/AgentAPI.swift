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
        AgentTool(name: "leeches", description: "Cards forgotten 8+ times that need rewriting (the leech inbox).", schema: obj([:])),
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
                    "leeches": try lib.leeches().count] as [String: Any]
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
        case "leeches":
            return try lib.leeches().map { ["card_id": $0.id, "note_id": $0.noteID, "lapses": $0.lapses, "preview": $0.preview] as [String: Any] }
        case "import_apkg":
            guard let path = args["path"] as? String else { throw APIError.missing("path") }
            let r = try ApkgImporter(library: lib).importPackage(at: URL(fileURLWithPath: (path as NSString).expandingTildeInPath),
                                                                  premade: args["premade"] as? Bool ?? false)
            return ["notes": r.notes, "cards": r.cards, "decks": r.decks, "media": r.media]
        default:
            throw APIError.unknownTool(name)
        }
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
                      "serverInfo": ["name": "meddeck", "version": "0.1.0"],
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
