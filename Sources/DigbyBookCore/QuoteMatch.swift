import Foundation

/// A quote broken into the parts that must be found, in order.
struct QuotePattern {
    enum Kind: UInt8 { case word, part, bracket, gap }   // `part` is a word with bracketed letters, like “[t]he”; `gap` is an ellipsis
    struct Item { var kind: Kind, word = QuoteWord(), text = "", first = false, before = "", after = "", inside = 0, insertOnly = false }
    var items: [Item] = [], display = ""
    var gaps: Int { items.filter { $0.kind == .gap }.count }
    var count: Int { items.filter { $0.kind == .word }.count }
    /// Words as a person counts them: hyphenated ones once, words in brackets too.
    var length: Int { items.reduce(0) { $0 + ($1.kind == .word ? ($1.word.isWord && $1.word.flags & QuoteWord.hyphen == 0 ? 1 : 0) : $1.kind == .part ? 1 : $1.inside) } }

    init(_ raw: String) {
        let s = QuoteDraft.clean(raw).replacingOccurrences(of: "\u{1}", with: "\n")
        display = Self.plain(s)
        let ns = s as NSString, rx = Rx.get("\\[\\s*(?:…|(?:\\.\\s?){3,4})\\s*\\]|\\(\\s*(?:…|(?:\\.\\s?){3,4})\\s*\\)|…|(?:\\.[ \\u00A0]?){3,4}(?!\\d)|([\\p{L}'’]*)\\[([\\p{L}'’]{1,8})\\]([\\p{L}'’]*)|\\[[^\\[\\]]*\\]")
        var at = 0, first = true
        func words(_ a: Int, _ b: Int) { guard b > a else { return }
            let sc = QuoteScanner(full: true, book: false); sc.loose(ns.substring(with: NSRange(location: a, length: b - a))); let st = sc.finish().main
            for (k, w) in st.words.enumerated() { let z = k + 1 < st.words.count ? st.words[k + 1].start : st.plain.count
                items.append(Item(kind: .word, word: w, text: st.text(k == 0 ? 0 : w.start, z).replacing("\\s+", " ").trimmed, first: first)); first = false } }
        for m in rx.matches(in: s, range: NSRange(location: 0, length: ns.length)) { let t = ns.substring(with: m.range); func g(_ i: Int) -> String { m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i)) }
            let a = m.range.location, prev = a > 0 ? ns.substring(with: NSRange(location: a - 1, length: 1)) : " "
            if t.hasPrefix("["), t.matches("^\\[[0-9,\\s–-]+\\]$"), !prev.matches("\\s") { words(at, a); at = NSMaxRange(m.range); continue }   // a footnote number
            words(at, a); at = NSMaxRange(m.range)
            if t.contains("…") || t.matches("\\.\\s?\\.\\s?\\.") { items.append(Item(kind: .gap, text: "…")); first = true; continue }
            if !g(2).isEmpty, !(g(1) + g(3)).isEmpty { items.append(Item(kind: .part, text: t, first: first, before: Self.fold(g(1)), after: Self.fold(g(3)))); first = false; continue }
            let inner = String(t.dropFirst().dropLast()); items.append(Item(kind: .bracket, text: t, inside: inner.wordCount, insertOnly: inner.matches("(?i)^\\s*(sic|emphasis|italics|my emphasis|original emphasis)\\b.{0,20}$"))); first = true }
        words(at, ns.length)
    }
    static func fold(_ s: String) -> String { s.replacingOccurrences(of: "’", with: "'").precomposedStringWithCompatibilityMapping.lowercased() }
    static func plain(_ s: String) -> String { let sc = QuoteScanner(full: true, book: false); sc.loose(s); let st = sc.finish().main; return st.text(0, st.plain.count).replacing("\\s+", " ").trimmed }
}

/// Lines a quote up with a stretch of a book, word by word, at the lowest cost. Anything that isn't typography costs something.
struct QuoteAlign {
    enum Step { case pair(Int, Int), draft(Int), book(Int), draftJoin(Int, Int, Int), bookJoin(Int, Int, Int), skipFoot(Int), skipHeading(Int, Int), skipDraftFoot(Int), allow(Int, Int, Int) }
    static let edit: Int32 = 100, run: Int32 = 15, wrongCase: Int32 = 60, never: Int32 = 1 << 28

    /// One side as plain numbers: `ids` compare words, `cases` compare them as printed. `joins[i]` holds the words made by dropping hyphens from piece i on.
    struct Side { var ids: [UInt32], cases: [UInt32] = [], flags: [UInt8], caps: [Bool] = [], joins: [Int: [(Int, UInt32)]] = [:] }

