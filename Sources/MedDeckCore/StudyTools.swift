import Foundation

/// Workload budget and backlog detection (med-student tips #2 and #3).
public struct Workload: Sendable, Equatable {
    /// Average seconds spent per answer (measured; 10 s until there is history).
    public var secondsPerCard: Double
    /// Reviews due today (including overdue).
    public var dueToday: Int
    /// Reviews overdue from before today.
    public var overdue: Int
    /// Typical reviews per day (average of the last 14 study days, at least 20).
    public var normalDailyLoad: Int
    /// Minutes the due reviews will take today.
    public var reviewMinutesToday: Double
    /// Minutes per day the user wants to spend.
    public var budgetMinutes: Int
    /// New cards that still fit today's budget.
    public var newCardsFittingBudget: Int
    /// Overdue reviews exceed two normal days of work.
    public var inBacklog: Bool
    /// Days to clear the backlog at budget + 50 %.
    public var backlogDaysToClear: Int
}

public struct LeechCard: Identifiable, Sendable {
    public let id: Int64
    public let noteID: Int64
    public let lapses: Int
    public let preview: String
    /// Average seconds over the last three reviews when the card is in the inbox for being slow.
    public var slowSeconds: Double? = nil
}

public struct MissedQuestionsResult: Sendable, Equatable {
    /// Question ids that matched at least one card's tag.
    public var matchedIDs: [String] = []
    public var unmatchedIDs: [String] = []
    public var notes = 0
    public var cards = 0
    /// Cards that were suspended and are now unlocked.
    public var unlocked = 0
    /// The tag added to the matched notes, e.g. "#missed::2026-12-16".
    public var tag = ""
}

extension Library {
    public static let leechThreshold = 8
    /// Rough number of answers a new card costs on its first day (learning steps).
    static let answersPerNewCard = 3.0

    public func workload(now: Date = Date()) throws -> Workload {
        let sched = scheduler
        let dayStart = sched.dayStart(for: now)
        let dayEnd = dayStart.addingTimeInterval(86400)
        let measured = try db.query("SELECT AVG(MIN(duration, 60)) FROM revlog WHERE duration > 0 AND time >= ?",
                                    [now.addingTimeInterval(-30 * 86400).timeIntervalSince1970]) { $0.optDouble(0) }.first ?? nil
        let spc = measured ?? 10
        let dueToday = Int(try db.scalarInt("SELECT COUNT(*) FROM cards WHERE suspended=0 AND state IN (1,2,3) AND due < ?", [dayEnd.timeIntervalSince1970]))
        let overdue = Int(try db.scalarInt("SELECT COUNT(*) FROM cards WHERE suspended=0 AND state = 2 AND due < ?", [dayStart.timeIntervalSince1970]))
        let recent = try dailyActivity(since: dayStart.addingTimeInterval(-14 * 86400)).filter { $0.day < dayStart }
        let normal = max(20, recent.isEmpty ? 0 : recent.map(\.reviews).reduce(0, +) / recent.count)
        let reviewMinutes = Double(dueToday) * spc / 60
        let budget = sched.settings.minutesPerDay
        let spare = max(0, Double(budget) * 60 - Double(dueToday) * spc)
        let fitting = Int(spare / (spc * Self.answersPerNewCard))
        let inBacklog = overdue > 2 * normal
        let perDayCapacity = max(1, Double(budget) * 1.5 * 60 / spc)
        let clearDays = inBacklog ? Int((Double(overdue) / max(1, perDayCapacity - Double(normal) * 0.5)).rounded(.up)) : 0
        return Workload(secondsPerCard: spc, dueToday: dueToday, overdue: overdue, normalDailyLoad: normal,
                        reviewMinutesToday: reviewMinutes, budgetMinutes: budget, newCardsFittingBudget: fitting,
                        inBacklog: inBacklog, backlogDaysToClear: clearDays)
    }

    // MARK: Unlock by tag / lecture (tip #1)

    public func suspendedCount(scope: StudyScope) throws -> Int {
        let (cond, args) = scopeCondition(scope)
        return Int(try db.scalarInt("SELECT COUNT(*) FROM cards c JOIN notes n ON n.id = c.note_id WHERE c.suspended=1 AND \(cond)", args))
    }

