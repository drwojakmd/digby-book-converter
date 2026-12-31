import Foundation
import CryptoKit

/// Writes books into the library folder. It only ever replaces files it made itself.
public struct Library {
    public let root: URL
    public init(_ root: URL) { self.root = root }
    struct Manifest: Codable { var version = 1; var source: String; var files: [String: String]; var report: Report
        var markFiles: [String: String]? = nil, readings: [String: String]? = nil, marksFrom: String? = nil, pageLabels: [String]? = nil }
    private var fm: FileManager { .default }

    public static func slug(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "’", with: "").replacingOccurrences(of: "'", with: "").applyingTransform(.stripDiacritics, reverse: false) ?? s
        let o = String(t.lowercased().replacing("[^\\p{L}\\p{N}]+", "-").trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(60)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return o.isEmpty ? "text" : o
    }
    static func folderName(_ s: String) -> String {
        let t = String(s.replacing("[/\\\\:*?\"<>|\\x{00}-\\x{1F}]+", " ").replacing("\\s+", " ").trimmed.prefix(90)).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return t.isEmpty ? "Untitled" : t
    }
    static func hash(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
    static func quote(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
    static func href(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~/")) ?? s }

    func manifest(_ dir: URL) -> Manifest? { (try? Data(contentsOf: dir.appendingPathComponent(".digby.json"))).flatMap { try? JSONDecoder().decode(Manifest.self, from: $0) } }

    /// The folder for a book: the same one each time for the same source, and never one Digby didn't make.
    private func folder(_ title: String, _ source: URL) -> URL {
        let base = Self.folderName(title); var n = base, c = 2
        while true { let u = root.appendingPathComponent(n, isDirectory: true)
            if !fm.fileExists(atPath: u.path) || manifest(u)?.source == source.path { return u }
            n = "\(base) (\(c))"; c += 1 }
    }

    public func write(_ b: Book, source: URL) throws -> Report {
        try fm.createDirectory(at: root, withIntermediateDirectories: true); return try locked { try put(b, source) } }
    /// One writer at a time, so two conversions can't leave a book out of INDEX.md or claim the same folder.
    func locked<T>(_ work: () throws -> T) throws -> T {
        let f = open(root.appendingPathComponent(".digby.lock").path, O_CREAT | O_RDWR, 0o644); if f >= 0 { flock(f, LOCK_EX) }
        defer { if f >= 0 { flock(f, LOCK_UN); close(f) } }; return try work() }
    private func put(_ b: Book, _ source: URL) throws -> Report {
        let d = b.draft, dir = folder(d.title, source), was = manifest(dir), old = was?.files ?? [:]
        var files: [(String, Data)] = [], r = Report()
        let author = d.authors.joined(separator: ", ")
        r.title = d.title; r.author = author; r.source = source.lastPathComponent; r.format = d.format; r.folder = dir.lastPathComponent
        r.chapters = b.chapters.count; r.pictures = d.images.count; r.picturesWithText = b.machineText.count; r.pages = d.pageCount; r.warnings = d.warnings; r.facts = d.facts
        let width = max(2, String(b.chapters.count).count); var list: [String] = []
        for (i, c) in b.chapters.enumerated() {
            let name = "chapters/" + String(repeating: "0", count: max(0, width - String(i + 1).count)) + "\(i + 1)-\(Self.slug(c.title)).md"
            var h = "---\nbook: \(Self.quote(d.title))\n"; if !author.isEmpty { h += "author: \(Self.quote(author))\n" }; h += "chapter: \(Self.quote(c.title))\n"
            if let p = c.pages { h += "pages: \(Self.quote(p.0 == p.1 ? p.0 : "\(p.0)-\(p.1)"))\n" }
            let t = h + "---\n\n# \(c.title)\n\n" + Markdown.render(c, d.rawMarkdown, b.machineText)
            r.words += c.blocks.reduce(0) { $0 + MD.plain($1.text).wordCount }; r.notes += c.notes.count
            files.append((name, Data(t.utf8)))
            list.append("\(i + 1). [\(c.title.replacing("([\\[\\]])", "\\\\$1"))](\(Self.href(name)))" + (c.pages.map { $0.0 == $0.1 ? " (p. \($0.0))" : " (pp. \($0.0)-\($0.1))" } ?? "")) }
        for (n, x) in d.images { files.append(("images/" + n, x)) }
        var m = "# \(d.title)\n\n"; if !author.isEmpty { m += "- Author: \(author)\n" }; if !d.year.isEmpty { m += "- Year in file: \(d.year)\n" }
        m += "- Converted from: \(source.lastPathComponent) (\(d.format)\(d.pageCount.map { ", \($0) page\($0 == 1 ? "" : "s")" } ?? ""))\n- Contents: \(r.headline)\n\(was?.markFiles == nil ? "" : Self.marksLine)\n## Chapters\n\n" + list.joined(separator: "\n")
        m += "\n\n## Check before quoting\n\n" + (d.warnings + (r.picturesWithText > 0 ? ["Words under a picture were read by machine. Compare them with the picture before quoting."] : [])).map { "- \($0)\n" }.joined()
        m += (d.hasPrintedPages || d.format == "PDF") ? "- `<!-- p. 12 -->` marks where page 12 starts.\n" : "- This book has no page numbers in the file, so cite the chapter.\n"
        if !d.facts.isEmpty { m += "\n## About this conversion\n\n" + d.facts.map { "- \($0)\n" }.joined() }
        files.append(("book.md", Data(m.utf8)))

        let new = Dictionary(files.map { ($0.0, Self.hash($0.1)) }) { a, _ in a }
        let saved = try replace(files, old: old, new: new, in: dir)
        if !saved.isEmpty { r.warnings.append("You had edited \(saved.count) file\(saved.count == 1 ? "" : "s"). Your version\(saved.count == 1 ? " is" : "s are") kept as \(saved.joined(separator: ", ")).") }
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(Manifest(source: source.path, files: new, report: r, markFiles: was?.markFiles, readings: was?.readings, marksFrom: was?.marksFrom, pageLabels: d.pageLabels.isEmpty ? nil : d.pageLabels)).write(to: dir.appendingPathComponent(".digby.json"), options: .atomic)
        try index(); return r
    }

    /// Puts new files in place of old ones. A file the user changed is set aside under a new name, never lost.
    private func replace(_ files: [(String, Data)], old: [String: String], new: [String: String], in dir: URL) throws -> [String] {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true); var saved: [String] = []
        func aside(_ n: String) throws { let u = dir.appendingPathComponent(n) as NSURL; let ext = u.pathExtension ?? "", b = u.deletingPathExtension!.path; var t = "\(b) (your edits).\(ext)", c = 2
            while fm.fileExists(atPath: t) { t = "\(b) (your edits \(c)).\(ext)"; c += 1 }
            try fm.moveItem(atPath: u.path!, toPath: t); saved.append((t as NSString).lastPathComponent) }
        for n in Set(old.keys).union(new.keys) { let u = dir.appendingPathComponent(n); guard let x = try? Data(contentsOf: u) else { continue }; let now = Self.hash(x)
            if now == new[n] { continue }
            if now == old[n] { try fm.removeItem(at: u) } else { try aside(n) } }
        for (n, x) in files { let u = dir.appendingPathComponent(n); if fm.fileExists(atPath: u.path) { continue }
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try x.write(to: u, options: .atomic) }
        return saved.sorted()
    }

    static let marksLine = "- Marks: the reader's highlights, underlines and handwriting are in [my-marks.md](my-marks.md)\n"

    // MARK: Marks

    /// Writes my-marks.md and the handwriting pictures into the book's folder.
    public func write(_ s: MarkSet, into r: Report, marked: URL? = nil) throws -> MarkReport { try locked { try put(s, r, marked) } }
    func put(_ given: MarkSet, _ r: Report, _ marked: URL?) throws -> MarkReport {
        // What Digby found is saved as it is; what the reader changed is applied to everything people read.
        var s = given; let raw = ShelfMarks.items(given); s.marks = ShelfMarks.apply(try edits(root.appendingPathComponent(r.folder, isDirectory: true)), to: raw).map { var m = $0.mark; if let p = $0.spot { m.spot = CGRect(x: p[0], y: p[1], width: p[2], height: p[3]) }; return m }
        let dir = root.appendingPathComponent(r.folder, isDirectory: true); guard var m = manifest(dir) else { throw BookError("Digby couldn't find that book in the library.", "Convert the book first.") }
        // Page mark → chapter file, so each mark can point at its place in the text.
        var place: [String: String] = [:]
        for n in m.files.keys.sorted() where n.hasPrefix("chapters/") { for g in ((try? String(contentsOf: dir.appendingPathComponent(n), encoding: .utf8)) ?? "").groups("<!-- p\\. ([^,>]+?)(?:,[^>]*)? -->") where place[g[1]] == nil { place[g[1]] = n } }
        // Readings the user corrected stay, even if a picture's name has changed since.
        let file = dir.appendingPathComponent("my-marks.md"), now = (try? String(contentsOf: file, encoding: .utf8)) ?? ""; var mine: [String: String] = [:]
        for g in now.groups("\\(handwriting/([^)]+)\\)\\n  - ([^\\n]*)") { let name = g[1].removingPercentEncoding ?? g[1]; if let old = m.readings?[name], old != g[2], let x = try? Data(contentsOf: dir.appendingPathComponent("handwriting/" + name)) { mine[Self.hash(x)] = g[2].replacing("^(Rough reading|Reading):\\s*", "") } }
        var o = "# My marks: \(r.title)\n\n- Marked file: \(s.source)\n- Highlighted, underlined and circled words are the book's own text.\n- A rough reading is the Mac's guess at handwriting, and is often wrong. Look at the picture. To correct one, change its line to “Reading: …” and Digby will keep it.\n", page = "", sheet = 0, readings: [String: String] = [:], kept = 0
        for x in s.marks.enumerated().sorted(by: { ($0.element.sheet, $0.offset) < ($1.element.sheet, $1.offset) }).map(\.element) {
            if x.page != page || x.sheet != sheet { page = x.page; sheet = x.sheet; o += "\n## \(page.hasPrefix("file page") || page.hasPrefix("location") || page == "unknown" ? page.prefix(1).uppercased() + page.dropFirst() : "Page \(page)")" + (place[page].map { " ([text](\(Self.href($0))))" } ?? "") + "\n\n" }
            let t = MD.escape(x.text), read = x.machineRead ? " (machine-read)" : ""
            switch x.kind {
            case .highlight: o += "- **Highlight, \(x.color ?? "yellow")\(read):** \(t)\n"
            case .underline: o += "- **Underlined\(read):** \(t)\n"
            case .struck: o += "- **Crossed out\(read):** \(t)\n"
            case .circle: o += "- **Circled\(read):** \(t)\n"
            case .side: o += "- **Line beside\(read):** \(t)\n"
            case .comment: o += "- **Typed note:** \(MD.escape(x.reading ?? ""))" + (x.beside.isEmpty ? "" : " (beside “\(MD.escape(x.beside))”)") + "\n"
            case .note, .symbol:
                guard let p = x.picture, let d = s.pictures[p] else { continue }
                o += "- **\(x.kind == .note ? "Handwritten note" : "Symbol")**" + (x.beside.isEmpty ? "" : " beside “\(MD.escape(x.beside))”") + ": ![Handwriting](handwriting/\(Self.href(p)))\n"
                if x.kind == .note { let line = "Rough reading: " + (x.reading.map { MD.escape($0.replacing("\\s+", " ")) } ?? "none"); readings[p] = line
                    if let y = mine[Self.hash(d)] { o += "  - Reading: \(y)\n"; kept += 1 } else { o += "  - \(line)\n" } } }
            if x.kind != .comment, x.kind != .note, let y = x.reading { o += "  - Typed note: \(MD.escape(y))\n" } }
        if !s.look.isEmpty { o += "\n## Pages to look at\n\n" + s.look.map { "- \($0.page): \($0.why)\n" }.joined() }
        let notes = s.warnings + s.facts; if !notes.isEmpty { o += "\n## About these marks\n\n" + notes.map { "- \($0)\n" }.joined() }

        var files = [("my-marks.md", Data(o.utf8))]; for (n, d) in s.pictures { files.append(("handwriting/" + n, d)) }
        let new = Dictionary(files.map { ($0.0, Self.hash($0.1)) }) { a, _ in a }; var rep = MarkReport(s, r); rep.corrected = kept
        rep.saved = try replace(files, old: m.markFiles ?? [:], new: new, in: dir)
        if !rep.saved.isEmpty { rep.warnings.append("You had edited \(rep.saved.joined(separator: ", ")). Your version is kept beside the new one.") }
        // Mention the marks in book.md, unless the user has changed that file.
        let bk = dir.appendingPathComponent("book.md"); if let t = try? String(contentsOf: bk, encoding: .utf8), !t.contains("(my-marks.md)"), Self.hash(Data(t.utf8)) == m.files["book.md"], let c = t.range(of: "\n## Chapters") { let u = t.replacingCharacters(in: c, with: Self.marksLine + "\n## Chapters"); try u.write(to: bk, atomically: true, encoding: .utf8); m.files["book.md"] = Self.hash(Data(u.utf8)) }
        try JSONEncoder().encode(ShelfMarks(given, rep, readings, marked?.standardizedFileURL.path ?? "")).write(to: dir.appendingPathComponent(".marks.json"), options: .atomic)
        m.markFiles = new; m.readings = readings; m.marksFrom = s.source; let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; try e.encode(m).write(to: dir.appendingPathComponent(".digby.json"), options: .atomic)
        return rep
    }

    static let start = "<!-- digby: books start -->", stop = "<!-- digby: books end -->"
    /// INDEX.md lists every book. Only the list between the two markers is rewritten; the rest is the user's.
    func index() throws {
        let u = root.appendingPathComponent("INDEX.md")
        let books = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []).compactMap { u in manifest(u).map { (u.lastPathComponent, $0.report) } }.sorted { $0.1.title.localizedStandardCompare($1.1.title) == .orderedAscending }
        func cell(_ s: String) -> String { s.replacingOccurrences(of: "|", with: "\\|") }
        let rows = books.map { "| [\(cell($0.1.title))](\(Self.href($0.0))/book.md) | \(cell($0.1.author)) | \($0.1.chapters) | \($0.1.words) |" }
        let list = ([Self.start, "| Book | Author | Chapters | Words |", "|---|---|---|---|"] + rows + [Self.stop]).joined(separator: "\n")
        if let t = try? String(contentsOf: u, encoding: .utf8) {
            guard let a = t.range(of: Self.start), let z = t.range(of: Self.stop), a.lowerBound < z.lowerBound else {
                try (t.trimmed + "\n\n" + list + "\n").write(to: u, atomically: true, encoding: .utf8); return }
            try (t[..<a.lowerBound] + list + t[z.upperBound...]).write(to: u, atomically: true, encoding: .utf8); return }
        try """
        # Library

        Start here. Open a book's `book.md` for its chapters, then read only the chapters you need.

        \(list)

        ## Rules for AI tools

        1. Quote only words that appear in a chapter file, and give the book and the page or chapter.
        2. Text marked "machine-read" came from a picture. Compare it with the picture before quoting it.
        3. A book saying something doesn't make it true. Check its source before stating it as fact.
        4. Put your own notes in the book's `notes.md`. Digby never changes that file.

        """.write(to: u, atomically: true, encoding: .utf8)
    }
}

enum Markdown {
    static func render(_ c: Chapter, _ raw: Bool, _ machine: [String: String]) -> String {
        var o: [String] = [], wasItem = false
        for b in c.blocks {
            var item = false; let s: String
            switch b {
            case .heading(let l, let t): s = String(repeating: "#", count: l) + " " + t
            case .para(let t): s = guardStart(t)
            case .item(let t, let d, let n): item = true; s = String(repeating: "    ", count: d) + (n.map { "\($0). " } ?? "- ") + t.replacingOccurrences(of: "\n", with: "\n" + String(repeating: "    ", count: d + 1))
            case .quote(let t): s = "> " + t.replacingOccurrences(of: "\n", with: "\n> ")
            case .code(let t): s = raw ? t.trimmingCharacters(in: .newlines) : "```\n\(t)\n```"
            case .table(let r):
                let w = r.map(\.count).max() ?? 1; func row(_ x: [String]) -> String { "| " + (0..<w).map { $0 < x.count ? x[$0].replacingOccurrences(of: "|", with: "\\|").replacing("\\s*\\n", " ") : "" }.joined(separator: " | ") + " |" }
                s = ([row(r[0]), "|" + String(repeating: "---|", count: w)] + r.dropFirst().map(row)).joined(separator: "\n")
            case .image(let n, let a, let cap):
                let alt = MD.plain(cap.isEmpty ? a : cap).replacing("[\\[\\]\\n]", " ").trimmed
                s = "![\(alt.isEmpty ? "Picture" : alt)](../images/\(Library.href(n)))" + (machine[n].map { "\n\n> **Text in picture (machine-read):** \($0)" } ?? "") + (cap.isEmpty ? "" : "\n\nCaption: \(cap)")
            case .page(let p, let m): s = "<!-- p. \(p)\(m ? ", machine-read" : "") -->"
            case .rule: s = "---" }
            if item && wasItem { o[o.count - 1] += "\n" + s } else { o.append(s) }
            wasItem = item }
        for (l, t) in c.notes { o.append("[^\(l)]: \(t.replacing("\\s*\\n\\s*", " "))") }
        return o.joined(separator: "\n\n") + "\n"
    }
    /// Stops ordinary sentences such as "1984. A year…" turning into lists or headings.
    private static func guardStart(_ t: String) -> String { t.replacing("^(#{1,6} |[-+>] |={3,}$|-{3,}$)", "\\\\$1").replacing("^(\\d+)([.)]) ", "$1\\\\$2 ") }
}

public struct MarkReport: Codable {
    public var title = "", folder = "", source = "", pages = 0, highlights = 0, underlines = 0, circles = 0, sides = 0, notes = 0, symbols = 0, comments = 0, corrected = 0
    public var look: [String] = [], warnings: [String] = [], facts: [String] = [], saved: [String] = []
    init(_ s: MarkSet, _ r: Report) { title = r.title; folder = r.folder; source = s.source; pages = Set(s.marks.map(\.sheet)).count; warnings = s.warnings; facts = s.facts; look = s.look.map { "\($0.page): \($0.why)" }
        func n(_ k: Mark.Kind...) -> Int { s.marks.filter { k.contains($0.kind) }.count }; highlights = n(.highlight); underlines = n(.underline); circles = n(.circle); sides = n(.side); notes = n(.note); symbols = n(.symbol); comments = n(.comment) }
    public var headline: String { func c(_ n: Int, _ s: String) -> String? { n == 0 ? nil : "\(n) \(s)\(n == 1 ? "" : "s")" }
        let p = [c(highlights, "highlight"), c(underlines, "underline"), c(circles, "circled passage"), c(sides, "line") .map { $0 + " in the margin" }, c(notes, "handwritten note"), c(symbols, "symbol"), c(comments, "typed note")].compactMap { $0 }
        return p.isEmpty ? "No marks found." : p.joined(separator: ", ") + " on \(pages) page\(pages == 1 ? "" : "s")." } }
