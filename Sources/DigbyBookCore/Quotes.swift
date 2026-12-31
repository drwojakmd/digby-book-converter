import Foundation

/// The result for one quote in a draft. The app and the command line both use these types, so their names and meanings are fixed.
public struct QuoteResult: Identifiable, Codable {
    public enum Verdict: String, Codable, CaseIterable { case exact, exactMachineRead, different, notFound }
    /// One piece of a word-by-word comparison: `same`, `draftOnly` (in the draft, not the book), `bookOnly`, or `allowed` (an ellipsis or a [bracketed change]).
    public struct Piece: Codable, Equatable { public enum Kind: String, Codable { case same, draftOnly, bookOnly, allowed }; public var kind: Kind, text: String
        public init(kind: Kind, text: String) { self.kind = kind; self.text = text } }
    /// Where the passage is. `file` is the chapter's path relative to the library; `page` is nil for books without page numbers.
    public struct Place: Codable, Equatable { public var book: String, author: String, chapter: String, page: String?, file: String, passage: String
        public init(book: String, author: String, chapter: String, page: String?, file: String, passage: String) { self.book = book; self.author = author; self.chapter = chapter; self.page = page; self.file = file; self.passage = passage } }
    public var id = UUID(), quote: String, verdict: Verdict, best: Place?, others: [Place] = [], pieces: [Piece] = [], note: String?
    public init(quote: String, verdict: Verdict, best: Place?, others: [Place] = [], pieces: [Piece] = [], note: String? = nil) { self.quote = quote; self.verdict = verdict; self.best = best; self.others = others; self.pieces = pieces; self.note = note }
}
/// One search hit across the library.
public struct SearchHit: Identifiable, Codable { public var id = UUID(), place: QuoteResult.Place, fromMarks: Bool
    public init(place: QuoteResult.Place, fromMarks: Bool) { self.place = place; self.fromMarks = fromMarks } }

/// Reads a library folder once, then checks drafts and searches it. Safe to use from any thread.
///
/// Only fingerprints of the words stay in memory. The text itself is read again from the chapter file whenever a passage
/// is compared, and every verdict is based on that text, never on a fingerprint.
public final class QuoteChecker: @unchecked Sendable {
    struct File { var path: String, chapter: String, page: String?, machine: Bool }
    struct MarkLine { var label: String, text: String, page: String?, chapter: String }
    /// A stretch of one file's words inside a book's long list of words.
    struct Run { enum Kind { case main, aside, mark }; var at: Int, kind: Kind, item: Int }
    struct Volume { var title = "", author = "", folder = "", files: [File] = [], marks: [MarkLine] = [], ids: [UInt32] = [], flags: [UInt8] = [], runs: [Run] = [], made: [String: String] = [:], words = 0
        func run(_ i: Int) -> Int { var a = 0, b = runs.count; while b - a > 1 { let m = (a + b) / 2; if runs[m].at <= i { a = m } else { b = m } }; return a } }
    let root: URL, volumes: [Volume]
    /// How many books and words were read, and any files that couldn't be.
    public var bookCount: Int { volumes.count }
    public var wordCount: Int { volumes.reduce(0) { $0 + $1.words } }
    public let unread: [String]

    public init(library: URL) throws {
        let fm = FileManager.default; root = library.standardizedFileURL
        guard let list = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else { throw BookError("Digby can't open this library folder.", "Check that it's still there and that Digby is allowed to read it.") }
        let dirs = list.filter { fm.fileExists(atPath: $0.appendingPathComponent("book.md").path) }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard !dirs.isEmpty else { throw BookError("There are no books in this library yet.", "Convert a book into it first, or choose the folder that holds INDEX.md.") }
        let read = OCR.map(dirs, width: max(2, ProcessInfo.processInfo.activeProcessorCount - 2)) { Self.volume($0) }
        volumes = read.map(\.0); unread = read.flatMap(\.1)
    }

