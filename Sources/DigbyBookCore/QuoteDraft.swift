import Foundation

/// A quote found in a draft, before it is checked.
struct DraftQuote {
    var variants: [String]              // possible readings, when it isn't clear where the quote ends
    var usual = 0                       // the likeliest reading
    var before = "", after = ""         // the words around it, which may name a book or page
    var block = false, note: String? = nil
}

/// Finds the quotes in a draft: “curly”, "straight", ‘single’, «guillemets», and block quotes.
enum QuoteDraft {
    static func quotes(_ draft: String) -> [DraftQuote] {
        var t = draft.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\u{2029}", with: "\n\n").replacingOccurrences(of: "\u{2028}", with: "\n")
        if t.hasPrefix("---\n"), let z = t.range(of: "\n---\n") { t = String(t[z.upperBound...]) }
        // Paragraphs. A run of > lines is one block quote; code is not prose.
        var paras: [(String, Bool)] = [], cur: [String] = [], quoted = false, fence = false
        func end() { let s = cur.joined(separator: "\n"); if !s.trimmed.isEmpty { paras.append((clean(s), quoted)) }; cur = [] }
        for l in t.components(separatedBy: "\n") {
            let s = l.trimmingCharacters(in: .whitespaces)
            if s.hasPrefix("```") || s.hasPrefix("~~~") { end(); fence.toggle(); continue }; if fence { continue }
            if s.hasPrefix(">") { if !quoted { end(); quoted = true }; let u = s.replacing("^(>\\s*)+", ""); cur.append(u.isEmpty ? "\u{1}" : u); continue }
            if quoted { end(); quoted = false }
            if s.isEmpty { end(); continue }
            cur.append(s.replacing("^(#{1,6}|[-+*]|\\d{1,3}[.)])\\s+", "")) }
        end()
        var out: [DraftQuote] = [], i = 0
        while i < paras.count { let (p, isBlock) = paras[i]; let near = i > 0 ? String(paras[i - 1].0.suffix(200)) : ""
            if isBlock { out += block(p, before: near, after: i + 1 < paras.count ? String(paras[i + 1].0.prefix(160)) : ""); i += 1; continue }
            // A quote over several paragraphs opens each one again and closes only at the end.
            var s = p; while let q = unclosed(s), i + 1 < paras.count, !paras[i + 1].1, let f = paras[i + 1].0.first, f == q || (q == "\"" && f == "“") { i += 1; s += "\n" + String(paras[i].0.dropFirst()) }
            out += inline(s); i += 1 }
        return out
    }

    /// Links keep their words; pictures, comments and tags go. Raised numbers stay, for the word reader to judge.
    static func clean(_ s: String) -> String {
        guard s.contains(where: { "[<!".contains($0) }) else { return s }
        return s.replacing("<!--.*?-->", " ", .dotMatchesLineSeparators).replacing("!\\[[^\\]]*\\]\\([^)]*\\)", "").replacing("(?<!!)\\[([^\\[\\]]*)\\]\\((?:[^()\\s]|\\([^()]*\\))*(?:\\s+\"[^\"]*\")?\\)", "$1")
            .replacing("\\[\\^[^\\]]*\\]", "").replacing("<(?!/?su[pb]>)/?[A-Za-z][^>]*>", "") }

    private static func block(_ p: String, before: String, after: String) -> [DraftQuote] {
        var lines = p.components(separatedBy: "\n"), credit = ""
        if lines.count > 1, let l = lines.last, l.matches("^(?:[*_]*)(?:—|–|--?|―)\\s*\\S"), l.wordCount <= 25 { credit = l; lines.removeLast() }
        let s = lines.joined(separator: "\n").replacingOccurrences(of: "\u{1}", with: "\n").trimmed; guard !s.isEmpty else { return [] }
        // A block that is only a quote in quote marks, with its source after it.
        if let f = s.first, "“\"«".contains(f) { let q = inline(s); if q.count == 1, q[0].after.wordCount <= 20, q[0].before.trimmed.isEmpty { var x = q[0]; x.after += " " + credit + " " + after; x.before = before; x.block = true; return [x] } }
        var v = [s]; if let g = s.groups("(?s)^(.*\\S)\\s*(\\([^()]{0,100}\\b(?:pp?\\.|pages?)\\s*\\d[^()]*\\))\\s*$").first { v.append(g[1]); credit = g[2] + " " + credit }
        return [DraftQuote(variants: v, before: before, after: credit + " " + after, block: true)]
    }

