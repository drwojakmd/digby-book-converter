import Foundation

/// Turns Markdown into plain words for comparing: no emphasis, links, page marks or footnote marks.
///
/// What counts as a word decides what Quote Check can miss, so the rules lean one way: anything that could change the
/// meaning stays (numbers with their decimal points, %, $, minus signs, ranges, fractions), and only typography goes.
/// The same code reads books and drafts. In quick mode it keeps a 32-bit fingerprint per word, to search a whole
/// library fast; in full mode it keeps the words themselves, which is what a verdict is always based on.
struct QuoteWord {
    static let heading: UInt8 = 1, foot: UInt8 = 2, hyphen: UInt8 = 4, headingStart: UInt8 = 8, lineHyphen: UInt8 = 16
    var norm = "", cased = ""            // lower case, and as printed
    var start = 0, end = 0               // where it sits in `plain`
    var flags: UInt8 = 0, page: String? = nil, machine = false
    var isWord: Bool { norm.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) } }
}

/// One stream of words. `ids` and `flags` are always filled; `words` and `plain` only in full mode. An id of 0 is a wall no quote crosses.
struct QuoteStream { var ids: [UInt32] = [], flags: [UInt8] = [], words: [QuoteWord] = [], plain: [UInt8] = []
    func text(_ a: Int, _ b: Int) -> String { a < b ? String(decoding: plain[a..<b], as: UTF8.self) : "" } }

final class QuoteScanner {
    let full: Bool, book: Bool
    var main = QuoteStream(), aside = QuoteStream()
    var page: String?, machine = false, sawPage = false
    var front: [String: String] = [:]
    private var out = QuoteStream(), toAside = false, mode: UInt8 = 0, headingFresh = false, forceMachine = false
    private var w: [UInt8] = [], ascii = true, wordStart = 0, dotted = false, digits = true
    private var glue = false, lastLong = false, footStart = false, spaced = true

    /// `book` is true for library files, where `[17]` is always a footnote mark.
    init(full: Bool, book: Bool, page: String? = nil, machine: Bool = false) { self.full = full; self.book = book; self.page = page; self.machine = machine; w.reserveCapacity(64) }

    // MARK: Lines