    static func run(_ p: [QuotePattern.Item], _ q: Side, _ b: Side, part: (Int, Int) -> Bool, trace: Bool) -> (cost: Int32, steps: [Step]) {
        let m = p.count, n = b.ids.count, w = n + 1; guard m > 0, n > 0 else { return (never, []) }
        var D = [Int32](repeating: never, count: (m + 1) * w), G = [Int32](repeating: never, count: trace ? (m + 1) * w : 2 * w), M = [UInt8](repeating: 0, count: trace ? (m + 1) * w : 0), GM = M
        // Where each heading ends, so a quote can step over it.
        var from = [Int](repeating: -1, count: w)
        var j = 0; while j < n { if b.flags[j] & QuoteWord.heading != 0 { let s = j; j += 1; while j < n, b.flags[j] & QuoteWord.heading != 0, b.flags[j] & QuoteWord.headingStart == 0 { j += 1 }; from[j] = s } else { j += 1 } }
        let cased = !b.cases.isEmpty
        // Joined-up words, by where they end.
        var qEnd = [[(Int, UInt32)]](repeating: [], count: m + 1), bEnd = [[(Int, UInt32)]](repeating: [], count: w), qAny = false, bAny = [Bool](repeating: false, count: w)
        for (s, l) in q.joins { for (k, x) in l where s + k <= m { qEnd[s + k].append((k, x)); qAny = true } }; for (s, l) in b.joins { for (k, x) in l where s + k <= n { bEnd[s + k].append((k, x)); bAny[s + k] = true } }
        D.withUnsafeMutableBufferPointer { D in G.withUnsafeMutableBufferPointer { G in b.ids.withUnsafeBufferPointer { bi in b.flags.withUnsafeBufferPointer { bf in
            for j in 0...n { D[j] = 0 }
            for i in 0..<m { let r = i * w, c = r + w, g = trace ? c : ((i + 1) & 1) * w, x = p[i]
                var j = 0; while j <= n { G[g + j] = never; j += 1 }
                let joins = qAny ? qEnd[i + 1] : []; j = -1
                while j < n { j += 1
                    var best = never, mv: UInt8 = 0
                    @inline(__always) func take(_ v: Int32, _ k: UInt8) { if v < best { best = v; mv = k } }
                    if x.kind == .gap || x.kind == .bracket {
                        take(D[r + j], 12)
                        if !x.insertOnly, j > 0, bi[j - 1] != 0 { take(D[c + j - 1] + (x.kind == .gap ? 0 : 2), 13) }
                    } else {
                        if j > 0, bi[j - 1] != 0 {
                            var s = edit
                            if x.kind == .part { if part(i, j - 1) { s = 0 } }
                            else if q.ids[i] == bi[j - 1] { s = 0; if cased, q.cases[i] != b.cases[j - 1] { s = x.first || q.caps[i] || b.caps[j - 1] || bf[j - 1] & QuoteWord.heading != 0 ? 1 : wrongCase } }
                            take(D[r + j - 1] + s, 1)
                            // The book has extra words here.
                            if i + 1 < m { let o = D[c + j - 1] + edit, e = G[g + j - 1] + run; if o <= e { G[g + j] = o; if trace { GM[c + j] = 1 } } else { G[g + j] = e; if trace { GM[c + j] = 2 } }; take(G[g + j], 3) }
                            if bf[j - 1] & QuoteWord.foot != 0 { take(D[c + j - 1] + 1, 4) } }
                        if from[j] >= 0 { take(D[c + from[j]] + 1, 5) }
                        take(D[r + j] + (x.word.flags & QuoteWord.foot != 0 ? 1 : edit + 1), 2)   // a wrong word beats an extra one, so the book's word is shown
                        if !joins.isEmpty, j > 0 { for (k, x) in joins where x == bi[j - 1] { take(D[(i + 1 - k) * w + j - 1] + 1, UInt8(20 + k)) } }
                        if bAny[j] { for (k, y) in bEnd[j] where y == q.ids[i] { take(D[r + j - k] + 1, UInt8(30 + k)) } } }
                    D[c + j] = best; if trace { M[c + j] = mv } } } } } } }
        var end = 0; for j in 0...n where D[m * w + j] < D[m * w + end] { end = j }
        let cost = D[m * w + end]; guard trace, cost < never else { return (cost, []) }
        var steps: [Step] = [], i = m; j = end; var inG = false
        while i > 0 { let k = i * w + j
            if inG { steps.append(.book(j - 1)); if GM[k] == 1 { inG = false }; j -= 1; continue }
            switch M[k] {
            case 1: steps.append(.pair(i - 1, j - 1)); i -= 1; j -= 1
            case 2: steps.append(p[i - 1].word.flags & QuoteWord.foot != 0 ? .skipDraftFoot(i - 1) : .draft(i - 1)); i -= 1
            case 3: inG = true
            case 4: steps.append(.skipFoot(j - 1)); j -= 1
            case 5: steps.append(.skipHeading(from[j], j)); j = from[j]
            case 12, 13: let z = j; while M[i * w + j] == 13 { j -= 1 }; steps.append(.allow(i - 1, j, z)); i -= 1
            case 22...24: let c = Int(M[k]) - 20; steps.append(.draftJoin(i - c, c, j - 1)); i -= c; j -= 1
            case 32...34: let c = Int(M[k]) - 30; steps.append(.bookJoin(i - 1, j - c, c)); i -= 1; j -= c
            default: return (never, []) } }
        return (cost, steps.reversed())
    }
}