    private static let open: Set<Character> = ["“", "„", "«"]
    private static func opens(_ c: [Character], _ i: Int) -> Bool { let b = i > 0 ? c[i - 1] : " ", a = i + 1 < c.count ? c[i + 1] : " "; return !a.isWhitespace && (b.isWhitespace || "([{—–-/“‘*_\u{1}".contains(b)) }
    private static func closes(_ c: [Character], _ i: Int) -> Bool { let b = i > 0 ? c[i - 1] : " "; return !b.isWhitespace }

    /// The kind of quote mark left open at the end of a paragraph, if any.
    private static func unclosed(_ s: String) -> Character? { let c = Array(s); var o: Character? = nil
        for i in c.indices { switch c[i] {
            case "“", "„": o = "“"
            case "”": o = nil
            case "\"": if o == "\"" { if closes(c, i) { o = nil } } else if o == nil, opens(c, i) { o = "\"" }
            default: break } }
        return o }

    private static func inline(_ s: String) -> [DraftQuote] {
        let c = Array(s); var out: [DraftQuote] = [], i = 0
        func text(_ a: Int, _ b: Int) -> String { a < b ? String(c[a..<b]) : "" }
        func add(_ a: Int, _ ends: [Int], _ usual: Int, _ note: String? = nil) { let z = ends[usual]
            out.append(DraftQuote(variants: ends.map { text(a, $0) }, usual: usual, before: text(max(0, a - 201), max(0, a - 1)), after: text(min(c.count, z + 1), min(c.count, z + 161)), note: note)) }
        while i < c.count {
            if open.contains(c[i]) || (c[i] == "\"" && opens(c, i)) {
                let o = c[i], a = i + 1; var depth = 1, j = a, firstInner = -1, end = -1
                while j < c.count { let x = c[j]
                    if o == "\"" { if x == "\"" || x == "”", closes(c, j) { end = j; break } }
                    else if x == o { depth += 1; if firstInner < 0 { firstInner = j } }
                    else if x == (o == "«" ? "»" : "”") || (o == "„" && x == "“") || (x == "\"" && closes(c, j) && !opens(c, j)) { depth -= 1; if depth == 0 { end = j; break } }
                    j += 1 }
                if end < 0, firstInner > 0 { add(a, [firstInner], 0, "This quote has no closing quote mark, so Digby stopped at the next opening one."); i = firstInner; continue }
                if end < 0 { add(a, [c.count], 0, "This quote has no closing quote mark, so Digby read to the end of the paragraph."); break }
                add(a, [end], 0); i = end + 1; continue }
            if c[i] == "‘" || c[i] == "'", opens(c, i), i + 1 < c.count, c[i + 1].isLetter || c[i + 1].isNumber || "[…".contains(c[i + 1]) {
                // British style. An apostrophe can look like the closing mark, so keep every possible end.
                var ends: [Int] = [], j = i + 1; let shut: Character = c[i] == "‘" ? "’" : "'"
                while j < c.count, j - i < 6000 { if c[j] == c[i], j > i + 1, opens(c, j), !closes(c, j) || c[i] == "‘" { break }
                    if c[j] == shut, closes(c, j), j + 1 == c.count || !(c[j + 1].isLetter || c[j + 1].isNumber) { ends.append(j) }; j += 1 }
                ends = ends.filter { e in let t = text(i + 1, e); return t.filter({ $0 == "“" }).count == t.filter({ $0 == "”" }).count && t.filter({ $0 == "\"" }).count % 2 == 0 }
                let slang = ["tis", "twas", "em", "til", "cause", "n", "round", "bout"].contains(text(i + 1, min(c.count, i + 8)).lowercased().prefix { $0.isLetter }) || (c[i + 1].isNumber && ends.first.map { text(i + 1, $0).wordCount > 3 } ?? true && c[min(c.count - 1, i + 3)] == "s")
                if !ends.isEmpty, !slang { let u = ends.firstIndex { c[$0 - 1] != "s" } ?? 0; ends = Array(ends.prefix(8)); let k = min(u, ends.count - 1); add(i + 1, ends, k); i = ends[k] + 1; continue } }
            i += 1 }
        return out
    }
}
