import Foundation
import PDFKit

/// A book as the library folder holds it.
public struct ShelfBook: Identifiable, Hashable {
    public var id: String { folder }
    public var folder: String, report: Report, source: URL, added: Date, hasMarks: Bool, pageLabels: [String] = []
    public var title: String { report.title }
    public static func == (a: ShelfBook, b: ShelfBook) -> Bool { a.folder == b.folder && a.added == b.added && a.hasMarks == b.hasMarks }
    public func hash(into h: inout Hasher) { h.combine(folder) }
}

/// The marks of one book, kept beside my-marks.md so the app can show them without reading the file back.
public struct ShelfMarks: Codable {
    public struct Item: Codable, Identifiable { public var id = 0, mark: Mark, spot: [Double]?, edit: UUID? = nil      // spot: x, y, width, height on the page, 0…1 from the bottom left
        public init(id: Int, mark: Mark, spot: [Double]? = nil) { self.id = id; self.mark = mark; self.spot = spot } }
    public struct Look: Codable, Hashable { public var page: String, why: String }
    public var file = "", corrected: [String: String] = [:], items: [Item] = [], look: [Look] = [], report: MarkReport, readings: [String: String] = [:]
    init(_ s: MarkSet, _ r: MarkReport, _ readings: [String: String], _ path: String) {
        report = r; file = path; self.readings = readings; look = s.look.map { Look(page: $0.page, why: $0.why) }
        items = Self.items(s) }
    static func items(_ s: MarkSet) -> [Item] {
        s.marks.enumerated().map { i, m in let b = m.spot; let v = [b.minX, b.minY, b.width, b.height].map { Double($0) }
            return Item(id: i, mark: m, spot: m.spot.width > 0 && v.allSatisfy { $0.isFinite && abs($0) <= 1.5 } ? v : nil) } }
}