    /// Reads a whole chapter file. Body text goes to `main`; footnotes, captions, tables and words in pictures go to `aside`, so a quote can run past them.
    func chapter(_ d: Data) { d.withUnsafeBytes { raw in let p = raw.bindMemory(to: UInt8.self); var i = 0; let n = p.count
        func line(_ s: Int) -> Int { var e = s; while e < n, p[e] != 10 { e += 1 }; return e }
        func starts(_ s: Int, _ e: Int, _ t: StaticString) -> Bool { e - s >= t.utf8CodeUnitCount && memcmp(p.baseAddress! + s, t.utf8Start, t.utf8CodeUnitCount) == 0 }
        if starts(0, n, "---\n") { i = 4
            while i < n { let e = line(i); if starts(i, e, "---"), e - i == 3 { i = e + 1; break }
                let l = String(decoding: UnsafeBufferPointer(rebasing: p[i..<e]), as: UTF8.self); if let c = l.firstIndex(of: ":") { var v = String(l[l.index(after: c)...]).trimmed
                    if v.count > 1, v.hasPrefix("\""), v.hasSuffix("\"") { v = String(v.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\") }
                    front[String(l[..<c])] = v }
                i = e + 1 } }
        var fence = false, side = false   // `side`: still inside a multi-line aside
        while i < n { let e = line(i); var s = i; i = e + 1
            while s < e, p[s] == 32 || p[s] == 9 { s += 1 }
            if s == e { side = false; brk(); continue }
            if starts(s, e, "```") || starts(s, e, "~~~") { fence.toggle(); continue }
            if fence { put(p, s, e, aside: false); continue }
            switch p[s] {
            case 35: var h = s; while h < e, p[h] == 35 { h += 1 }                       // # heading
                if h - s <= 6, h < e, p[h] == 32 { headingFresh = true; mode = QuoteWord.heading; put(p, h + 1, e, aside: false); mode = 0; continue }
            case 62: s += 1; while s < e, p[s] == 32 || p[s] == 62 { s += 1 }             // > block quote
                if starts(s, e, "**Text in picture (machine-read):**") { side = true; forceMachine = true; wall(); put(p, s + 35, e, aside: true); wall(); forceMachine = false; continue }
            case 124: side = true; if (s..<e).allSatisfy({ p[$0] == 124 || p[$0] == 45 || p[$0] == 58 || p[$0] == 32 }) { continue }; wall(); put(p, s, e, aside: true); wall(); continue    // | table
            case 91 where starts(s, e, "[^"):                                             // [^1]: footnote
                var c = s; while c < e, p[c] != 93 { c += 1 }
                if c + 1 < e, p[c + 1] == 58 { side = true; wall(); put(p, c + 2, e, aside: true); continue }
            case 67 where starts(s, e, "Caption: "): side = true; wall(); put(p, s + 9, e, aside: true); continue
            case 45, 42, 95: if e - s >= 3, (s..<e).allSatisfy({ p[$0] == p[s] || p[$0] == 32 }) { continue }   // --- rule
                if s + 1 < e, p[s] != 95, p[s + 1] == 32 { s += 2 }                        // - list item
            case 48...57: var c = s; while c < e, c - s < 4, p[c] >= 48, p[c] <= 57 { c += 1 }   // 1. numbered item
                if c + 1 < e, p[c] == 46 || p[c] == 41, p[c + 1] == 32 { s = c + 2 }
            default: break }
            put(p, s, e, aside: side) }
        wall() } }

    /// Reads loose text (a draft's quote, a search, a line of marks) into `main`.
    func loose(_ s: String) { var t = s; t.withUTF8 { put($0, 0, $0.count, aside: false) } }

    private func put(_ p: UnsafeBufferPointer<UInt8>, _ s: Int, _ e: Int, aside a: Bool) {
        if a != toAside { swap(a) }
        inline(p, s, e); flush(); lineEnd() }
    private func swap(_ a: Bool) { if toAside { aside = out } else { main = out }; out = QuoteStream(); if a { out = aside; aside = QuoteStream() } else { out = main; main = QuoteStream() }; toAside = a }
    private func wall() { if !toAside { swap(true) }; if out.ids.last != 0 { out.ids.append(0); out.flags.append(0); if full { out.words.append(QuoteWord()); out.plain.append(10) } }; swap(false) }
    func finish() -> (main: QuoteStream, aside: QuoteStream) { if toAside { swap(false) }; return (out, aside) }
    private func lineEnd() { glue = false; lastLong = false; space() }
    /// A blank line ends the paragraph, for showing whole sentences. Matching ignores it.
    private func brk() { guard full else { return }; if out.plain.last == 32 { out.plain[out.plain.count - 1] = 10 }; if toAside { if main.plain.last == 32 { main.plain[main.plain.count - 1] = 10 } } }

    // MARK: Words

    private func space() { if full, let l = out.plain.last, l != 32, l != 10 { out.plain.append(32) }; spaced = true }
    private func show(_ p: UnsafeBufferPointer<UInt8>, _ a: Int, _ b: Int) { if full { for k in a..<b { out.plain.append(p[k]) } }; spaced = false }

    private func begin(foot: Bool) { ascii = true; dotted = false; digits = true; wordStart = out.plain.count; footStart = foot }

    private func flush(_ extra: UInt8 = 0) {
        guard !w.isEmpty else { return }
        defer { w.removeAll(keepingCapacity: true) }
        while w.last == 39 { w.removeLast() }; if w.isEmpty { return }
        var f = mode | extra; if headingFresh, mode != 0 { f |= QuoteWord.headingStart; headingFresh = false }
        emit(w, f, wordStart, out.plain.count); lastLong = !digits && w.count > 3; glue = false
    }
    private func emit(_ b: [UInt8], _ f: UInt8, _ a: Int, _ z: Int) {
        if ascii {
            out.ids.append(Self.id(b)); out.flags.append(f)
            if full { let c = String(decoding: b, as: UTF8.self); out.words.append(QuoteWord(norm: c.lowercased(), cased: c, start: a, end: z, flags: f, page: page, machine: machine || forceMachine)) }
        } else {
            let c = String(decoding: b, as: UTF8.self).precomposedStringWithCompatibilityMapping.replacingOccurrences(of: "œ", with: "oe").replacingOccurrences(of: "æ", with: "ae").replacingOccurrences(of: "Œ", with: "OE").replacingOccurrences(of: "Æ", with: "AE"), n = c.lowercased()
            out.ids.append(Self.id(Array(n.folding(options: .diacriticInsensitive, locale: nil).utf8))); out.flags.append(f)
            if full { out.words.append(QuoteWord(norm: n, cased: c, start: a, end: z, flags: f, page: page, machine: machine || forceMachine)) } }
    }
    /// The fingerprint ignores case and accents, so it can only ever suggest a match, never confirm one.
    static func id(_ b: [UInt8]) -> UInt32 { var h: UInt64 = 0xcbf29ce484222325; for x in b { h = (h ^ UInt64(x >= 65 && x <= 90 ? x + 32 : x)) &* 0x100000001b3 }; h ^= h >> 29; h = h &* 0xbf58476d1ce4e5b9; let r = UInt32(truncatingIfNeeded: h >> 32); return r == 0 ? 1 : r }

    private func symbol(_ s: String, _ p: UnsafeBufferPointer<UInt8>, _ a: Int, _ b: Int) { flush(); let z = out.plain.count; show(p, a, b); let u = Array(s.utf8), k = ascii; ascii = true
        var f = mode; if headingFresh, mode != 0 { f |= QuoteWord.headingStart; headingFresh = false }; emit(u, f, z, out.plain.count); ascii = k; glue = false; lastLong = false }
    private func add(_ p: UnsafeBufferPointer<UInt8>, _ a: Int, _ b: Int, digit: Bool) {
        if w.isEmpty { begin(foot: glue && lastLong && digit) }
        if !digit { digits = false }; if b - a > 1 { ascii = false }
        for k in a..<b { w.append(p[k]) }; show(p, a, b) }

    @inline(__always) private static func alnum(_ b: UInt8) -> Bool { (b >= 97 && b <= 122) || (b >= 65 && b <= 90) || (b >= 48 && b <= 57) || b >= 0xC3 && b != 0xE2 }
    @inline(__always) private static func letter(_ b: UInt8) -> Bool { (b >= 97 && b <= 122) || (b >= 65 && b <= 90) }
    @inline(__always) private static func digit(_ b: UInt8) -> Bool { b >= 48 && b <= 57 }

    private func inline(_ p: UnsafeBufferPointer<UInt8>, _ s: Int, _ e: Int) {
        var i = s, literal = false
        @inline(__always) func at(_ k: Int) -> UInt8 { k >= s && k < e ? p[k] : 0 }
        func find(_ t: [UInt8], _ from: Int, _ within: Int = 4000) -> Int? { var k = from; let z = min(e, from + within) - t.count; while k <= z { if p[k] == t[0], (1..<t.count).allSatisfy({ p[k + $0] == t[$0] }) { return k }; k += 1 }; return nil }
        /// The next thing a reader would see, past spaces and page marks.
        func seen(_ from: Int) -> UInt8 { var k = from; while k < e { if p[k] == 32 || p[k] == 10 { k += 1; continue }; if p[k] == 60, at(k + 1) == 33, let z = find([45, 45, 62], k) { k = z + 3; continue }; return p[k] }; return 0 }
        func punct(_ a: Int, _ b: Int) { let after = !w.isEmpty || glue; flush(); show(p, a, b); glue = after; i = b }
        /// A raised number: a power after a number or unit, otherwise a footnote mark.
        func raised(_ d: String) { let num = d.allSatisfy(\.isNumber) && !d.isEmpty
            guard num, d.count <= 2 else { return }
            if !w.isEmpty, digits { flush(); power(d) }
            else if !w.isEmpty, d == "2" || d == "3", let l = String(bytes: w, encoding: .utf8), ["m", "cm", "mm", "km", "ft", "in", "s", "μm", "µm"].contains(l) { flush(); power(d) } }
        func power(_ d: String) { let z = out.plain.count; if full { out.plain += Array("^\(d)".utf8) }; let k = ascii; ascii = true; emit(Array("^\(d)".utf8), mode, z, out.plain.count); ascii = k }

        while i < e { let b = p[i]
            if Self.letter(b) || Self.digit(b) { add(p, i, i + 1, digit: Self.digit(b)); i += 1
                if footStart, !Self.digit(at(i)) { // digits stuck to the end of a sentence: a footnote number the converter couldn't place
                    footStart = false; let n = at(i); if digits, w.count <= 3, n == 0 || n == 32 || n == 10 || n == 93 || n == 41 { flush(QuoteWord.foot); lastLong = true } }
                continue }
            let wasLiteral = literal; literal = false
            switch b {
            case 32, 9, 10, 13: flush(); glue = false; if at(i - 1) != 32 || !spaced { space() }; i += 1
            case 92: if i + 1 < e, p[i + 1] < 128, !Self.alnum(p[i + 1]), p[i + 1] > 32 { literal = true; i += 1 } else { punct(i, i + 1) }
            case 39: apostrophe(1)
            case 46: // .
                let n = at(i + 1), last = w.last ?? 0
                if !w.isEmpty, Self.digit(last), Self.digit(n) { w.append(46); show(p, i, i + 1); i += 1 }
                else if !w.isEmpty, w.count == 1 || dotted, Self.letter(last), Self.letter(n), !Self.alnum(at(i + 2)), at(i + 2) != 39 { dotted = true; show(p, i, i + 1); i += 1 }
                else if w.isEmpty, Self.digit(n), !glue, !Self.alnum(at(i - 1)), at(i - 1) != 46 { begin(foot: false); w.append(46); show(p, i, i + 1); i += 1 }
                else { punct(i, i + 1) }
            case 44: // , inside a number
                if !w.isEmpty, digits, Self.digit(at(i + 1)), Self.digit(at(i + 2)), Self.digit(at(i + 3)), !Self.digit(at(i + 4)) { show(p, i, i + 1); i += 1 } else { punct(i, i + 1) }
            case 45: if at(i + 1) == 45 { punct(i, i + 2) } else { hyphen(1, minus: true) }
            case 42, 96: // * `
                if wasLiteral { punct(i, i + 1) } else if b == 42, Self.digit(at(i - 1)), Self.digit(at(i + 1)) { symbol("×", p, i, i + 1); i += 1 } else { i += 1 }
            case 95: if !w.isEmpty, Self.alnum(at(i + 1)) { punct(i, i + 1) } else { i += 1 }
            case 61: if at(i + 1) == 61 { i += 2 } else { symbol("=", p, i, i + 1); i += 1 }
            case 126: if at(i + 1) == 126 { i += 2 } else { symbol("~", p, i, i + 1); i += 1 }
            case 35: if Self.digit(at(i + 1)) { symbol("#", p, i, i + 1); i += 1 } else { punct(i, i + 1) }
            case 36, 37, 43, 62, 64, 47: symbol(String(UnicodeScalar(b)), p, i, i + 1); i += 1
            case 38: if let z = find([59], i, 9), z > i + 1 { let t = String(decoding: UnsafeBufferPointer(rebasing: p[i...z]), as: UTF8.self), r = Entities.decode(t)
                    if r != t { i = z + 1; if r == "&" { symbol("&", p, z, z) ; if full { out.plain.append(38); out.words[out.words.count - 1].end += 1 } } else { var v = r; v.withUTF8 { inline($0, 0, $0.count) } }; continue } }
                symbol("&", p, i, i + 1); i += 1
            case 33: if at(i + 1) == 91, !wasLiteral, let m = find([93, 40], i), let z = find([41], m) { flush(); i = z + 1 } else { punct(i, i + 1) }
            case 91: // [
                if at(i + 1) == 94, let z = find([93], i, 80) { flush(); i = z + 1; continue }
                if let z = find([93], i, 40), z > i + 1, at(z + 1) != 40, (i + 1..<z).allSatisfy({ Self.digit(p[$0]) || p[$0] == 44 || p[$0] == 32 || p[$0] == 45 || p[$0] == 0xE2 || p[$0] == 0x80 || p[$0] == 0x93 }), book || !w.isEmpty || glue { flush(); i = z + 1; continue }
                if !w.isEmpty, Self.letter(at(i + 1)) { show(p, i, i + 1); i += 1 } else { let g = glue; if link(i) == nil { show(p, i, i + 1) }; flush(); glue = g; i += 1 }
            case 93: // ]
                if let z = url(i) { i = z; continue }
                if !w.isEmpty, Self.letter(at(i + 1)) { show(p, i, i + 1); i += 1 } else { punct(i, i + 1) }
            case 60: // <
                if at(i + 1) == 33, let z = find([45, 45, 62], i) { mark(String(decoding: UnsafeBufferPointer(rebasing: p[i..<z]), as: UTF8.self)); i = z + 3; continue }
                if !wasLiteral, Self.letter(at(i + 1)) || at(i + 1) == 47, let z = find([62], i, 400) {
                    let t = String(decoding: UnsafeBufferPointer(rebasing: p[i + 1..<z]), as: UTF8.self).lowercased()
                    if t == "sup", let c = find([60, 47, 115, 117, 112, 62], z, 60) { let d = String(decoding: UnsafeBufferPointer(rebasing: p[z + 1..<c]), as: UTF8.self)
                        if d.allSatisfy({ $0.isNumber || ",–- ".contains($0) }) { raised(d); i = c + 6; continue } }
                    if t.hasPrefix("br") || t.hasPrefix("p") || t.hasPrefix("/p") || t.hasPrefix("div") || t.hasPrefix("/div") || t.hasPrefix("li") { flush(); space() }
                    i = z + 1; continue }
                symbol("<", p, i, i + 1); i += 1
            case 124: flush(); glue = false; space(); i += 1
            case 0..<128: punct(i, i + 1)
            default: scalar() } }

        func link(_ k: Int) -> Int? { var z = k + 1; while z < e, z < k + 2000 { if p[z] == 93 { return url(z) }; z += 1 }; return nil }
        /// The end of `](address)`, or nil if what follows the bracket is ordinary text.
        func url(_ k: Int) -> Int? { guard at(k + 1) == 40 else { return nil }; var z = k + 2, d = 1, title = false, sign = false
            while z < e { let c = p[z]; if c == 34 { title.toggle() } else if !title { if c == 40 { d += 1 } else if c == 41 { d -= 1; if d == 0 { return sign ? z + 1 : nil } } else if c == 32, at(z + 1) != 34 { return nil } else if c == 46 || c == 47 || c == 35 || c == 58 { sign = true } }; z += 1 }
            return nil }
        func apostrophe(_ n: Int) { let next = at(i + n)
            if !w.isEmpty, Self.alnum(next), next < 128 || next >= 0xC3 { w.append(39); show(p, i, i + n); i += n } else { punct(i, i + n) } }
        func hyphen(_ n: Int, minus: Bool) { let next = at(i + n)
            if !w.isEmpty {
                if Self.digit(w.last!), Self.digit(next) { symbol("–", p, i, i + n); i += n; return }
                if Self.alnum(next) { show(p, i, i + n); flush(QuoteWord.hyphen); i += n; return }
                if next == 0 || next == 10 { show(p, i, i + n); flush(QuoteWord.hyphen | QuoteWord.lineHyphen); i += n; return }
                if next == 32, seen(i + n) >= 97, seen(i + n) <= 122 { show(p, i, i + n); flush(QuoteWord.hyphen); i += n; return }
                punct(i, i + n); return }
            if minus, Self.digit(next) || next == 46 && Self.digit(at(i + n + 1)), !Self.alnum(at(i - 1)), at(i - 1) != 45 { symbol("−", p, i, i + n); i += n; return }
            punct(i, i + n) }
        func mark(_ t: String) { // <!-- p. 12, machine-read
            guard t.hasPrefix("<!-- p. ") else { return }
            let b = t.dropFirst(8).trimmingCharacters(in: .whitespaces); let m = b.hasSuffix(", machine-read")
            let pg = m ? String(b.dropLast(14)) : b; page = pg.components(separatedBy: ",")[0].trimmed; machine = m; sawPage = true }
        func scalar() {
            let b = p[i]; let n = b >= 0xF0 ? 4 : b >= 0xE0 ? 3 : 2; guard i + n <= e, b >= 0xC2 else { i += 1; return }
            var v = UInt32(b) & (n == 4 ? 7 : n == 3 ? 15 : 31); for k in 1..<n { v = v << 6 | UInt32(p[i + k] & 63) }
            switch v {
            case 0xAD, 0x200B...0x200D, 0x2060, 0xFEFF: i += n                               // soft hyphens and invisible characters
                if v == 0xAD, at(i) == 10 || at(i) == 32 { while at(i) == 10 || at(i) == 32 { i += 1 } }
            case 0x2019, 0x2BC, 0x2018, 0x2032, 0xB4: apostrophe(n)
            case 0x2010, 0x2011: hyphen(n, minus: false)
            case 0x2013, 0x2212: if !w.isEmpty, Self.digit(w.last!), Self.digit(at(i + n)) { symbol("–", p, i, i + n); i += n }
                else if v == 0x2212 { if w.isEmpty, Self.digit(at(i + n)) || at(i + n) == 46 { symbol("−", p, i, i + n) } else { symbol("−", p, i, i + n) }; i += n }
                else { punct(i, i + n) }
            case 0xA0, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000: flush(); glue = false; space(); i += n
            case 0xB7 where !w.isEmpty && Self.digit(w.last!) && Self.digit(at(i + n)): w.append(46); show(p, i, i + n); i += n
            case 0xB2, 0xB3, 0xB9, 0x2070, 0x2074...0x2079: var d = "", k = i                  // ¹²³
                let map: [UInt32: String] = [0xB2: "2", 0xB3: "3", 0xB9: "1", 0x2070: "0", 0x2074: "4", 0x2075: "5", 0x2076: "6", 0x2077: "7", 0x2078: "8", 0x2079: "9"]
                while k < e, p[k] == 0xC2 || p[k] == 0xE2 { let two = p[k] == 0xC2; let x = two ? UInt32(at(k + 1)) : (UInt32(2) << 12 | UInt32(at(k + 1) & 63) << 6 | UInt32(at(k + 2) & 63)); guard let m = map[x] else { break }; d += m; k += two ? 2 : 3 }
                raised(d); i = max(k, i + n)
            case 0xBC...0xBE, 0x2150...0x215E, 0x2189: flush(); let c = String(UnicodeScalar(v)!).precomposedStringWithCompatibilityMapping.replacingOccurrences(of: "\u{2044}", with: "/"); let parts = c.components(separatedBy: "/")
                symbol(parts[0], p, i, i + n); symbol("/", p, i, i); if parts.count > 1 { symbol(parts[1], p, i, i) }; i += n
            case 0x2044, 0x2215: symbol("/", p, i, i + n); i += n
            case 0x2122, 0xAE, 0xA9, 0x2020, 0x2021, 0x2022: flush(); show(p, i, i + n); i += n
            case 0x3040...0x30FF, 0x3400...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2FFFF: flush(); add(p, i, i + n, digit: false); flush(); i += n   // languages written without spaces: each sign is a word
            default: let u = UnicodeScalar(v), g = u?.properties.generalCategory
                switch g {
                case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .nonspacingMark, .spacingMark, .enclosingMark, .decimalNumber, .letterNumber, .otherNumber: add(p, i, i + n, digit: false); i += n
                case .mathSymbol, .currencySymbol: symbol(String(u!), p, i, i + n); i += n
                case .otherSymbol where v == 0xB0: symbol("°", p, i, i + n); i += n
                default: punct(i, i + n) } } }
    }
}