    /// Unsuspends every card in scope. Returns how many were unlocked.
    @discardableResult
    public func unlock(scope: StudyScope) throws -> Int {
        try snapshot(reason: "unlock")
        let (cond, args) = scopeCondition(scope)
        try db.run("UPDATE cards SET suspended=0 WHERE suspended=1 AND id IN (SELECT c.id FROM cards c JOIN notes n ON n.id = c.note_id WHERE \(cond))", args)
        return db.changes
    }

    public func suspendAll(scope: StudyScope) throws {
        let (cond, args) = scopeCondition(scope)
        try db.run("UPDATE cards SET suspended=1 WHERE id IN (SELECT c.id FROM cards c JOIN notes n ON n.id = c.note_id WHERE \(cond))", args)
    }

    // MARK: Leech inbox (tip #4)

    /// Cards forgotten many times, plus cards that took over 20 seconds on each of the last three reviews.
    public func leeches() throws -> [LeechCard] {
        let lapsing = try lapseLeeches()
        let ids = Set(lapsing.map(\.id))
        return lapsing + (try slowCards()).filter { !ids.contains($0.id) }
    }

    public static let slowCardSeconds: Double = 20

    /// "Slow card" flag: more than 20 s on each of the last three reviews usually means the card asks too much.
    public func slowCards() throws -> [LeechCard] {
        try db.query("""
            SELECT c.id, c.note_id, c.lapses, n.fields, s.avg FROM cards c JOIN notes n ON n.id = c.note_id JOIN (
                SELECT card_id, AVG(duration) AS avg FROM (
                    SELECT card_id, duration, ROW_NUMBER() OVER (PARTITION BY card_id ORDER BY time DESC) AS rn FROM revlog)
                WHERE rn <= 3 GROUP BY card_id HAVING COUNT(*) = 3 AND MIN(duration) > ?) s ON s.card_id = c.id
            WHERE c.suspended=0 AND c.leech_ok=0 ORDER BY s.avg DESC
            """, [Self.slowCardSeconds]) { s in
            let text = stripHTML(s.string(3).replacingOccurrences(of: "\u{1f}", with: " · "))
            return LeechCard(id: s.int(0), noteID: s.int(1), lapses: Int(s.int(2)), preview: String(text.prefix(160)), slowSeconds: s.double(4))
        }
    }

    /// Q-bank workflow: paste the ids of questions you got wrong (UWorld, AMBOSS, ...). Cards whose tags end in one
    /// of those ids (as AnKing's "#AK_Step1_v12::#UWorld::Step::12345") are unlocked and tagged "#missed::<date>".
    public func markMissedQuestions(_ input: String, apply: Bool = true, now: Date = Date()) throws -> MissedQuestionsResult {
        let ids = input.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        var result = MissedQuestionsResult(tag: "#missed::" + f.string(from: now))
        guard !ids.isEmpty else { return result }
        let wanted = Set(ids)
        var tagsByID: [String: [String]] = [:]
        for tag in try allTags() {
            if let last = tag.components(separatedBy: "::").last, wanted.contains(last) { tagsByID[last, default: []].append(tag) }
        }
        result.matchedIDs = ids.filter { tagsByID[$0] != nil }
        result.unmatchedIDs = ids.filter { tagsByID[$0] == nil }
        let tags = tagsByID.values.flatMap { $0 }
        guard !tags.isEmpty else { return result }
        let cond = tags.map { _ in "instr(n.tags, ?) > 0" }.joined(separator: " OR ")
        let args: [Any?] = tags.map { " \($0) " }
        let noteIDs = try db.query("SELECT n.id FROM notes n WHERE \(cond)", args) { $0.int(0) }
        result.notes = noteIDs.count
        guard !noteIDs.isEmpty else { return result }
        let list = noteIDs.map(String.init).joined(separator: ",")
        result.cards = Int(try db.scalarInt("SELECT COUNT(*) FROM cards WHERE note_id IN (\(list))"))
        result.unlocked = Int(try db.scalarInt("SELECT COUNT(*) FROM cards WHERE suspended=1 AND note_id IN (\(list))"))
        guard apply else { return result }
        try snapshot(reason: "missed-questions")
        try db.transaction {
            try db.run("UPDATE cards SET suspended=0 WHERE note_id IN (\(list))")
            for id in noteIDs {
                let current = try db.query("SELECT tags FROM notes WHERE id=?", [id]) { $0.string(0) }.first ?? " "
                if !current.contains(" \(result.tag) ") {
                    try db.run("UPDATE notes SET tags=? WHERE id=?", [current + result.tag + " ", id])
                }
            }
        }
        return result
    }

