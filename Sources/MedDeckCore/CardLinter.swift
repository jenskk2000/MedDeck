import Foundation

/// Gentle warnings based on the minimum information principle (never blocks saving).
public enum CardLinter {
    public static func warnings(front: String, back: String, cloze: Bool, library: Library? = nil) -> [String] {
        var out: [String] = []
        let frontText = stripHTML(front).trimmingCharacters(in: .whitespacesAndNewlines)
        let backText = stripHTML(back).trimmingCharacters(in: .whitespacesAndNewlines)
        if cloze {
            let numbers = Cloze.numbers(in: front)
            if numbers.isEmpty { out.append("Add at least one cloze, e.g. {{c1::aldosterone}}.") }
            let regex = try! NSRegularExpression(pattern: #"\{\{c(\d+)::([^}]*)\}\}"#)
            let ns = front as NSString
            var perNumber: [String: Int] = [:]
            for m in regex.matches(in: front, range: NSRange(location: 0, length: ns.length)) {
                let num = ns.substring(with: m.range(at: 1))
                perNumber[num, default: 0] += 1
                let content = ns.substring(with: m.range(at: 2))
                let items = content.components(separatedBy: CharacterSet(charactersIn: ",;\n")).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                if items.count > 3 { out.append("A cloze hides a list of \(items.count) items. Split it into one cloze per item.") }
                if content.split(separator: " ").count > 15 { out.append("A cloze hides more than 15 words. Hide the key term only.") }
            }
            if perNumber.values.contains(where: { $0 > 2 }) {
                out.append("Several clozes share one number. Give them separate numbers unless they only make sense together.")
            }
        } else {
            if frontText.isEmpty { out.append("The question is empty.") }
            if backText.split(separator: " ").count > 15 { out.append("The answer is longer than 15 words. One fact per card is easier to remember.") }
            let lower = frontText.lowercased()
            if lower.hasPrefix("list") || lower.contains("name all") || lower.range(of: #"name \d"#, options: .regularExpression) != nil {
                out.append("List questions are hard to remember. Make one card per item, plus a mnemonic card.")
            }
            if frontText.split(separator: " ").count <= 2 && !frontText.isEmpty {
                out.append("The question is very short. Add context (organ system or lecture) so it has only one right answer.")
            }
        }
        if let library, frontText.count > 12 {
            let probe = String(frontText.prefix(40))
            if let dup = try? library.searchNotes(probe, limit: 1).first {
                out.append("A similar card already exists (note \(dup.id))" + (dup.suspendedCards > 0 ? ", and it's locked. Consider unlocking it instead." : "."))
            }
        }
        return out
    }
}
