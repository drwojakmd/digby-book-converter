import Foundation

/// A change the reader made to the marks Digby found. Kept apart from the marks themselves, so collecting them again can't lose it.
public struct MarkEdit: Codable, Identifiable {
    public var id = UUID()
    public var was: Mark?, wasSpot: [Double]?     // the mark Digby found; nil for one the reader added
    public var now: Mark?                         // what it should be; nil when the reader removed it
    public init(was: Mark?, spot: [Double]? = nil, now: Mark?) { self.was = was; wasSpot = spot; self.now = now }

    /// Is this the mark the edit was about? Collecting again can move a mark a little or change a word at its edge.
    func fits(_ m: Mark, _ spot: [Double]?) -> Bool {
        guard let w = was, w.sheet == m.sheet, w.page == m.page || w.sheet > 0 else { return false }
        if w.text.isEmpty != m.text.isEmpty { return false }
        if w.text.isEmpty { guard let a = wasSpot, let b = spot, a.count == 4, b.count == 4 else { return w.reading == m.reading && w.beside == m.beside && w.kind == m.kind }
            let x = max(0, min(a[0] + a[2], b[0] + b[2]) - max(a[0], b[0])), y = max(0, min(a[1] + a[3], b[1] + b[3]) - max(a[1], b[1])); return x * y > 0.5 * min(a[2] * a[3], b[2] * b[3]) }
        guard w.kind == m.kind else { return false }; let a = w.text.skeleton, b = m.text.skeleton; if a == b { return true }
        let s = a.count < b.count ? a : b, l = a.count < b.count ? b : a; return s.count > 6 && l.contains(s) && Double(s.count) > 0.6 * Double(l.count) }
}

extension ShelfMarks {
    /// The marks with the reader's changes applied. `raw` is each item's place in `found`, or nil for one the reader added.
    static func apply(_ edits: [MarkEdit], to found: [Item]) -> [Item] {
        var used = Set<UUID>(), out: [Item] = []
        for i in found {
            guard let e = edits.first(where: { !used.contains($0.id) && $0.fits(i.mark, i.spot) }) else { out.append(i); continue }
            used.insert(e.id); guard var n = e.now else { continue }
            n.picture = i.mark.picture; n.sheet = i.mark.sheet; n.page = i.mark.page; n.top = i.mark.top; var x = Item(id: i.id, mark: n, spot: i.spot); x.edit = e.id; out.append(x) }
        // Marks the reader added, and changed ones whose original wasn't found this time.
        for e in edits where !used.contains(e.id) { guard let n = e.now, n.picture == nil else { continue }; var x = Item(id: 1_000_000 + out.count, mark: n); x.edit = e.id; out.append(x) }
        return out.enumerated().sorted { ($0.element.mark.sheet, $0.element.mark.sheet == 0 ? (Int($0.element.mark.page) ?? 0) : 0, $0.offset) < ($1.element.mark.sheet, $1.element.mark.sheet == 0 ? (Int($1.element.mark.page) ?? 0) : 0, $1.offset) }.map(\.element) }
}

extension Library {
    /// The reader's changes. If the file is there but can't be read, this throws, so nothing is ever saved over it.
    func edits(_ dir: URL) throws -> [MarkEdit] { try saved(dir.appendingPathComponent(".mark-edits.json"), [MarkEdit].self) ?? [] }
    func found(_ dir: URL) throws -> ShelfMarks? { try saved(dir.appendingPathComponent(".marks.json"), ShelfMarks.self) }
    private func saved<T: Decodable>(_ u: URL, _ t: T.Type) throws -> T? {
        guard FileManager.default.fileExists(atPath: u.path) else { return nil }
        guard let d = try? Data(contentsOf: u), let v = try? JSONDecoder().decode(t, from: d) else { throw BookError("Digby can't read the marks saved for this book, so it changed nothing.", "They may come from a newer version of Digby, or be damaged. Your my-marks.md is still in the book's folder.") }
        return v }