    func lapseLeeches() throws -> [LeechCard] {
        try db.query("""
            SELECT c.id, c.note_id, c.lapses, n.fields FROM cards c JOIN notes n ON n.id = c.note_id
            WHERE c.suspended=0 AND c.leech_ok=0 AND c.lapses >= ? ORDER BY c.lapses DESC
            """, [Self.leechThreshold]) { s in
            let text = stripHTML(s.string(3).replacingOccurrences(of: "\u{1f}", with: " · "))
            return LeechCard(id: s.int(0), noteID: s.int(1), lapses: Int(s.int(2)), preview: String(text.prefix(160)))
        }
    }

    /// "Keep, I understand it now": removes a card from the leech inbox.
    public func keepLeech(cardID: Int64) throws {
        try db.run("UPDATE cards SET leech_ok=1 WHERE id=?", [cardID])
    }

    // MARK: Snapshot before bulk changes (tip #14)

    public var snapshotsDirectory: URL { directory.appendingPathComponent("snapshots", isDirectory: true) }

    public func snapshot(reason: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: snapshotsDirectory, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd_HHmmss"
        let url = snapshotsDirectory.appendingPathComponent("library-\(f.string(from: Date()))-\(reason).sqlite")
        try? fm.removeItem(at: url)
        try db.run("VACUUM INTO ?", [url.path])
        // Keep 30 days of snapshots.
        let cutoff = Date().addingTimeInterval(-30 * 86400)
        for file in (try? fm.contentsOfDirectory(at: snapshotsDirectory, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
            if let d = try? file.resourceValues(forKeys: [.creationDateKey]).creationDate, d < cutoff { try? fm.removeItem(at: file) }
        }
    }

    // MARK: Search (browser + AI agents)

    public struct NoteSummary: Identifiable, Sendable, Codable {
        public let id: Int64
        public let noteType: String
        public let fields: [String: String]
        public let tags: [String]
        public let cardCount: Int
        public let suspendedCards: Int
    }

    /// Searches note text and tags (case-insensitive, all words must match). `tag:` and `deck:` prefixes filter.
    public func searchNotes(_ query: String, limit: Int = 100) throws -> [NoteSummary] {
        var conds: [String] = []
        var args: [Any?] = []
        for word in query.split(separator: " ").map(String.init) where !word.isEmpty {
            if word.hasPrefix("tag:") {
                let t = String(word.dropFirst(4))
                conds.append("(instr(n.tags, ?) > 0 OR instr(n.tags, ?) > 0)")
                args += [" \(t) ", " \(t)::"]
            } else if word.hasPrefix("deck:") {
                conds.append("n.id IN (SELECT c.note_id FROM cards c JOIN decks d ON d.id = c.deck_id WHERE d.name LIKE ?)")
                args.append(String(word.dropFirst(5)).replacingOccurrences(of: "*", with: "%") + "%")
            } else {
                conds.append("(n.fields LIKE ? OR n.tags LIKE ?)")
                args += ["%\(word)%", "%\(word)%"]
            }
        }
        let whereSQL = conds.isEmpty ? "1=1" : conds.joined(separator: " AND ")
        let ids = try db.query("SELECT n.id FROM notes n WHERE \(whereSQL) ORDER BY n.mtime DESC LIMIT ?", args + [limit]) { $0.int(0) }
        return try ids.compactMap { id in
            guard let note = try noteContent(noteID: id) else { return nil }
            var dict: [String: String] = [:]
            for (i, name) in note.fieldNames.enumerated() where i < note.fields.count { dict[name] = note.fields[i] }
            let total = Int(try db.scalarInt("SELECT COUNT(*) FROM cards WHERE note_id=?", [id]))
            let susp = Int(try db.scalarInt("SELECT COUNT(*) FROM cards WHERE note_id=? AND suspended=1", [id]))
            return NoteSummary(id: id, noteType: note.noteType.name, fields: dict, tags: note.tags, cardCount: total, suspendedCards: susp)
        }
    }
}