    private static func volume(_ dir: URL) -> (Volume, [String]) {
        var v = Volume(), bad: [String] = []; v.folder = dir.lastPathComponent; v.title = v.folder
        for l in ((try? String(contentsOf: dir.appendingPathComponent("book.md"), encoding: .utf8)) ?? "").components(separatedBy: "\n").prefix(12) {
            if l.hasPrefix("# ") { v.title = String(l.dropFirst(2)).trimmed } else if l.hasPrefix("- Author: ") { v.author = String(l.dropFirst(10)).trimmed } }
        // Only files Digby made count as the book's text, so notes dropped into the folder by hand or by an AI tool can't vouch for a quote.
        if let m = Library(dir.deletingLastPathComponent()).manifest(dir) { v.made = m.files }
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("chapters").path)) ?? []).filter { $0.hasSuffix(".md") && !$0.contains(" (your edits") && (v.made.isEmpty || v.made["chapters/" + $0] != nil) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var aside: [(Int, QuoteStream)] = [], page: String?, machine = false
        for n in names { autoreleasepool {
            guard let d = try? Data(contentsOf: dir.appendingPathComponent("chapters/" + n)) else { bad.append("\(v.folder)/chapters/\(n)"); return }
            let s = QuoteScanner(full: false, book: true); s.chapter(d); let r = s.finish()
            if let p = s.front["pages"] { let x = p.components(separatedBy: "-"); page = x.count == 2 ? x[0] : p }
            v.files.append(File(path: "\(v.folder)/chapters/\(n)", chapter: s.front["chapter"] ?? n, page: page, machine: machine))
            v.runs.append(Run(at: v.ids.count, kind: .main, item: v.files.count - 1)); v.ids += r.main.ids; v.flags += r.main.flags; aside.append((v.files.count - 1, r.aside))
            if s.sawPage { page = s.page; machine = s.machine } } }
        v.ids.append(0); v.flags.append(0)
        for (f, a) in aside where !a.ids.isEmpty { v.runs.append(Run(at: v.ids.count, kind: .aside, item: f)); v.ids += a.ids; v.flags += a.flags }
        v.words = v.ids.count
        v.marks = marks(dir, v.files)
        for (i, m) in v.marks.enumerated() { let s = QuoteScanner(full: false, book: true); s.loose(m.text); let r = s.finish().main; v.runs.append(Run(at: v.ids.count, kind: .mark, item: i)); v.ids += r.ids + [0]; v.flags += r.flags + [0] }
        return (v, bad)
    }

    /// The reader's own marks: the words, without the labels Digby adds.
    private static func marks(_ dir: URL, _ files: [File]) -> [MarkLine] {
        guard let t = try? String(contentsOf: dir.appendingPathComponent("my-marks.md"), encoding: .utf8) else { return [] }
        var out: [MarkLine] = [], page: String?, chapter = "My marks", on = false
        for l in t.components(separatedBy: "\n") {
            if l.hasPrefix("## ") { let g = l.groups("^## (Page|File page) (\\S+)(?: \\(\\[text\\]\\(([^)]*)\\)\\))?").first; on = g != nil
                if let g { page = g[1] == "Page" ? g[2] : "file page " + g[2]; let f = g[3].removingPercentEncoding ?? g[3]; chapter = files.first { !f.isEmpty && $0.path.hasSuffix("/" + f) }?.chapter ?? "My marks" }; continue }
            guard on else { continue }
            if let g = l.groups("^- \\*\\*([^*]+?):\\*\\* (.*)$").first { out.append(MarkLine(label: g[1], text: g[2], page: page, chapter: chapter)) }
            else if let g = l.groups("^\\s+- (Rough reading|Reading|Typed note): (.*)$").first, g[2] != "none" { out.append(MarkLine(label: g[1], text: g[2], page: page, chapter: chapter)) } }
        return out
    }

    // MARK: Drafts

    /// The text of a draft file (Word, Markdown, text, RTF, HTML).
    public static func draftText(_ file: URL) throws -> String {
        guard FileManager.default.isReadableFile(atPath: file.path) else { throw BookError("Digby can't open this draft.", "Check that it's still there and that Digby is allowed to read that folder.") }
        if ["md", "markdown", "txt", "text"].contains(file.pathExtension.lowercased()) { let t = decodeText(try Data(contentsOf: file)); guard !t.trimmed.isEmpty else { throw BookError("This draft is empty.", "There is no text in it to check.") }; return t }
        let b = try Converter.read(file, readPictures: false)
        return b.chapters.map { "# \($0.title)\n\n" + Markdown.render($0, b.draft.rawMarkdown, [:]) }.joined(separator: "\n")
    }

    /// Quotes too short to check: under four words, they turn up by chance.
    public static func shortQuotes(_ draft: String) -> [String] { QuoteDraft.quotes(draft).compactMap { let p = QuotePattern($0.variants[$0.usual]); return enough(p) || p.length == 0 ? nil : p.display } }
    private static func enough(_ p: QuotePattern) -> Bool { p.length >= 4 && p.items.filter { $0.kind == .word && $0.word.isWord }.count >= 2 }

    /// Every quote of four words or more in the draft, in order.
    public func check(_ draft: String) -> [QuoteResult] {
        struct Job { var quote: DraftQuote, patterns: [QuotePattern], range: Range<Int> }
        var jobs: [Job] = [], all: [QuotePattern] = []
        func add(_ q: DraftQuote) { let p = q.variants.map(QuotePattern.init); guard Self.enough(p[q.usual]) || p.contains(where: Self.enough) else { return }; jobs.append(Job(quote: q, patterns: p, range: all.count..<all.count + p.count)); all += p }
        for q in QuoteDraft.quotes(draft) { add(q) }
        let store = TextStore(self); var found = match(all, store)
        // A block that isn't in the library may still quote it.
        var inner: [Int: [Int]] = [:], extra: [DraftQuote] = []
        for (i, j) in jobs.enumerated() where j.quote.block && j.range.allSatisfy({ found[$0].isEmpty }) {
            for q in QuoteDraft.quotes(j.quote.variants[0].replacingOccurrences(of: "\u{1}", with: "\n")) where !q.block { inner[i, default: []].append(extra.count); extra.append(q) } }
        let base = jobs.count; for q in extra { let n = jobs.count; add(q); if jobs.count == n { jobs.append(Job(quote: q, patterns: [], range: all.count..<all.count)) } }
        if all.count > found.count { found += match(Array(all[found.count...]), store) }
        func result(_ j: Job) -> QuoteResult {
            var k = j.quote.usual
            if j.patterns.count > 1 { let ex = j.patterns.indices.filter { Self.enough(j.patterns[$0]) && found[j.range.lowerBound + $0].first?.exact == true }
                if let b = ex.max(by: { j.patterns[$0].length < j.patterns[$1].length }) { k = b } else if found[j.range.lowerBound + k].isEmpty || !Self.enough(j.patterns[k]), let b = j.patterns.indices.filter({ Self.enough(j.patterns[$0]) }).max(by: { (found[j.range.lowerBound + $0].first?.score ?? 0) < (found[j.range.lowerBound + $1].first?.score ?? 0) }) { k = b } }
            var r = report(j.quote, j.patterns[k], found[j.range.lowerBound + k])
            if let b = r.best, let v = volumes.firstIndex(where: { b.file.hasPrefix($0.folder + "/chapters/") }), store.wasEdited(b.file, v) { r.note = (r.note.map { $0 + " " } ?? "") + "This chapter file was changed after Digby made it, so compare with the original book." }
            return r }
        var out: [QuoteResult] = []
        for i in 0..<base { out.append(result(jobs[i])); for e in inner[i] ?? [] where !jobs[base + e].patterns.isEmpty { let r = result(jobs[base + e]); if r.verdict != .notFound { out.append(r) } } }
        return out
    }

    // MARK: Finding

    struct Found { var volume: Int, kind: Run.Kind, exact: Bool, machine: Bool, cost: Int32, score: Double, place: QuoteResult.Place, pieces: [QuoteResult.Piece], notes: [String], pages: [String], fold: Bool }
    private struct Hit { var volume: Int32, diag: Int32, gram: Int32 }
    private struct Spot { var volume: Int, lo: Int, hi: Int, hits: Int }

    /// The best places for each quote, exact ones first. An empty list means nothing close.
    private func match(_ ps: [QuotePattern], _ store: TextStore) -> [[Found]] {
        guard !ps.isEmpty else { return [] }
        let live = ps.indices.filter { Self.enough(ps[$0]) }
        var out = [[Found]](repeating: [], count: ps.count)
        func round(_ which: [Int], _ level: Int) { let spots = seek(which.map { ps[$0] }, level); let r = OCR.map(Array(which.indices), width: 8) { self.judge(ps[which[$0]], spots[$0], store) }
            for (i, f) in zip(which, r) where !f.isEmpty { if out[i].isEmpty || (f[0].exact && !out[i][0].exact) || (f[0].exact == out[i][0].exact && f[0].cost < out[i][0].cost) { out[i] = f } } }
        round(live, 3)
        round(live.filter { !(out[$0].first.map { $0.exact && $0.kind != .mark } ?? false) }, 1)
        // Pieces around an ellipsis that are each real, but not together.
        for i in live where ps[i].gaps > 0 && !(out[i].first?.exact ?? false) {
            let parts = ps[i].items.split { $0.kind == .gap }.map { s -> QuotePattern in var p = ps[i]; p.items = Array(s); return p }.filter { $0.length >= 3 }
            guard parts.count > 1 else { continue }
            let sp = seek(parts, 3), f = zip(parts, sp).map { judge($0, $1, store) }
            if f.allSatisfy({ $0.first?.exact == true }) { var b = f[0][0]; b.exact = false; b.fold = true; b.pieces = zip(parts, f).enumerated().flatMap { (k, x) in (k > 0 ? [QuoteResult.Piece(kind: .allowed, text: "…")] : []) + x.1[0].pieces }
                let where_ = f.map { "“\($0[0].place.book)”" + ($0[0].place.page.map { ", p. \($0)" } ?? "") }
                b.notes = ["Each part is in the library, but not as one passage in this order. The parts are in: " + where_.joined(separator: "; ") + "."]; out[i] = [b] } }
        return out
    }

    @inline(__always) private static func mix(_ a: UInt32, _ b: UInt32, _ c: UInt32) -> UInt64 { let h = (UInt64(a) &* 0x9E3779B97F4A7C15) ^ (UInt64(b) &* 0xC2B2AE3D27D4EB4F).byteSwapped ^ (UInt64(c) &* 0x165667B19E3779F9); return h ^ (h >> 31) }

    /// Finds likely places by looking for the quote's word groups in every book at once: threes first, then pairs and single words.
    private func seek(_ ps: [QuotePattern], _ level: Int) -> [[Spot]] {
        guard !ps.isEmpty else { return [] }
        var index: [UInt64: Int32] = [:], uses: [[(q: Int32, at: Int32)]] = [], mine = [[Int32]](repeating: [], count: ps.count)
        let ids = ps.map { $0.items.map { $0.kind == .word ? QuoteScanner.id(Array($0.word.norm.folding(options: .diacriticInsensitive, locale: nil).utf8)) : 0 } }
        for (q, v) in ids.enumerated() { func want(_ k: UInt64, _ i: Int) { let g = index[k] ?? { index[k] = Int32(uses.count); uses.append([]); return Int32(uses.count - 1) }(); uses[Int(g)].append((Int32(q), Int32(i))); mine[q].append(g) }
            for i in v.indices where v[i] != 0 {
                let b = i + 1 < v.count ? v[i + 1] : 0, c = i + 2 < v.count ? v[i + 2] : 0
                if level == 3 { if b != 0, c != 0 { want(Self.mix(v[i], b, c), i) } }
                else { // a word split by a hyphen in the draft is probably whole in the book
                    if ps[q].items[i].word.flags & QuoteWord.hyphen != 0, b != 0 { let x = QuoteScanner.id(Array((ps[q].items[i].word.norm + ps[q].items[i + 1].word.norm).folding(options: .diacriticInsensitive, locale: nil).utf8)); want(Self.mix(x, 0, 0), i); if c != 0 { want(Self.mix(x, c, 0), i) }; if i > 0, v[i - 1] != 0 { want(Self.mix(v[i - 1], x, 0), i - 1) } }
                    want(Self.mix(v[i], 0, 0), i); if b != 0 { want(Self.mix(v[i], b, 0), i) }; if c != 0 { want(Self.mix(v[i], 0, c), i) } } } }
        guard !index.isEmpty else { return ps.map { _ in [] } }
        let bits = 20, mask = UInt64(1 << bits - 1); var filter = [UInt64](repeating: 0, count: 1 << (bits - 6)); for k in index.keys { let b = Int(k & mask); filter[b >> 6] |= 1 << UInt64(b & 63) }
        let look = index, sieve = filter, groups = uses.count
        func scan(_ v: Volume, _ hit: (Int32, Int) -> Void) { let n = v.ids.count
            v.ids.withUnsafeBufferPointer { p in sieve.withUnsafeBufferPointer { f in
                @inline(__always) func test(_ k: UInt64, _ i: Int) { let b = Int(k & mask); if f[b >> 6] & (1 << UInt64(b & 63)) != 0, let g = look[k] { hit(g, i) } }
                for i in 0..<n where p[i] != 0 { let b = i + 1 < n ? p[i + 1] : 0, c = i + 2 < n ? p[i + 2] : 0
                    if level == 3 { if b != 0, c != 0 { test(Self.mix(p[i], b, c), i) } }
                    else { test(Self.mix(p[i], 0, 0), i); if b != 0 { test(Self.mix(p[i], b, 0), i); if c != 0 { test(Self.mix(p[i], 0, c), i) } } } } } } }
        let width = max(2, ProcessInfo.processInfo.activeProcessorCount - 2)
        let counts = OCR.map(volumes, width: width) { v -> [Int32: Int] in var c: [Int32: Int] = [:]; scan(v) { g, _ in c[g, default: 0] += 1 }; return c }
        var total = [Int](repeating: 0, count: groups); for c in counts { for (g, n) in c { total[Int(g)] += n } }
        // Rare groups say more than common ones. Keep the rarest, and always at least one that occurs.
        var keep = [Bool](repeating: false, count: groups), kept = [Set<Int32>](repeating: [], count: ps.count)
        for q in ps.indices { var sum = 0; for g in Set(mine[q]).sorted(by: { (total[Int($0)], $0) < (total[Int($1)], $1) }) where total[Int(g)] > 0 { if sum > 0, sum + total[Int(g)] > (level == 3 ? 60_000 : 25_000) { break }; sum += total[Int(g)]; keep[Int(g)] = true; kept[q].insert(g) } }
        let use = keep; for g in uses.indices where keep[g] { uses[g].removeAll { !kept[Int($0.q)].contains(Int32(g)) } }
        let hits = OCR.map(Array(volumes.indices), width: width) { k -> [(Int32, Int32)] in var h: [(Int32, Int32)] = []; if counts[k].keys.contains(where: { use[Int($0)] }) { scan(self.volumes[k]) { g, i in if use[Int(g)] { h.append((g, Int32(i))) } } }; return h }
        var per = [[Hit]](repeating: [], count: ps.count)
        for (k, h) in hits.enumerated() { for (g, i) in h { for u in uses[Int(g)] { per[Int(u.q)].append(Hit(volume: Int32(k), diag: i - u.at, gram: g)) } } }
        return OCR.map(Array(ps.indices), width: width) { q in
            let h = per[q].sorted { ($0.volume, $0.diag) < ($1.volume, $1.diag) }, m = ids[q].count, span = Int32(4 + m / 4); var s: [Spot] = [], i = 0
            while i < h.count { var j = i, seen = Set<Int32>(); while j < h.count, h[j].volume == h[i].volume, h[j].diag - h[i].diag <= span { seen.insert(h[j].gram); j += 1 }
                s.append(Spot(volume: Int(h[i].volume), lo: Int(h[i].diag), hi: Int(h[j - 1].diag), hits: seen.count)); i = j }
            let top = s.map(\.hits).max() ?? 0; if top > 5 { s.removeAll { $0.hits < top / 3 } }
            return Array(s.sorted { ($0.hits, -$0.volume, -$0.lo) > ($1.hits, -$1.volume, -$1.lo) }.prefix(level == 3 ? 60 : 40)) }
    }

    /// Compares a quote with each likely place, first by fingerprint and then, for the closest, by the words themselves.
    private func judge(_ p: QuotePattern, _ spots: [Spot], _ store: TextStore) -> [Found] {
        let m = p.items.count, reach = p.gaps * 300, slack = max(30, m / 2) + 10
        let quick = QuoteAlign.Side(ids: p.items.map { $0.kind == .word ? QuoteScanner.id(Array($0.word.norm.folding(options: .diacriticInsensitive, locale: nil).utf8)) : 1 }, flags: [])
        var seen: [(Int, Int, Int)] = [], rough: [(cost: Int32, volume: Int, lo: Int, hi: Int)] = []
        for s in spots { let v = volumes[s.volume]; var lo = max(0, s.lo - slack - reach), hi = min(v.ids.count, s.hi + m + slack + reach); let c = min(max(0, (s.lo + s.hi) / 2 + m / 2), v.ids.count - 1)
            // Stay on this side of any wall.
            var a = c; while a < hi, v.ids[a] == 0 { a += 1 }; if a >= hi { a = c }; var k = a; while k > lo, v.ids[k - 1] != 0 { k -= 1 }; lo = k; k = a; while k < hi, v.ids[k] != 0 { k += 1 }; hi = k
            guard hi - lo > 1, !seen.contains(where: { $0.0 == s.volume && $0.1 <= lo + 5 && $0.2 >= hi - 5 }) else { continue }; seen.append((s.volume, lo, hi))
            let r = QuoteAlign.run(p.items, quick, QuoteAlign.Side(ids: Array(v.ids[lo..<hi]), flags: Array(v.flags[lo..<hi])), part: { _, _ in true }, trace: false); if r.cost < QuoteAlign.never { rough.append((r.cost, s.volume, lo, hi)) } }
        rough.sort { $0.cost < $1.cost }; guard let least = rough.first?.cost else { return [] }
        var out: [Found] = []; for r in rough.prefix(12) where r.cost <= least + 250 { if let f = compare(p, r.volume, r.lo, r.hi, store), !out.contains(where: { $0.place.file == f.place.file && $0.place.passage == f.place.passage }) { out.append(f) } }
        func rank(_ f: Found) -> (Int, Int32, Int, Int) { (f.exact ? (f.kind == .mark ? 3 : f.machine ? 1 : 0) : 2, f.cost, f.kind == .main ? 0 : 1, f.volume) }
        return out.sorted { rank($0) < rank($1) }
    }

    private func compare(_ p: QuotePattern, _ vi: Int, _ lo: Int, _ hi: Int, _ store: TextStore) -> Found? {
        let v = volumes[vi]; guard let r = store.region(vi, lo, hi), !r.words.isEmpty else { return nil }
        // Numbers for words, so the comparison is on the words themselves.
        var table: [String: UInt32] = [:]; func id(_ s: String) -> UInt32 { if let x = table[s] { return x }; let x = UInt32(table.count + 1); table[s] = x; return x }
        func side(_ w: [QuoteWord]) -> QuoteAlign.Side {
            let caps = w.map { $0.cased.count > 1 && $0.cased == $0.cased.uppercased() && $0.cased != $0.norm && $0.cased.contains(where: \.isLetter) }
            var s = QuoteAlign.Side(ids: w.map { $0.norm.isEmpty ? 0 : id($0.norm) }, cases: w.map { id($0.cased) }, flags: w.map(\.flags), caps: w.indices.map { i in caps[i] && ((i > 0 && caps[i - 1]) || (i + 1 < w.count && caps[i + 1])) })
            for i in w.indices where w[i].flags & QuoteWord.hyphen != 0 { if ["re", "un"].contains(w[i].norm), w[i].flags & QuoteWord.lineHyphen == 0 { continue }   // “re-sign” is not “resign”
                if i > 0, w[i - 1].flags & QuoteWord.hyphen != 0, w[i - 1].flags & QuoteWord.lineHyphen == 0, ["re", "un"].contains(w[i - 1].norm) { continue }
                var t = w[i].norm, l: [(Int, UInt32)] = [], k = i; while k + 1 < w.count, w[k].flags & QuoteWord.hyphen != 0, l.count < 3 { k += 1; t += w[k].norm; l.append((k - i + 1, id(t))) }; if !l.isEmpty { s.joins[i] = l } }
            return s }
        var q = side(p.items.map { $0.kind == .word ? $0.word : QuoteWord(norm: "\u{1}", cased: "\u{1}") }); for i in p.items.indices where p.items[i].kind != .word { q.ids[i] = UInt32.max }
        let b = side(r.words)
        var (cost, steps) = QuoteAlign.run(p.items, q, b, part: { i, j in let x = p.items[i], t = r.words[j].norm; return t.count >= x.before.count + x.after.count && t.count <= x.before.count + x.after.count + 9 && t.hasPrefix(x.before) && t.hasSuffix(x.after) }, trace: true)
        guard cost < QuoteAlign.never, !steps.isEmpty else { return nil }

        // Wrong words at either end are shown against the book's own, but not against words from the next sentence.
        func wrong(_ s: QuoteAlign.Step) -> (Int, Int)? { if case .pair(let i, let j) = s, p.items[i].kind == .word, q.ids[i] != b.ids[j] { return (i, j) }; return nil }
        func stop(_ j: Int) -> Bool { (r.words[j].flags ^ r.words[j + 1].flags) & QuoteWord.heading != 0 || r.words[j].cased.count > 2 && r.between(j, j + 1).contains { ".?!".contains($0) } }
        var k = steps.count; while k > 0, wrong(steps[k - 1]) != nil { k -= 1 }
        if k > 0 { var past = false; for x in k..<steps.count { let (i, j) = wrong(steps[x])!; if j > 0, stop(j - 1) { past = true }; if past { steps[x] = .draft(i) } } }
        k = 0; while k < steps.count, wrong(steps[k]) != nil { k += 1 }
        if k < steps.count { var past = false; for x in (0..<k).reversed() { let (i, j) = wrong(steps[x])!; if j + 1 < r.words.count, stop(j) { past = true }; if past { steps[x] = .draft(i) } } }

        var pieces: [QuoteResult.Piece] = [], notes: [String] = [], edits = 0, same = 0, solid = 0, used: [Int] = [], capital = false, lastFoot = 0   // 1 draft, 2 book
        func add(_ k: QuoteResult.Piece.Kind, _ t: String) { guard !t.isEmpty else { return }; if k != .allowed, let l = pieces.last, l.kind == k { pieces[pieces.count - 1].text += (glued(l.text, t) ? "" : " ") + t } else { pieces.append(.init(kind: k, text: t)) } }
        func glued(_ a: String, _ b: String) -> Bool { a.hasSuffix("-") || a.hasSuffix("–") || a.hasSuffix("$") || a.hasSuffix("£") || a.hasSuffix("€") || a.hasSuffix("/") || a.hasSuffix("−") || b == "%" || b.hasPrefix("%") || b.hasPrefix("–") || b.hasPrefix("/") || b.hasPrefix("^") || b.hasPrefix("°") }
        let raw = p.items
        for s in steps { var foot = 0
            switch s {
            case .pair(let i, let j): used.append(j)
                if raw[i].kind == .part { let t = r.words[j].norm; if t == QuotePattern.fold(raw[i].text.replacing("[\\[\\]]", "")) || (t.hasPrefix(raw[i].before) && t.hasSuffix(raw[i].after)) { add(.allowed, raw[i].text); same += 1; if t != QuotePattern.fold(raw[i].text.replacing("[\\[\\]]", "")) { notes.append("“\(raw[i].text)” is “\(r.words[j].cased)” in the book.") } } else { edits += 1; add(.draftOnly, raw[i].text); add(.bookOnly, r.words[j].cased) } }
                else if q.ids[i] != b.ids[j] { edits += 1; add(.draftOnly, raw[i].text); add(.bookOnly, r.words[j].cased) }
                else if q.cases[i] == b.cases[j] { same += 1; if raw[i].word.norm.count > 3 { solid += 1 }; add(.same, raw[i].text) }
                else if raw[i].first || q.caps[i] || b.caps[j] || r.words[j].flags & QuoteWord.heading != 0 { same += 1; if raw[i].word.norm.count > 3 { solid += 1 }; capital = true; add(.same, raw[i].text) }
                else { edits += 1; same += 1; add(.draftOnly, raw[i].text); add(.bookOnly, r.words[j].cased) }
            case .draft(let i): edits += 1; add(.draftOnly, raw[i].text)
            case .book(let j): edits += 1; used.append(j); add(.bookOnly, r.words[j].cased + (r.words[j].flags & QuoteWord.hyphen != 0 ? "-" : ""))
            case .draftJoin(let i, let k, let j): used.append(j); same += k; solid += 1; let t = raw[i..<i + k].map(\.text).joined(); add(.same, t); if !raw[i..<i + k].contains(where: { $0.word.flags & QuoteWord.lineHyphen != 0 }) { notes.append("The book has “\(r.words[j].cased)” without a hyphen.") }
            case .bookJoin(let i, let j, let k): used += Array(j..<j + k); same += 1; solid += 1; add(.same, raw[i].text); let line = r.words[j..<j + k].contains { $0.flags & QuoteWord.lineHyphen != 0 }; if !line { notes.append("The book has “\(r.words[j..<j + k].map(\.cased).joined(separator: "-"))” with a hyphen.") }
            case .skipFoot(let j): foot = 2; if lastFoot == 1 { edits += 1; add(.bookOnly, r.words[j].cased) }
            case .skipDraftFoot(let i): foot = 1; if lastFoot == 2 { edits += 1; add(.draftOnly, raw[i].text) } else { add(.same, raw[i].text) }
            case .skipHeading(let a, let z): let h = r.words[a..<z].map(\.cased).joined(separator: " "); if !used.isEmpty { notes.append("The quote runs past the heading “\(h.prefix(80))”.") }
            case .allow(let i, let a, let z): used += Array(a..<z); add(.allowed, raw[i].text); let left = r.words[a..<z].map { $0.cased }, t = left.joined(separator: " ")
                if raw[i].kind == .gap { if z - a > 300 { edits += 1; notes.append("The ellipsis skips \(z - a) words, which is more than one passage.") }
                    else if (i == 0 || i == raw.count - 1) { break }
                    else if r.words[a..<z].contains(where: { Self.negative.contains($0.norm) || $0.norm.hasSuffix("n't") }), z - a <= 40 { if z - a <= 3 { edits += 1; add(.bookOnly, t) }   // “safe” for “not safe” isn't trimming
                        notes.append("The ellipsis leaves out “\(t)”. That includes a “no” or “not”, so check that the meaning hasn't changed.") } }
                else if z - a > raw[i].inside + 12 { edits += 1; notes.append("\(raw[i].text) stands for \(z - a) words in the book: “\(t.prefix(160))”.") }
                else if z > a, QuotePattern.fold(t) != QuotePattern.fold(QuotePattern.plain(String(raw[i].text.dropFirst().dropLast()))) { notes.append("\(raw[i].text) stands for “\(t)” in the book.") } }
            // An ellipsis or bracket that swallows half of a hyphenated word hides a change.
            if case .allow(_, let a, let z) = s, z > a, z < r.words.count { if r.words[z - 1].flags & QuoteWord.hyphen != 0 { edits += 1; add(.bookOnly, r.words[z - 1].cased + "-") } }
            lastFoot = foot }
        guard let a = used.min(), let z = used.max() else { return nil }
        // A quote mustn't start or stop inside a number or a word: “92” for “92%”, “toxic” for “non-toxic”.
        func number(_ k: Int) -> Bool { r.words[k].cased.first.map { $0.isNumber || $0 == "." } ?? false }
        if edits == 0, p.items.first?.kind != .gap, p.items.first?.kind != .bracket, a > 0 { let w = r.words[a - 1]
            if "%–/°".contains(r.words[a].cased), number(a - 1), w.end == r.words[a].start { edits += 1; pieces.insert(.init(kind: .bookOnly, text: w.cased), at: 0) }
            else if w.flags & QuoteWord.hyphen != 0 { edits += 1; pieces.insert(.init(kind: .bookOnly, text: w.cased + "-"), at: 0) }
            else if number(a), !w.isWord, w.end == r.words[a].start, "$£€¥−–<>≤≥±/~".contains(w.cased) { edits += 1; pieces.insert(.init(kind: .bookOnly, text: w.cased), at: 0) } }
        if edits == 0, p.items.last?.kind != .gap, p.items.last?.kind != .bracket, z + 1 < r.words.count { let w = r.words[z + 1]
            if "$£€¥−–<>≤≥±/~#".contains(r.words[z].cased), number(z + 1), w.start == r.words[z].end { edits += 1; add(.bookOnly, w.cased) }
            else if r.words[z].flags & QuoteWord.hyphen != 0, r.words[z].flags & QuoteWord.lineHyphen == 0, raw.last!.word.flags & QuoteWord.hyphen == 0, w.start == r.words[z].end { edits += 1; add(.bookOnly, "-" + w.cased) }
            else if number(z), !w.isWord || w.cased.hasPrefix("^"), w.start <= r.words[z].end + (w.cased == "%" ? 1 : 0), "%°–/".contains(w.cased) || w.cased.hasPrefix("^") { edits += 1; add(.bookOnly, w.cased) } }
        let exact = edits == 0, n = max(1, p.count), score = max(0, 1 - Double(cost) / Double(100 * n))
        if !exact { let need = p.count < 6 ? 0.74 : 0.6; let long = p.items.filter { $0.kind == .word && $0.word.norm.count > 3 }.count
            // A few shared small words are chance, not a misquote.
            guard Double(same) >= Double(n) * need, score >= need - 0.25, solid * 2 >= long, solid > 0 || long == 0 else { return nil } }
        if capital, exact { notes.append("Capital letters differ from the book.") }
        if exact, let d = punctuation(p, r, steps) { notes.append(d) }
        let kind = v.runs[v.run(lo)].kind, place = r.place(self, a, z), mach = (a...z).contains { r.words[$0].machine }
        if !exact, mach { notes.append("This text was read by machine, so a difference may be a misreading. Compare it with the picture.") }
        var pages: [String] = []; for k in a...z { if let g = r.words[k].page, pages.last != g { pages.append(g) } }
        return Found(volume: vi, kind: kind, exact: exact, machine: mach, cost: cost, score: score, place: place, pieces: pieces, notes: notes, pages: pages, fold: false)
    }
    static let negative: Set<String> = ["not", "no", "never", "none", "nor", "neither", "cannot", "without", "hardly", "nobody", "nothing", "unless", "except", "false"]

    /// The words match; do the marks between them? The last mark is ignored, because writers change it to fit their sentence.
    private func punctuation(_ p: QuotePattern, _ r: TextStore.Region, _ steps: [QuoteAlign.Step]) -> String? {
        var last: (Int, Int)?
        for s in steps { guard case .pair(let i, let j) = s, p.items[i].kind == .word else { last = nil; continue }
            defer { last = (i, j) }
            guard let l = last, i == l.0 + 1, j == l.1 + 1 else { continue }
            func marks(_ t: String) -> String { String(t.filter { ".,;:?!".contains($0) }) }
            let d = marks(String(p.items[l.0].text.reversed().prefix { !($0.isLetter || $0.isNumber) }.reversed())), b = marks(r.between(l.1, j))
            if d != b, !(r.words[l.1].cased.count == 1 && d + b == ".") { func say(_ m: String) -> String { m.isEmpty ? "no punctuation" : "“\(m)”" }
                return "Punctuation differs after “\(r.words[l.1].cased)”: the book has \(say(b)), your draft has \(say(d))." } }
        return nil }

    // MARK: Reporting

    private func report(_ q: DraftQuote, _ p: QuotePattern, _ all: [Found]) -> QuoteResult {
        var notes = q.note.map { [$0] } ?? []; let near = q.before + " \u{1} " + q.after
        let own = all.filter { $0.kind == .mark }, text = all.filter { $0.kind != .mark }
        guard var best = text.first else {
            if let m = own.first, m.exact { notes.append("These words are in your own marks for “\(m.place.book)”, but Digby didn't find them in the book's text.") }
            else if p.items.filter({ $0.kind == .word && $0.word.norm.count > 3 }).count > 2, p.items.filter({ $0.kind == .word && $0.word.norm.count > 3 }).allSatisfy({ $0.word.cased.first!.isUppercase || $0.word.cased.first!.isNumber }) { notes.append("This looks like a title rather than a quotation.") }
            return QuoteResult(quote: p.display, verdict: .notFound, best: nil, note: notes.isEmpty ? nil : notes.joined(separator: " ")) }
        // Prefer the book and page the draft names, when the words are really there.
        let named = volumes.indices.filter { Self.names(volumes[$0].title, near) }, page = Self.page(q.after) ?? Self.page(String(q.before.suffix(60)))
        func on(_ f: Found) -> Bool { guard let page else { return false }; return Self.covers(f.pages, page) }
        let exact = text.filter(\.exact)
        if exact.count > 1 { let top = exact.filter { $0.machine == exact[0].machine }; if let f = top.first(where: { named.contains($0.volume) && on($0) }) ?? top.first(where: { named.contains($0.volume) }) ?? (named.isEmpty ? top.first(where: on) : nil) { best = f } }
        let others = exact.filter { !($0.place.file == best.place.file && $0.place.page == best.place.page && $0.place.passage == best.place.passage) }
        notes += best.notes
        if !named.isEmpty, !named.contains(best.volume), !others.contains(where: { named.contains($0.volume) }), !best.fold { notes.append("Your draft names “\(volumes[named[0]].title)” near this quote, but Digby found it in “\(best.place.book)”.") }
        else if let page, !best.fold, named.isEmpty || named.contains(best.volume), !best.pages.isEmpty, best.pages.allSatisfy({ Int($0) != nil }), !on(best), !others.contains(where: { $0.volume == best.volume && on($0) }) { notes.append("Your draft says page \(page), but in this copy it's on page\((best.place.page ?? "").contains("-") ? "s" : "") \(best.place.page ?? best.pages[0]).") }
        var uniq: [String] = []; for n in notes where !uniq.contains(n) { uniq.append(n) }
        return QuoteResult(quote: p.display, verdict: best.exact ? (best.machine ? .exactMachineRead : .exact) : .different, best: best.place, others: best.exact ? others.map(\.place) : [], pieces: best.pieces, note: uniq.isEmpty ? nil : uniq.joined(separator: " "))
    }
    /// Is this book named in the text? Short titles such as “The Law” are also ordinary words, so those must be in italics or quote marks.
    static func names(_ title: String, _ near: String) -> Bool {
        let main = title.components(separatedBy: ":")[0].trimmed; guard main.count >= 4 else { return false }
        func flat(_ s: String) -> String { s.replacingOccurrences(of: "’", with: "'").replacing("\\s+", " ") }
        let n = NSRegularExpression.escapedPattern(for: flat(main)); return flat(near).matches(main.wordCount >= 3 ? "(?<![\\p{L}\\p{N}])\(n)(?![\\p{L}\\p{N}])" : "[*_“\"]\(n)[,.]?[*_”\"]") }
    /// A page number given right beside a quote.
    static func page(_ s: String) -> String? { let near = String(s.prefix(100)); let cut = near.firstIndex { "“\"".contains($0) } ?? near.endIndex
        return String(near[..<cut]).groups("(?i)(?<![\\p{L}\\p{N}])(?:pp?\\.|pages?)\\s*(\\d{1,4})(?:\\s*[-–]\\s*\\d+)?").first?[1] }
    static func covers(_ pages: [String], _ p: String) -> Bool { if pages.contains(p) { return true }; let n = pages.compactMap { Int($0) }; guard let x = Int(p), let a = n.min(), let z = n.max() else { return false }; return x >= a && x <= z }
}