    /// Changes, removes or adds a mark, then writes my-marks.md again. `now` nil removes the mark. `item` nil adds one.
    public func edit(_ item: ShelfMarks.Item?, to now: Mark?, in b: ShelfBook) throws {
        try locked { let dir = folder(of: b); var all = try edits(dir)
            if let id = item?.edit, let k = all.firstIndex(where: { $0.id == id }) { if now == nil && all[k].was == nil { all.remove(at: k) } else { all[k].now = now } }
            else if let i = item { all.append(MarkEdit(was: i.mark, spot: i.spot, now: now)) } else if let now { all.append(MarkEdit(was: nil, now: now)) }
            try save(all, dir, b) } }
    /// Puts a mark back the way Digby found it.
    public func undoEdits(in b: ShelfBook, _ which: UUID? = nil) throws { try locked { let dir = folder(of: b); try save(which == nil ? [] : try edits(dir).filter { $0.id != which }, dir, b) } }
    /// Adds many marks at once, leaving out any that are already there.
    @discardableResult public func add(_ marks: [Mark], to b: ShelfBook, from source: String) throws -> Int {
        try locked { let dir = folder(of: b); var all = try edits(dir); func key(_ m: Mark) -> String { "\(m.text.isEmpty ? (m.reading ?? "").skeleton : m.text.skeleton)|\(m.text.isEmpty)" }
            var have = Set((try found(dir)?.items.map(\.mark) ?? []).map(key)); for e in all { if let w = e.was { have.insert(key(w)) }; if let n = e.now { have.insert(key(n)) } }
            var n = 0; for m in marks where have.insert(key(m)).inserted { all.append(MarkEdit(was: nil, now: m)); n += 1 }
            if n > 0 { try save(all, dir, b, source) }; return n } }

    private func save(_ all: [MarkEdit], _ dir: URL, _ b: ShelfBook, _ source: String = "") throws {
        guard let m = manifest(dir) else { throw BookError("Digby couldn't find that book in the library.", "Convert the book first.") }
        let f = try found(dir)
        if f == nil, m.marksFrom != nil, FileManager.default.fileExists(atPath: dir.appendingPathComponent("my-marks.md").path), !all.isEmpty { throw BookError("These marks were collected by an earlier version of Digby.", "Add the marked PDF again first. Then you can change them.") }
        var s = MarkSet(book: Book(draft: Draft(), chapters: [])); s.source = m.marksFrom ?? source
        if let f { s.marks = f.items.map { var x = $0.mark; if let p = $0.spot { x.spot = CGRect(x: p[0], y: p[1], width: p[2], height: p[3]) }; return x }; s.look = f.look.map { ($0.page, $0.why) }; s.warnings = f.report.warnings; s.facts = f.report.facts
            for x in f.items { if let p = x.mark.picture, let d = try? Data(contentsOf: dir.appendingPathComponent("handwriting/" + p)) { s.pictures[p] = d } } }
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; try e.encode(all).write(to: dir.appendingPathComponent(".mark-edits.json"), options: .atomic)
        var r = m.report; r.folder = dir.lastPathComponent; _ = try put(s, r, f.flatMap { $0.file.isEmpty ? nil : URL(fileURLWithPath: $0.file) }) }
}