extension Library {
    public func books() -> [ShelfBook] {
        ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []).compactMap { u in
            guard let m = manifest(u) else { return nil }
            let f = u.appendingPathComponent(".digby.json"), d = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            var r = m.report; r.folder = u.lastPathComponent      // the folder may have been renamed in Finder
            return ShelfBook(folder: u.lastPathComponent, report: r, source: URL(fileURLWithPath: m.source), added: d, hasMarks: m.markFiles != nil, pageLabels: m.pageLabels ?? []) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } }
    public func folder(of b: ShelfBook) -> URL { root.appendingPathComponent(b.folder, isDirectory: true) }

    /// The chapters of a book, in order, as its files hold them.
    public func chapters(of b: ShelfBook) -> [(file: String, title: String, pages: String?)] {
        let d = folder(of: b).appendingPathComponent("chapters")
        return ((try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []).filter { $0.hasSuffix(".md") && !$0.contains("(your edits") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { n in
            let head = (FileHandle(forReadingAtPath: d.appendingPathComponent(n).path).map { h in defer { try? h.close() }; return String(decoding: h.readData(ofLength: 4000), as: UTF8.self) }) ?? ""
            func v(_ k: String) -> String? { head.groups("(?m)^\(k): \"(.*)\"$").first.map { $0[1].replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\") } }
            return ("chapters/" + n, v("chapter") ?? n, v("pages")) } }

    public func marks(of b: ShelfBook) -> ShelfMarks? {
        let dir = folder(of: b); guard let d = try? Data(contentsOf: dir.appendingPathComponent(".marks.json")), var m = try? JSONDecoder().decode(ShelfMarks.self, from: d) else { return nil }
        m.items = ShelfMarks.apply((try? edits(dir)) ?? [], to: m.items)
        // The reader's own corrections are in my-marks.md.
        let t = (try? String(contentsOf: dir.appendingPathComponent("my-marks.md"), encoding: .utf8)) ?? ""; var now: [String: String] = [:]
        for g in t.groups("\\(handwriting/([^)]+)\\)\\n  - ([^\\n]*)") { now[g[1].removingPercentEncoding ?? g[1]] = g[2] }
        m.corrected = [:]
        for (p, was) in m.readings { if let y = now[p], y != was { m.corrected[p] = y.replacing("^(Rough reading|Reading):\\s*", "").replacing("\\\\([\\\\*_\\[\\]`<>])", "$1") } }
        return m }

    /// Replaces a rough reading with the reader's own. An empty correction puts the rough one back.
    public func correct(_ picture: String, to text: String, in b: ShelfBook) throws {
        try locked { let dir = folder(of: b), f = dir.appendingPathComponent("my-marks.md"), t = try String(contentsOf: f, encoding: .utf8), key = "(handwriting/\(Self.href(picture)))\n  - "
            guard let a = t.range(of: key), let m = manifest(dir) else { throw BookError("Digby couldn't find that note in my-marks.md.", "The file may have been changed by hand. Collect the marks again.") }
            let end = t[a.upperBound...].firstIndex(of: "\n") ?? t.endIndex, clean = text.replacing("\\s+", " ").trimmed
            let line = clean.isEmpty ? (m.readings?[picture] ?? "Rough reading: none") : "Reading: " + MD.escape(clean)
            try t.replacingCharacters(in: a.upperBound..<end, with: line).write(to: f, atomically: true, encoding: .utf8) } }

    // MARK: What the highlight colors mean

    static let colorStart = "<!-- digby: colors start -->", colorStop = "<!-- digby: colors end -->"
    public func colors() -> [String: String] { (try? Data(contentsOf: root.appendingPathComponent(".digby-colors.json"))).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:] }
    /// Saves the meanings and lists them in INDEX.md, where AI tools look first.
    public func setColors(_ c: [String: String]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try locked { let c = c.mapValues(\.trimmed).filter { !$0.value.isEmpty }; try JSONEncoder().encode(c).write(to: root.appendingPathComponent(".digby-colors.json"), options: .atomic)
            let u = root.appendingPathComponent("INDEX.md"); if !FileManager.default.fileExists(atPath: u.path) { try index() }
            var t = try String(contentsOf: u, encoding: .utf8)
            if let a = t.range(of: Self.colorStart), let z = t.range(of: Self.colorStop), a.lowerBound < z.lowerBound { t.removeSubrange(a.lowerBound..<z.upperBound); t = t.trimmed + "\n" }
            if !c.isEmpty { t += "\n\(Self.colorStart)\n## What the highlight colors mean\n\n" + c.sorted { $0.key < $1.key }.map { "- \($0.key.capitalized): \($0.value.replacing("\\s+", " "))\n" }.joined() + "\(Self.colorStop)\n" }
            try t.write(to: u, atomically: true, encoding: .utf8) } }

    /// Moves a book's folder to the Trash and updates the list. The original file isn't touched.
    public func trash(_ b: ShelfBook) throws { try FileManager.default.trashItem(at: folder(of: b), resultingItemURL: nil); try locked { try index() } }
}

/// A quick look at a file before converting it.
public struct Peek {
    public enum Quality { case best, good, check, no }
    public var title = "", author = "", kind = "", length = "", note = "", quality = Quality.good, marked = false, scanned = false, isPDF = false
}

extension Peek {
    public init(_ u: URL) {
        title = u.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: " "); let x = u.pathExtension.lowercased()
        let size = (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0; length = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        switch x {
        case "epub": kind = "EPUB"; quality = .best; note = "Best results: chapters, notes and pictures all come across."
        case "docx": kind = "Word"; quality = .best; note = "Best results. Word files have no fixed pages, so quotes are cited by chapter."
        case "mobi", "azw3", "azw", "prc": kind = "Kindle (\(x.uppercased()))"; note = "Good results, unless the book is copy-protected."
        case "kfx", "kpf": kind = "Kindle KFX"; quality = .no; note = "Digby can't open KFX. Use an EPUB, a PDF or your own manuscript."
        case "pdf": isPDF = true; kind = "PDF"
            guard let d = PDFDocument(url: u) else { quality = .no; note = "This PDF won't open. It may be damaged or only partly downloaded."; return }
            if d.isLocked { quality = .no; note = "This PDF needs a password. Open it in Preview and export a copy without one."; return }
            let n = d.pageCount; length = "\(n) page\(n == 1 ? "" : "s")"
            if let t = (d.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)?.trimmed, t.count > 3, !PDFReader.placeholder(t) { title = t }
            if let a = (d.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String)?.trimmed { author = a }
            let look = Set(stride(from: 0, to: n, by: max(1, n / 12))); let empty = look.filter { (d.page(at: $0)?.string ?? "").trimmed.count < 40 }.count
            scanned = empty * 2 > look.count; marked = (0..<n).contains { d.page(at: $0)?.annotations.contains(where: Strokes.isMark) ?? false }
            if scanned { quality = .check; note = "The pages are pictures, so Digby reads the words by machine. Allow a second or so for each page, and check what you quote." }
            else { note = "Usually good. Complex layouts and tables need checking." }
        case "txt", "text", "md", "markdown", "html", "htm", "xhtml", "rtf", "rtfd", "doc", "odt": kind = ["txt": "Text", "text": "Text", "md": "Markdown", "markdown": "Markdown", "rtf": "RTF", "rtfd": "RTF", "doc": "Word (older)", "odt": "OpenDocument"][x] ?? "Web page"; note = "Good results, with simple formatting."
        default: kind = x.uppercased(); quality = .no; note = "Digby doesn't read this kind of file." }
        if quality != .no, size == 0, x != "rtfd" { quality = .no; note = "This file is empty. It may not have finished downloading." }
    }
}
