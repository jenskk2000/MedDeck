import Foundation

// MARK: - Cloze

public enum Cloze {
    /// Innermost cloze: {{cN::text}} or {{cN::text::hint}}, where text contains no other cloze opener.
    static let regex = try! NSRegularExpression(
        pattern: #"\{\{c(\d+)::((?:(?!\{\{c\d+::)[\s\S])*?)(?:::((?:(?!\{\{c\d+::)[\s\S])*?))?\}\}"#)

    public static func numbers(in text: String) -> [Int] {
        var found = Set<Int>()
        var s = text
        // Repeatedly strip innermost clozes so nested ones are counted too.
        while true {
            let ns = s as NSString
            let matches = regex.matches(in: s, range: NSRange(location: 0, length: ns.length))
            if matches.isEmpty { break }
            for m in matches { if let n = Int(ns.substring(with: m.range(at: 1))) { found.insert(n) } }
            s = regex.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: ns.length), withTemplate: "$2")
        }
        return found.sorted()
    }

    /// Renders cloze deletions for card number `n` (1-based).
    public static func render(_ text: String, number n: Int, answer: Bool) -> String {
        var s = text
        while true {
            let ns = s as NSString
            let matches = regex.matches(in: s, range: NSRange(location: 0, length: ns.length))
            if matches.isEmpty { break }
            let out = NSMutableString(string: s)
            for m in matches.reversed() {
                let num = Int(ns.substring(with: m.range(at: 1))) ?? 0
                let content = ns.substring(with: m.range(at: 2))
                let hint = m.range(at: 3).location != NSNotFound ? ns.substring(with: m.range(at: 3)) : nil
                let replacement: String
                if num == n {
                    replacement = answer
                        ? "<span class=\"cloze\" data-ordinal=\"\(n)\">\(content)</span>"
                        : "<span class=\"cloze\" data-ordinal=\"\(n)\">[\(hint ?? "...")]</span>"
                } else {
                    replacement = "<span class=\"cloze-inactive\" data-ordinal=\"\(num)\">\(content)</span>"
                }
                out.replaceCharacters(in: m.range, with: replacement)
            }
            s = out as String
        }
        return s
    }
}

// MARK: - Image occlusion

public struct OcclusionMask: Codable, Hashable, Sendable, Identifiable {
    public var id = UUID()
    /// Position and size as fractions (0...1) of the image.
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double
    /// Masks with the same group are revealed together on one card (0-based card ordinal).
    public var group: Int
    public var label: String

    public init(x: Double, y: Double, w: Double, h: Double, group: Int, label: String = "") {
        self.x = x; self.y = y; self.w = w; self.h = h; self.group = group; self.label = label
    }
}

public enum OcclusionRenderer {
    public static func render(image: String, masks: [OcclusionMask], header: String, extra: String, group: Int, answer: Bool) -> String {
        var html = header.isEmpty ? "" : "<div class=\"io-header\">\(header)</div>"
        html += "<div class=\"io-wrap\"><img src=\"\(escapeAttr(image))\">"
        for m in masks {
            let isTarget = m.group == group
            if answer && isTarget {
                html += box(m, cls: "io-mask io-revealed", text: m.label)
            } else {
                html += box(m, cls: isTarget ? "io-mask io-target" : "io-mask io-other", text: isTarget ? "?" : "")
            }
        }
        html += "</div>"
        if answer && !extra.isEmpty { html += "<hr id=answer><div class=\"extra\">\(extra)</div>" }
        return html
    }

    static func box(_ m: OcclusionMask, cls: String, text: String) -> String {
        String(format: "<div class=\"%@\" style=\"left:%.4f%%;top:%.4f%%;width:%.4f%%;height:%.4f%%\"><span>%@</span></div>",
               cls, m.x * 100, m.y * 100, m.w * 100, m.h * 100, text)
    }

    static func escapeAttr(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}

// MARK: - Anki-style template rendering

public struct TemplateRenderer {
    public var fields: [String: String]
    public var clozeNumber: Int
    public var isCloze: Bool

    public init(fields: [String: String], clozeNumber: Int = 1, isCloze: Bool = false) {
        self.fields = fields
        self.clozeNumber = clozeNumber
        self.isCloze = isCloze
    }