/// Highlights saved by a Kindle in "My Clippings.txt".
public struct Clippings {
    public struct Book: Identifiable { public var id: String { title + author }; public var title: String, author: String, marks: [Mark] }
    public static func read(_ u: URL) throws -> [Book] {
        guard let d = try? Data(contentsOf: u) else { throw BookError("Digby can't open this file.", "Check that it's still there.") }
        return try parse(String(data: d, encoding: .utf8) ?? String(decoding: d, as: UTF8.self)) }
    static func parse(_ raw: String) throws -> [Book] {
        let t = raw.replacingOccurrences(of: "\u{FEFF}", with: "").replacingOccurrences(of: "\r\n", with: "\n"); guard t.contains("\n==========") else { throw BookError("This doesn't look like a Kindle clippings file.", "On the Kindle, it's called “My Clippings.txt” and sits in the documents folder.") }
        var out: [Book] = [], place: [String: Int] = [:], spots: [String: (Int, ClosedRange<Int>)] = [:]
        for part in t.components(separatedBy: "\n==========") {
            let l = part.trimmingCharacters(in: .newlines).components(separatedBy: "\n"); guard l.count >= 2, l[1].hasPrefix("- ") else { continue }
            let body = l.dropFirst(2).joined(separator: "\n").trimmed, info = l[1].lowercased(); if body.isEmpty || info.contains("bookmark") { continue }
            if body.contains("clipping limit") { continue }
            var title = l[0].trimmed, author = ""; if let g = title.groups("^(.*\\S)\\s*\\(([^()]*(?:\\([^()]*\\)[^()]*)*)\\)$").first { title = g[1]; author = g[2] }
            if let c = author.firstIndex(of: ","), author.filter({ $0 == "," }).count == 1 { author = author[author.index(after: c)...].trimmingCharacters(in: .whitespaces) + " " + author[..<c] }
            let note = info.contains("note") && !info.contains("highlight"), page = info.groups("page ([0-9ivxlc]+)").first?[1], loc = info.groups("location ([0-9]+)(?:-([0-9]+))?").first
            var m = Mark(kind: note ? .comment : .highlight); m.page = page ?? loc.map { "location \($0[1])" } ?? "unknown"; if note { m.reading = body } else { m.text = body.replacing("\\s+", " "); m.color = "yellow" }
            let k = title + "|" + author; let i = place[k] ?? { out.append(Book(title: title, author: author, marks: [])); place[k] = out.count - 1; return out.count - 1 }()
            // The Kindle keeps every version of a highlight you adjusted. The newest one wins.
            if !note, let g = loc, let a = Int(g[1]) { let r = a...max(a, Int(g[2]) ?? a); if let old = spots[k], old.0 < out[i].marks.count, old.1.overlaps(r) { let was = out[i].marks[old.0].text.skeleton, new = m.text.skeleton; if was.contains(new) || new.contains(was) { out[i].marks[old.0] = m; spots[k] = (old.0, r); continue } }; spots[k] = (out[i].marks.count, r) }
            out[i].marks.append(m) }
        guard !out.isEmpty else { throw BookError("There are no highlights or notes in this file.", "Bookmarks on their own are skipped.") }
        return out }
    /// The library book a set of clippings belongs to, if one clearly matches.
    public static func match(_ c: Book, in books: [ShelfBook]) -> ShelfBook? {
        func core(_ s: String) -> String { s.components(separatedBy: CharacterSet(charactersIn: ":(")).first.map { $0.skeleton }.flatMap { $0.isEmpty ? nil : $0 } ?? s.skeleton }
        return books.first { $0.title.skeleton == c.title.skeleton } ?? { let k = core(c.title), f = books.filter { core($0.title) == k && ($0.report.author.isEmpty || c.author.isEmpty || !Set($0.report.author.lowercased().split { !$0.isLetter }).isDisjoint(with: c.author.lowercased().split { !$0.isLetter }.filter { $0.count > 2 })) }; return f.count == 1 ? f[0] : nil }() }
}

extension Mark {
    public init(of k: Kind) { self.init(kind: k) }
    /// Marks saved by an earlier version may lack newer details. They must still open.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self); self.init(kind: try c.decode(Kind.self, forKey: .kind))
        page = try c.decodeIfPresent(String.self, forKey: .page) ?? ""; sheet = try c.decodeIfPresent(Int.self, forKey: .sheet) ?? 0; color = try c.decodeIfPresent(String.self, forKey: .color); text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        beside = try c.decodeIfPresent(String.self, forKey: .beside) ?? ""; picture = try c.decodeIfPresent(String.self, forKey: .picture); reading = try c.decodeIfPresent(String.self, forKey: .reading)
        machineRead = try c.decodeIfPresent(Bool.self, forKey: .machineRead) ?? false; spot = try c.decodeIfPresent(CGRect.self, forKey: .spot) ?? .zero }
}