/// Reads chapter files back in full when a passage has to be compared or shown, and keeps the recent ones.
final class TextStore: @unchecked Sendable {
    private let owner: QuoteChecker, lock = NSLock(); private var kept: [String: (main: QuoteStream, aside: QuoteStream)] = [:], order: [String] = [], edited: [String: Bool] = [:]
    init(_ o: QuoteChecker) { owner = o }

    func file(_ v: Int, _ f: Int) -> (main: QuoteStream, aside: QuoteStream)? {
        let x = owner.volumes[v].files[f]; lock.lock(); if let k = kept[x.path] { lock.unlock(); return k }; lock.unlock()
        guard let d = try? Data(contentsOf: owner.root.appendingPathComponent(x.path)) else { return nil }
        let s = QuoteScanner(full: true, book: true, page: x.page, machine: x.machine); s.chapter(d); let r = s.finish()
        lock.lock(); if kept[x.path] == nil { kept[x.path] = r; order.append(x.path); if order.count > 80 { kept[order.removeFirst()] = nil } }; lock.unlock(); return r }

    struct Region {
        var words: [QuoteWord], from: [(stream: Int, index: Int)], streams: [QuoteStream], volume: Int, runs: [Int]
        func between(_ a: Int, _ b: Int) -> String { from[a].stream == from[b].stream ? streams[from[a].stream].text(words[a].end, words[b].start) : "" }
        /// The matched words in their whole sentences, with book, chapter and page.
        func place(_ o: QuoteChecker, _ a: Int, _ z: Int, wide: Int = 45) -> QuoteResult.Place {
            let v = o.volumes[volume], run = v.runs[runs[from[a].stream]]; var pages: [String] = []; for k in a...z { if let g = words[k].page, pages.last != g { pages.append(g) } }
            let page = pages.isEmpty ? nil : pages.count == 1 ? pages[0] : "\(pages[0])-\(pages[pages.count - 1])"
            if run.kind == .mark { let m = v.marks[run.item]; let s = streams[from[a].stream]; return .init(book: v.title, author: v.author, chapter: m.chapter, page: m.page, file: "\(v.folder)/my-marks.md", passage: m.label + ": " + s.text(0, s.plain.count).replacing("\\s+", " ").trimmed) }
            let s = streams[from[a].stream], e = streams[from[z].stream]; var i = from[a].index, j = from[z].index
            func ends(_ t: String) -> Bool { t.contains("\n") || t.contains(where: { ".?!".contains($0) }) && t.contains(where: \.isWhitespace) }
            func edge(_ s: QuoteStream, _ k: Int) -> Bool { ends(s.text(s.words[k - 1].end, s.words[k].start)) && s.words[k - 1].cased.count > 1 || (s.words[k].flags ^ s.words[k - 1].flags) & QuoteWord.heading != 0 || s.ids[k - 1] == 0 }
            var n = 0; while i > 0, n < wide, !edge(s, i) { i -= 1; n += 1 }
            n = 0; while j + 1 < e.words.count, n < wide, !edge(e, j + 1) { j += 1; n += 1 }
            var tail = j + 1 < e.words.count ? e.words[j + 1].start : e.plain.count; if tail < e.words[j].end { tail = e.words[j].end }
            var t = ""; if from[a].stream == from[z].stream { t = s.text(s.words[i].start, tail) } else { t = s.text(s.words[i].start, s.plain.count); for k in (from[a].stream + 1)..<max(from[a].stream + 1, from[z].stream) { t += " " + streams[k].text(0, streams[k].plain.count) }; t += " " + e.text(0, tail) }
            // An opening quote mark belongs to the sentence; one that opens the next sentence doesn't.
            if s.words[i].start > 0, let c = s.text(max(0, s.words[i].start - 3), s.words[i].start).last, "“‘\"(".contains(c) { t = String(c) + t }
            t = t.replacing("\\s+", " ").trimmed; while let c = t.last, "“‘(".contains(c) { t.removeLast(); t = t.trimmed }
            return .init(book: v.title, author: v.author, chapter: v.files[run.item].chapter, page: page, file: v.files[run.item].path, passage: t) }
    }