    static let tagRegex = try! NSRegularExpression(pattern: #"\{\{([#^/]?)\s*([^}]*?)\s*\}\}"#)

    public func render(_ template: String, answer: Bool, frontSide: String = "") -> String {
        var ctx = fields
        ctx["FrontSide"] = frontSide
        return renderSection(template, ctx: ctx, answer: answer)
    }

    func isNonEmpty(_ s: String?) -> Bool {
        guard let s else { return false }
        return !stripHTML(s).replacingOccurrences(of: "&nbsp;", with: "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func renderSection(_ template: String, ctx: [String: String], answer: Bool) -> String {
        let ns = template as NSString
        var out = ""
        var pos = 0
        while pos < ns.length {
            guard let m = Self.tagRegex.firstMatch(in: template, range: NSRange(location: pos, length: ns.length - pos)) else {
                out += ns.substring(from: pos)
                break
            }
            out += ns.substring(with: NSRange(location: pos, length: m.range.location - pos))
            let kind = ns.substring(with: m.range(at: 1))
            let name = ns.substring(with: m.range(at: 2))
            pos = m.range.location + m.range.length
            switch kind {
            case "#", "^":
                // Find the matching close tag, respecting nesting of the same name.
                var depth = 1
                var search = pos
                var innerEnd = ns.length
                var afterClose = ns.length
                while depth > 0, let n = Self.tagRegex.firstMatch(in: template, range: NSRange(location: search, length: ns.length - search)) {
                    let k = ns.substring(with: n.range(at: 1))
                    let nm = ns.substring(with: n.range(at: 2))
                    if (k == "#" || k == "^") && nm == name { depth += 1 }
                    if k == "/" && nm == name {
                        depth -= 1
                        if depth == 0 { innerEnd = n.range.location; afterClose = n.range.location + n.range.length }
                    }
                    search = n.range.location + n.range.length
                }
                let inner = ns.substring(with: NSRange(location: pos, length: innerEnd - pos))
                let fieldName = name.components(separatedBy: ":").last ?? name
                let value = ctx[fieldName]
                var nonEmpty = isNonEmpty(value)
                if isCloze, name.hasPrefix("cloze:") || fieldName.isEmpty { nonEmpty = nonEmpty && true }
                if (kind == "#" && nonEmpty) || (kind == "^" && !nonEmpty) {
                    out += renderSection(inner, ctx: ctx, answer: answer)
                }
                pos = afterClose
            case "/":
                break
            default:
                out += renderField(name, ctx: ctx, answer: answer)
            }
        }
        return out
    }

    func renderField(_ spec: String, ctx: [String: String], answer: Bool) -> String {
        var parts = spec.components(separatedBy: ":")
        let fieldName = parts.removeLast().trimmingCharacters(in: .whitespaces)
        var value = ctx[fieldName] ?? ""
        // Filters apply right-to-left, like Anki.
        for filter in parts.reversed().map({ $0.trimmingCharacters(in: .whitespaces) }) {
            switch filter {
            case "cloze":
                value = Cloze.render(value, number: clozeNumber, answer: answer)
            case "cloze-only":
                value = Cloze.render(value, number: clozeNumber, answer: answer)
            case "text":
                value = stripHTML(value)
            case "hint":
                if isNonEmpty(value) {
                    value = """
                    <a class="hint" href="#" onclick="this.style.display='none';this.nextElementSibling.style.display='block';return false;">Show \(fieldName)</a><div class="hint" style="display:none">\(value)</div>
                    """
                }
            case "type", "tts", "type-cloze":
                value = ""
            default:
                break // kana, furigana, kanji and unknown filters pass through
            }
        }
        return value
    }
}

public func stripHTML(_ s: String) -> String {
    s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
}

/// Converts Anki's [sound:file] tags to audio players.
func convertSoundTags(_ html: String) -> String {
    html.replacingOccurrences(of: #"\[sound:([^\]]+)\]"#, with: "<audio controls src=\"$1\"></audio>", options: .regularExpression)
}

// MARK: - Card rendering

public struct RenderedCard: Sendable {
    public let question: String
    public let answer: String
}

extension Library {
    public func render(_ card: StudyCard, nightMode: Bool = false) throws -> RenderedCard {
        guard let note = try noteContent(noteID: card.noteID) else { return RenderedCard(question: "", answer: "") }
        var dict: [String: String] = [:]
        for (i, name) in note.fieldNames.enumerated() where i < note.fields.count { dict[name] = note.fields[i] }
        dict["Tags"] = note.tags.joined(separator: " ")
        let deckName = try db.query("SELECT name FROM decks WHERE id=?", [card.deckID]) { $0.string(0) }.first ?? ""
        dict["Deck"] = deckName
        dict["Subdeck"] = deckName.components(separatedBy: "::").last ?? deckName

        let q: String
        let a: String
        switch note.noteType.kind {
        case .imageOcclusion:
            let masks = (try? JSONDecoder().decode([OcclusionMask].self, from: Data((dict["Masks"] ?? "[]").utf8))) ?? []
            q = OcclusionRenderer.render(image: dict["Image"] ?? "", masks: masks, header: dict["Header"] ?? "", extra: "", group: card.ord, answer: false)
            a = OcclusionRenderer.render(image: dict["Image"] ?? "", masks: masks, header: dict["Header"] ?? "", extra: (dict["Extra"] ?? "") + sourceLine(dict["Source"]), group: card.ord, answer: true)
        case .cloze, .normal:
            let isCloze = note.noteType.kind == .cloze
            let templateOrd = isCloze ? 0 : card.ord
            let tmpl = try db.query("SELECT qfmt, afmt FROM templates WHERE notetype_id=? AND ord=?", [note.noteType.id, templateOrd]) {
                ($0.string(0), $0.string(1))
            }.first ?? ("", "")
            let r = TemplateRenderer(fields: dict, clozeNumber: card.ord + 1, isCloze: isCloze)
            q = r.render(tmpl.0, answer: false)
            a = r.render(tmpl.1, answer: true, frontSide: q)
        }
        return RenderedCard(question: wrapHTML(convertSoundTags(q), css: note.noteType.css, nightMode: nightMode),
                            answer: wrapHTML(convertSoundTags(a), css: note.noteType.css, nightMode: nightMode))
    }

    func sourceLine(_ source: String?) -> String {
        guard let source, !source.isEmpty else { return "" }
        return "<div class=\"source\">\(source)</div>"
    }

    public func wrapHTML(_ body: String, css: String, nightMode: Bool) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>\(BuiltInTemplates.baseCSS)</style>
        <style>\(css)</style>
        </head><body class="card\(nightMode ? " nightMode night_mode" : "")"><div id="qa">\(body)</div></body></html>
        """
    }
}