    /// The words between two positions in a book, or nil if its files have changed since the library was read.
    func region(_ vi: Int, _ lo: Int, _ hi: Int) -> Region? {
        let v = owner.volumes[vi]; var r = Region(words: [], from: [], streams: [], volume: vi, runs: []), k = v.run(lo)
        while k < v.runs.count, v.runs[k].at < hi { let run = v.runs[k], next = k + 1 < v.runs.count ? v.runs[k + 1].at : v.ids.count
            let s: QuoteStream; switch run.kind {
            case .main: guard let f = file(vi, run.item) else { return nil }; s = f.main
            case .aside: guard let f = file(vi, run.item) else { return nil }; s = f.aside
            case .mark: let c = QuoteScanner(full: true, book: true); c.loose(v.marks[run.item].text); s = c.finish().main }
            let a = max(lo, run.at) - run.at, b = min(hi, next) - run.at; r.streams.append(s); r.runs.append(k)
            guard s.ids.count + (run.kind == .mark || k + 1 < v.runs.count && v.runs[k + 1].kind != run.kind || k + 1 == v.runs.count ? 1 : 0) >= b else { return nil }
            for i in a..<min(b, s.words.count) { r.words.append(s.words[i]); r.from.append((r.streams.count - 1, i)) }
            k += 1 }
        for i in r.words.indices where i < hi - lo { if v.ids[lo + i] != r.streams[r.from[i].stream].ids[r.from[i].index] { return nil } }
        return r }

    /// Has this chapter file been changed since Digby wrote it?
    func wasEdited(_ path: String, _ vi: Int) -> Bool { lock.lock(); if let e = edited[path] { lock.unlock(); return e }; lock.unlock()
        let v = owner.volumes[vi]; var e = false; if let h = v.made[String(path.dropFirst(v.folder.count + 1))], let d = try? Data(contentsOf: owner.root.appendingPathComponent(path)) { e = Library.hash(d) != h }
        lock.lock(); edited[path] = e; lock.unlock(); return e }
}
