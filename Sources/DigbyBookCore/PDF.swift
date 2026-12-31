import PDFKit
import AppKit

/// PDFs hold positioned letters, not paragraphs. This rebuilds the reading order from type size and position.
final class PDFReader {
    struct Run { var text: String, size: Double, bold: Bool, italic: Bool }
    struct Line { var runs: [Run], box: CGRect, page: Int; var mark = ""; var cells: [(x0: Double, x1: Double, number: Bool)] = []
        var text: String { runs.map(\.text).joined() }
        var size: Double { var c: [Double: Int] = [:]; for r in runs { c[r.size, default: 0] += r.text.trimmed.count }; return c.max { ($0.value, $0.key) < ($1.value, $1.key) }?.key ?? 0 }
        var bold: Bool { let r = runs.filter { !$0.text.trimmed.isEmpty }; return !r.isEmpty && r.allSatisfy(\.bold) } }
    private struct Figure { let box: CGRect, page: Int, name: String }
    private struct PageInfo { var lines: [Line] = []; var label: String?; var machine = false; var figs: [Figure] = []; var bounds = CGRect.zero }

    static func read(_ url: URL, progress: (String) -> Void = { _ in }) throws -> Draft { try PDFReader().run(url, progress) }

    private var pages: [PageInfo] = [], d = Draft(), body = 0.0, vocab: [String: Int] = [:], kept: [(Int, String)] = [], dropped = Set<String>()

    /// Titles that layout programs leave behind, such as “HS44-2H.vp” or “Untitled-1”.
    static func placeholder(_ t: String) -> Bool { t.lowercased().matches("\\.(indd|indb|docx?|qxd|pdf|tex|pmd|p65|vp|fm|rtf|txt|dvi|ps|eps|wpd|pages)$|^untitled|^microsoft word") }
    private func run(_ url: URL, _ progress: (String) -> Void) throws -> Draft {
        guard let doc = PDFDocument(url: url) else { throw BookError("Digby couldn't open this PDF.", "It may be damaged. Try opening it in Preview and exporting it again.") }
        if doc.isLocked { throw BookError("This PDF needs a password.", "Open it in Preview, enter the password, then export a copy without one.") }
        let n = doc.pageCount; guard n > 0 else { throw BookError("This PDF has no pages.", "Try a different copy.") }
        d.format = "PDF"; d.pageCount = n
        let at = doc.documentAttributes ?? [:]
        d.title = (at[PDFDocumentAttribute.titleAttribute] as? String ?? "").trimmed; d.authors = [at[PDFDocumentAttribute.authorAttribute] as? String ?? ""].filter { !$0.trimmed.isEmpty }
        if Self.placeholder(d.title) { d.title = "" }
        d.year = (at[PDFDocumentAttribute.creationDateAttribute] as? Date).map { String(Calendar.current.component(.year, from: $0)) } ?? ""

        // 1. Text and pictures on each page.
        var scans: [(Int, CGImage)] = [], textScans = 0
        func readScans() {
            guard !scans.isEmpty else { return }
            for ((i, _), l) in zip(scans, OCR.map(scans.map(\.1)) { OCR.lines($0) }) { ocrPage(i, l) }
            scans = [] }
        for i in 0..<n { autoreleasepool {
            guard let p = doc.page(at: i) else { pages.append(PageInfo()); return }
            var info = PageInfo(); info.bounds = p.bounds(for: .cropBox); info.lines = lines(p, i)
            let boxes = PDFImages.find(p).map { $0.intersection(info.bounds) }.filter { !$0.isNull }
            let area = info.bounds.width * info.bounds.height
            let full = boxes.contains { $0.width * $0.height > area * 0.8 } || boxes.count > 3 && boxes.reduce(0) { $0 + $1.width * $1.height } > area * 0.8
            let chars = info.lines.reduce(0) { $0 + $1.text.trimmed.count }
            if chars < 20 {
                // Hardly any text: look at the page itself. Truly blank pages are skipped.
                if let g = Self.render(p, info.bounds, min(4, 1700 / max(info.bounds.width, 1))), !Self.blank(g) { info.lines = []; info.machine = true; scans.append((i, g)) } }
            else if full, chars > 200 { textScans += 1; info.machine = true }
            else {
                // Overlapping pieces of one picture become one; tiny ones are decoration.
                var merged: [CGRect] = []
                for b in boxes.filter({ $0.width > 36 && $0.height > 28 }) { if let k = merged.firstIndex(where: { $0.insetBy(dx: -3, dy: -3).intersects(b) }) { merged[k] = merged[k].union(b) } else { merged.append(b) } }
                for (k, b) in merged.enumerated() { info.figs.append(Figure(box: b, page: i, name: String(format: "p%03d-%d.jpg", i + 1, k + 1))) }
            }
            pages.append(info)
            if scans.count >= 24 { readScans(); progress("Reading page \(i + 1) of \(n)") }
        } }
        readScans()
        let ocr = pages.filter(\.machine).count - textScans
        if ocr > 0 { d.warnings.append("\(ocr == n ? "This PDF is" : "\(ocr) page\(ocr == 1 ? " is" : "s are")") made of pictures, so the words were read by machine. Expect small mistakes, and check anything you quote.") }
        d.noisy = (textScans + ocr) * 2 > n
        if textScans > 0 { d.warnings.append("\(textScans) scanned page\(textScans == 1 ? " has" : "s have") text that another program recognised. Check anything you quote.") }
        let tables = pages.indices.filter { Self.hasTable(pages[$0].lines) }
        // The same picture in the same place on many pages is a logo or background.
        var spots: [String: Int] = [:]; func spot(_ f: Figure) -> String { "\(Int(f.box.minX / 4))/\(Int(f.box.minY / 4))/\(Int(f.box.width / 4))/\(Int(f.box.height / 4))" }
        for p in pages { for f in p.figs { spots[spot(f), default: 0] += 1 } }
        for i in pages.indices { pages[i].figs.removeAll { spots[spot($0)]! > max(8, n / 3) }
            for f in pages[i].figs { autoreleasepool { if let p = doc.page(at: i), let g = Self.render(p, f.box, min(3, 2400 / max(f.box.width, f.box.height))), let j = Self.jpeg(g) { d.images[f.name] = j } } } }

        // 2. Body size, running headers and printed page numbers.
        var sizes: [Double: Int] = [:]; let scanned = pages.allSatisfy { $0.machine || $0.lines.isEmpty }   // no page has type of its own to measure
        for p in pages where !p.machine || scanned { for l in p.lines { for r in l.runs { sizes[r.size, default: 0] += r.text.count } } }
        guard let b = sizes.max(by: { $0.value < $1.value })?.key else { throw BookError("Digby found no words in this PDF.", "If the pages are pictures, they may be too faint or too small to read.") }
        body = b
        for p in pages { for l in p.lines { for w in l.text.lowercased().groups("[\\p{L}]+(?:-[\\p{L}]+)*") { vocab[w[0], default: 0] += 1 } } }
        furniture(); labels(doc); d.pageLabels = pages.map { $0.label ?? "" }

        if d.title.isEmpty, let t = pages.prefix(3).filter({ !$0.machine }).flatMap(\.lines).filter({ $0.size >= body * 1.5 && $0.text.contains(where: \.isLetter) }).max(by: { $0.size < $1.size }) {
            let near = pages[t.page].lines.filter { $0.size >= max(t.size * 0.6, body * 1.4) && $0.text.filter(\.isLetter).count > 2 }; let s = near.map { spaced($0.text) }.joined(separator: " ")
            if s.count < 140 { d.title = s; d.facts.append("The file doesn't give a title, so Digby used the largest words on the first pages.") } }

        // 3. Notes, then paragraphs.
        let ends = endnotes()
        var entries: [(Int, Double, String, Int)] = []   // outline: page, top, title, level
        func walk(_ o: PDFOutline, _ l: Int) { for k in 0..<o.numberOfChildren { guard let c = o.child(at: k) else { continue }
            if let pg = c.destination?.page ?? (c.action as? PDFActionGoTo)?.destination.page { let i = doc.index(for: pg), y = c.destination?.point.y ?? .greatestFiniteMagnitude
                if i < n { entries.append((i, y > 1e6 || y <= 0 ? .greatestFiniteMagnitude : y, (c.label ?? "").trimmed, l)) } }
            if l < 3 { walk(c, l + 1) } } }
        if let r = doc.outlineRoot { walk(r, 0) }
        let levels = headingLevels()
        let every = pages.filter { !$0.machine || scanned }.flatMap { spaces($0.lines.filter { abs($0.size - body) < 0.6 }) }; leading = every.isEmpty ? body * 1.3 : mode(every)
        for i in pages.indices { build(i, levels, ends) }
        resolveNotes(ends)

        // 4. Match the outline to positions in the text.
        if entries.count > 1 {
            for e in entries {
                guard let start = pageStart[e.0] else { continue }
                let end = pageStart.filter { $0.key > e.0 }.map(\.value).min() ?? d.nodes.count
                let t = e.2.skeleton
                let hit = (start..<end).first { let s = MD.plain(d.nodes[$0].block.text).skeleton; return d.nodes[$0].block.isHeading && !s.isEmpty && (s == t || t.hasSuffix(s) && s.count > 3 || s.hasPrefix(t) && t.count > 3) }
                d.toc.append(TocEntry(title: e.2, node: hit ?? start, level: e.3)) }
            if Set(d.toc.map(\.node)).count < 2 { d.toc = [] }
        }
        if !tables.isEmpty { let t = tables.map { pages[$0].label ?? "\($0 + 1)" }; d.warnings.append("\(t.count == 1 ? "There's a table" : "There are tables") on page\(t.count == 1 ? "" : "s") \(t.prefix(20).joined(separator: ", "))\(t.count > 20 ? " and \(t.count - 20) more" : ""). The words and figures are kept, but not the rows and columns, so use the original for \(t.count == 1 ? "it" : "them").") }
        check(); return d
    }

    // MARK: Reading a page

    private func lines(_ p: PDFPage, _ i: Int) -> [Line] {
        guard let a = p.attributedString, a.length > 0 else { return [] }
        let s = a.string as NSString; var out: [Line] = [], at = 0
        while at < s.length {
            let r = s.lineRange(for: NSRange(location: at, length: 0)); at = NSMaxRange(r)
            guard !s.substring(with: r).trimmed.isEmpty, let box = p.selection(for: r)?.bounds(for: p), box.width > 0 else { continue }
            var runs: [Run] = []
            a.enumerateAttribute(.font, in: r) { v, rr, _ in
                let f = v as? NSFont, n = (f?.fontName ?? "").lowercased()
                let t = s.substring(with: rr).replacing("[\\n\\r\\x{00}-\\x{08}\\x{0B}-\\x{1F}\\x{FFFC}\\x{FFFE}\\x{FFFF}]", "").replacingOccurrences(of: "\u{A0}", with: " ")
                if t.isEmpty { return }
                runs.append(Run(text: t, size: ((f?.pointSize ?? 0) * 2).rounded() / 2, bold: n.contains("bold") || n.contains("black") || n.contains("heavy") || n.contains("-semi"), italic: n.contains("italic") || n.contains("oblique"))) }
            if !runs.isEmpty { var l = Line(runs: runs, box: box, page: i); l.cells = cells(s.substring(with: r) as NSString, r.location, box, p); out.append(l) }
        }
        return out
    }
    /// The pieces of a line that wide gaps keep apart, as in a row of a table. Only lines with figures in them are looked at closely.
    private func cells(_ t: NSString, _ at: Int, _ box: CGRect, _ p: PDFPage) -> [(x0: Double, x1: Double, number: Bool)] {
        func number(_ s: String) -> Bool { let c = s.filter { !$0.isWhitespace }; return !c.isEmpty && c.contains(where: \.isNumber) && c.filter { $0.isNumber || ".,%–-−+±()<>$£€*/=".contains($0) }.count * 10 >= c.count * 8 }
        let s = t as String, words = s.split { $0.isWhitespace }; if words.filter({ number(String($0)) }).count < 2 { return [(box.minX, box.maxX, number(s))] }
        var out: [(x0: Double, x1: Double, number: Bool)] = [], cur = "", a = 0.0, end = 0.0; let gap = box.height * 0.9
        // Measured word by word: macOS numbers single letters differently from the page's text.
        for m in Rx.get("\\S+").matches(in: s, range: NSRange(location: 0, length: t.length)) { guard let b = p.selection(for: NSRange(location: at + m.range.location, length: m.range.length))?.bounds(for: p), b.width > 0 else { continue }
            if !cur.isEmpty, b.minX - end > gap || b.maxX < a { out.append((a, end, number(cur))); cur = "" }; if cur.isEmpty { a = b.minX }; cur += t.substring(with: m.range) + " "; end = b.maxX }
        if !cur.isEmpty { out.append((a, end, number(cur))) }; return out }
    /// Pages with four or more rows of three or more lined-up columns, many of them figures.
    static func hasTable(_ ls: [Line]) -> Bool {
        var rows: [(y: Double, cells: [(x0: Double, x1: Double, number: Bool)])] = []
        for l in ls.sorted(by: { $0.box.midY > $1.box.midY }) { if let r = rows.last, abs(r.y - l.box.midY) < l.box.height * 0.4 { rows[rows.count - 1].cells += l.cells } else { rows.append((l.box.midY, l.cells)) } }
        let wide = rows.filter { $0.cells.count >= 3 && $0.cells.filter(\.number).count >= 2 }; if wide.count < 4 { return false }
        func lined(_ f: (Double, Double) -> Double) -> Int { var c: [Int: Set<Int>] = [:]; for (i, r) in wide.enumerated() { for x in r.cells where x.number { let v = Int(f(x.x0, x.x1) / 5); c[v, default: []].insert(i); c[v + 1, default: []].insert(i) } }; var n = 0, last = -9; for k in c.keys.sorted() where c[k]!.count >= max(4, wide.count / 2) && k > last + 2 { n += 1; last = k }; return n }
        return max(lined { a, _ in a }, lined { _, b in b }, lined { ($0 + $1) / 2 }) >= 2 }

    private func ocrPage(_ i: Int, _ l: [OCR.Line]) {
        let b = pages[i].bounds
        pages[i].lines = l.filter { $0.confidence > 0.25 }.map { o in
            let r = CGRect(x: b.minX + o.box.minX * b.width, y: b.minY + o.box.minY * b.height, width: o.box.width * b.width, height: o.box.height * b.height)
            // Letter height varies with the letters in a line, so sizes are only a rough guide: round to 3 points.
            return Line(runs: [Run(text: o.text, size: max(3, (r.height * 0.8 / 3).rounded() * 3), bold: false, italic: false)], box: r, page: i) }
    }
    static func render(_ p: PDFPage, _ r: CGRect, _ s: CGFloat, marks: Bool = true) -> CGImage? {
        let w = Int(r.width * s), h = Int(r.height * s); guard w > 0, h > 0, w * h < 60_000_000 else { return nil }
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); c.interpolationQuality = .high
        c.scaleBy(x: s, y: s); c.translateBy(x: -r.minX, y: -r.minY)
        if let g = p.pageRef { c.drawPDFPage(g) } else { p.draw(with: .mediaBox, to: c) }
        if marks { for a in p.annotations where a.type != "Link" && a.type != "Popup" { a.draw(with: .mediaBox, in: c) } }
        return c.makeImage()
    }
    /// True when a page is one flat colour. A small copy is enough to tell.
    static func blank(_ g: CGImage) -> Bool {
        var px = [UInt8](repeating: 0, count: 200 * 280)
        return px.withUnsafeMutableBytes { b in guard let c = CGContext(data: b.baseAddress, width: 200, height: 280, bitsPerComponent: 8, bytesPerRow: 200, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            c.interpolationQuality = .medium; c.draw(g, in: CGRect(x: 0, y: 0, width: 200, height: 280)); return Int(b.max()!) - Int(b.min()!) < 12 } }
    static func jpeg(_ g: CGImage) -> Data? { NSBitmapImageRep(cgImage: g).representation(using: .jpeg, properties: [.compressionFactor: 0.82]) }

    // MARK: Page furniture

    /// Running headers and footers: the same words in the same place on several pages, and bare page numbers.
    private func furniture() {
        func key(_ l: Line) -> String { l.text.lowercased().replacing("[\\d\\s]+|\\b[ivxl]+\\b", "") }
        func edge(_ p: PageInfo) -> [Int] {
            let o: [Int] = p.lines.indices.sorted { p.lines[$0].box.midY > p.lines[$1].box.midY }
            let ends = Set<Int>(Array(o.prefix(2)) + Array(o.suffix(2)))
            return ends.filter { (k: Int) -> Bool in
                let y: CGFloat = (p.lines[k].box.midY - p.bounds.minY) / max(1, p.bounds.height)
                return y > 0.86 || y < 0.14 } }
        var seen: [String: Set<Int>] = [:]
        for (i, p) in pages.enumerated() { for k in edge(p) where !key(p.lines[k]).isEmpty { seen[key(p.lines[k]), default: []].insert(i) } }
        for i in pages.indices {
            let gone = edge(pages[i]).filter { k in let l = pages[i].lines[k], t = l.text.trimmed
                if t.matches("^[-–—|\\s]*(page\\s*)?(\\d{1,4}|[ivxl]{1,7})[-–—|\\s]*$"), !pages[i].lines.indices.contains(where: { j in j != k && abs(pages[i].lines[j].box.midY - l.box.midY) < 3 && seen[key(pages[i].lines[j])]?.count ?? 0 < 3 }) { pages[i].label = t.lowercased().groups("\\d+|[ivxl]+").first?[0]; return true }
                guard seen[key(l)]?.count ?? 0 >= 3, l.size <= body * 1.3 else { return false }
                // A real header or footer stands apart. "Ibid." at the end of a full page of notes doesn't.
                let near = pages[i].lines.map { abs($0.box.midY - l.box.midY) }.filter { $0 > 3 }.min() ?? 99
                guard Double(near) > l.size * 1.65 else { return false }
                if let m = t.groups("^(\\d{1,4})\\s+\\D|\\D\\s+(\\d{1,4})$").first { pages[i].label = m[1] + m[2] }
                return true }
            for k in gone { dropped.insert(pages[i].lines[k].text.skeleton) }
            pages[i].lines = pages[i].lines.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
        }
    }
    /// The number printed on each page. Unnumbered pages take their place in the sequence around them.
    private func labels(_ doc: PDFDocument) {
        // Keep the numbers that rise from page to page; anything else was misread.
        let seen = pages.indices.compactMap { i in pages[i].label.flatMap { Int($0) }.map { (i, $0) } }
        var len = [Int](repeating: 1, count: seen.count), from = [Int](repeating: -1, count: seen.count)
        for a in seen.indices { for b in max(0, a - 400)..<a where seen[b].1 < seen[a].1 && seen[a].1 - seen[b].1 >= seen[a].0 - seen[b].0 && len[b] + 1 > len[a] { len[a] = len[b] + 1; from[a] = b } }
        var run: [(Int, Int)] = []; var k = len.indices.max { len[$0] < len[$1] } ?? -1; while k >= 0 { run.insert(seen[k], at: 0); k = from[k] }
        let good = run.count >= min(max(3, pages.count / 10), max(2, pages.count)); d.hasPrintedPages = good
        // An export of only some pages skips numbers, so a missing one is filled in only when both sides agree.
        let steady = Dictionary(grouping: run) { $0.1 - $0.0 }.values.map(\.count).max() ?? 0, whole = steady * 10 >= run.count * 9
        for i in pages.indices {
            guard good else { let l = doc.page(at: i)?.label ?? ""; pages[i].label = l.isEmpty ? String(i + 1) : l; continue }
            if let e = run.first(where: { $0.0 == i }) { pages[i].label = String(e.1); continue }
            if pages[i].label?.matches("^[ivxl]+$") ?? false { continue }
            let a = run.last { $0.0 < i }, b = run.first { $0.0 > i }; var o: Int?
            if let a, let b { if a.1 - a.0 == b.1 - b.0 { o = a.1 - a.0 } } else if whole, let e = a ?? b { o = e.1 - e.0 }
            pages[i].label = o.map { i + $0 }.flatMap { $0 >= 1 ? String($0) : nil } ?? "PDF \(i + 1)" }
        if !good { d.facts.append("No printed page numbers were found, so page marks count from the start of the file.") }
    }

    // MARK: Order and paragraphs

    /// Reading order: down the page, taking two columns one after the other between any full-width lines.
    private func ordered(_ p: PageInfo) -> [[Line]] {
        let L = merge(p.lines); guard L.count > 7 else { return [L] }
        let x0 = L.map(\.box.minX).min()!, x1 = L.map(\.box.maxX).max()!, mid = (x0 + x1) / 2, slack = (x1 - x0) * 0.03
        let left = L.filter { $0.box.maxX < mid + slack }, right = L.filter { $0.box.minX > mid - slack }
        let wide = left.filter { $0.box.width > (mid - x0) * 0.6 }.count
        guard left.count >= 6, right.count >= 6, wide >= 4, right.filter({ $0.box.width > (x1 - mid) * 0.6 }).count >= 4, Double(left.count + right.count) >= 0.6 * Double(L.count) else { return [L] }
        var out: [[Line]] = [], a: [Line] = [], b: [Line] = [], full: [Line] = []
        for l in L {
            if l.box.maxX < mid + slack { if !full.isEmpty { out.append(full); full = [] }; a.append(l) }
            else if l.box.minX > mid - slack { if !full.isEmpty { out.append(full); full = [] }; b.append(l) }
            else { if !a.isEmpty { out.append(a) }; if !b.isEmpty { out.append(b) }; a = []; b = []; full.append(l) } }
        for x in [a, b, full] where !x.isEmpty { out.append(x) }
        return out
    }
    /// Sorts top to bottom and rejoins pieces of one line, such as a bullet and its text.
    private func merge(_ l: [Line]) -> [Line] {
        var out: [Line] = []
        for x in l.sorted(by: { abs($0.box.midY - $1.box.midY) > 2 ? $0.box.midY > $1.box.midY : $0.box.minX < $1.box.minX }) {
            if let k = out.indices.suffix(4).last(where: { let o = out[$0].box; return abs(o.midY - x.box.midY) < min(o.height, x.box.height) * 0.3 && x.box.minX >= o.maxX - 2 && x.box.minX - o.maxX < 20 }) {
                if out[k].text.trimmed.matches("^[•◦‣▪■●○–-]$") { out[k].mark = "•"; out[k].runs = x.runs; out[k].box = x.box }
                else { out[k].runs.append(Run(text: " ", size: x.size, bold: false, italic: false)); out[k].runs += x.runs; out[k].box = out[k].box.union(x.box) }
            } else { out.append(x) } }
        return out.filter { !$0.text.trimmed.matches("^[•◦‣▪■●○]$") }
    }

    private func isHeading(_ l: Line, machine: Bool) -> Bool {
        let t = l.text.trimmed; guard t.count < 160, t.contains(where: \.isLetter) else { return false }
        // A lone letter is usually an ornament, unless it's a Roman numeral.
        if t.filter(\.isLetter).count < 2, !t.matches("^[IVXivx]\\W*$") { return false }
        if machine { return l.size >= body * 1.6 && t.count < 70 }
        if t == t.uppercased(), l.size >= body * 0.75, t.count < 80, t.wordCount >= 2, t.filter(\.isLetter).count >= 8, !t.matches("[.,;]$") { return true }
        return l.size >= body * 1.15 || (l.bold && l.size >= body * 0.98 && t.count < 90 && !t.matches("[.,;:]$"))
    }
    /// Bigger type is a higher level. The largest size used at least three times marks chapters.
    private func headingLevels() -> [Double: Int] {
        var c: [Double: Int] = [:]
        for p in pages { var last = -1.0; for l in p.lines { if isHeading(l, machine: p.machine) { if l.size != last { c[l.size, default: 0] += 1 }; last = l.size } else { last = -1 } } }
        let s = c.keys.sorted(by: >); guard let top = s.first(where: { c[$0]! >= 3 }) ?? s.first(where: { c[$0]! >= 2 }) ?? s.first else { return [:] }
        var out: [Double: Int] = [:], l = 1
        for x in s { if x > top { out[x] = 1 } else if x == top { out[x] = 1; l = 2 } else { out[x] = min(6, l); if c[x]! >= 2 { l += 1 } } }
        return out
    }
    private var pageStart: [Int: Int] = [:], openEnd = false, leading = 0.0

    private func build(_ i: Int, _ levels: [Double: Int], _ ends: [Endnotes]) {
        let p = pages[i]; pageStart[i] = d.nodes.count
        let label = p.label ?? String(i + 1); var marked = false
        func mark() { if !marked { marked = true; d.nodes.append(Node(.page(label, machineRead: p.machine))) } }
        let inNotes = notePages.contains(i)
        var figs = p.figs.sorted { $0.box.midY > $1.box.midY }
        func place(above y: CGFloat) { while let f = figs.first, f.box.midY > y { mark(); figs.removeFirst(); d.nodes.append(Node(.image(name: f.name, alt: "", caption: ""))) ; openEnd = false } }
        if inNotes { place(above: -.greatestFiniteMagnitude); if !marked { mark() }
            if let h = merge(p.lines).first(where: { isHeading($0, machine: false) }), spaced(h.text).lowercased().matches(Self.noteHead) { d.nodes.append(Node(.heading(levels[h.size] ?? 2, spaced(h.text)))); kept.append((i, h.text)) }
            for e in ends {
                for x in e.lead where x.1 == i { d.nodes.append(Node(.para(x.0))) }
                if let f = e.items.first, f.page == i, !e.title.isEmpty { d.nodes.append(Node(.heading(6, e.title))) }
                for x in e.items where x.page == i { d.nodes.append(Node(.para("\(x.n). \(x.text)"))) } }
            openEnd = false; return }
        let foot = footnotes(i)
        for col in ordered(p) {
            let ls = col.filter { l in !foot.contains { $0 == l.box } }
            guard !ls.isEmpty else { continue }
            let main = ls.filter { abs($0.size - body) < 0.6 }
            let left = mode((main.isEmpty ? ls : main).map { Double($0.box.minX) }), right = (main.isEmpty ? ls : main).map(\.box.maxX).max()!
            let gaps = spaces(ls), lead = gaps.count < 10 ? leading : mode(gaps)
            // Reference lists often hang: the first line starts at the edge and the rest are indented.
            let rest = ls.filter { !isHeading($0, machine: p.machine) }, edge = rest.map(\.box.minX).min() ?? 0
            let hung = rest.filter { $0.box.minX > edge + 6 && $0.box.minX < edge + 45 }.count, hangs = rest.count >= 5 && Double(hung) > (rest.map(\.size).max()! < body * 0.95 ? 0.25 : 0.45) * Double(rest.count) && rest.filter { $0.box.minX <= edge + 3 }.count >= 2 && Double(hung) + Double(rest.filter { $0.box.minX <= edge + 3 }.count) > 0.85 * Double(rest.count)
            var prev: Line?
            for l in ls {
                place(above: l.box.midY)
                kept.append((i, l.text))
                let h = isHeading(l, machine: p.machine), t = render(l, i, heading: h); guard !t.trimmed.isEmpty else { continue }
                let gap = prev.map { Double($0.box.midY - l.box.midY) } ?? 1e9
                if h {
                    let lv = levels[l.size] ?? 3
                    if let q = prev, isHeading(q, machine: p.machine), q.size == l.size || p.machine && abs(q.size - l.size) < 3.5, gap < Double(l.box.height) * 1.6, case .heading(let a, let s)? = d.nodes.last?.block { d.nodes[d.nodes.count - 1].block = .heading(a, spaced(s + " " + t)) }
                    else { mark(); d.nodes.append(Node(.heading(lv, spaced(t)))) }
                    prev = l; openEnd = false; continue }
                // A caption is small print directly under a picture.
                if l.size < body * 0.92, case .image(let n, let a, let c)? = d.nodes.last?.block, c.isEmpty || gap < lead * 1.4 { d.nodes[d.nodes.count - 1].block = .image(name: n, alt: a, caption: c.isEmpty ? t : join(c, t)); prev = l; openEnd = false; continue }
                let bullet = !l.mark.isEmpty || l.text.matches("^\\s*[•◦‣▪■●○]\\s*"), num = l.text.trimmed.groups("^(\\d{1,2})[.)]\\s+\\S").first.flatMap { Int($0[1]) }
                let item = bullet || num != nil && (prev == nil || gap > lead * 1.2 || l.box.minX > left + 4 || lastIsNumbered)
                var new = prev == nil || gap > lead * 1.4 || gap < -2 || abs(prev!.size - l.size) > 0.8 || item
                if !new, let q = prev {
                    let shortEnd = q.box.maxX < right - (right - CGFloat(left)) * 0.12 && q.text.trimmed.matches("[.!?:”\"’)]\\d*$")
                    let indent = Double(l.box.minX) > left + body * 0.6 && Double(l.box.minX) < left + body * 5 && Double(q.box.minX) < Double(l.box.minX) - body * 0.5
                    new = shortEnd && !lastIsItem || indent && !lastIsItem }
                if hangs, prev != nil, !item { new = l.box.minX <= edge + 3 }
                if prev == nil, openEnd, !item, !(hangs && l.box.minX <= edge + 3), let k = d.nodes.indices.last(where: { if case .page = d.nodes[$0].block { return false }; return true }), t.first?.isLowercase ?? false || !MD.plain(d.nodes[k].block.text).trimmed.matches("[.!?:”\"…)]$") {
                    // The paragraph carries on from the last page or column.
                    let m = marked ? "" : " <!-- p. \(label)\(p.machine ? ", machine-read" : "") -->"; marked = true
                    d.nodes[k].block = d.nodes[k].block.mapText { join($0, t, m) }
                } else if new {
                    mark()
                    if item { d.nodes.append(Node(.item(t.replacing("^\\s*(?:[•◦‣▪■●○]|\\d{1,2}[.)])\\s*", ""), depth: 0, number: bullet ? nil : num))) } else { d.nodes.append(Node(.para(t))) }
                } else { d.nodes[d.nodes.count - 1].block = d.nodes[d.nodes.count - 1].block.mapText { join($0, t) } }
                prev = l
                switch d.nodes.last?.block { case .para, .item: openEnd = true; default: openEnd = false }
            }
        }
        place(above: -.greatestFiniteMagnitude)
        if !marked, p.lines.isEmpty == false || !p.figs.isEmpty { mark() }
    }
    /// Distances between neighbouring lines, ignoring the big jumps around pictures and headings.
    private func spaces(_ ls: [Line]) -> [Double] { zip(ls, ls.dropFirst()).map { Double($0.box.midY - $1.box.midY) }.filter { $0 > 2 && $0 < body * 2.6 } }
    private var lastIsItem: Bool { if case .item? = d.nodes.last?.block { return true }; return false }
    private var lastIsNumbered: Bool { if case .item(_, _, let n)? = d.nodes.last?.block { return n != nil }; return false }
    private func mode(_ v: [Double]) -> Double { var c: [Int: Int] = [:]; for x in v { c[Int(x.rounded()), default: 0] += 1 }; return Double(c.max { ($0.value, -$0.key) < ($1.value, -$1.key) }?.key ?? 0) }
    /// "C O N T E N T S" → "CONTENTS"
    private func spaced(_ s: String) -> String { let t = s.replacing("\\s+", " ").trimmed; return t.matches("^(\\S )+\\S$") && t.count > 5 ? t.replacingOccurrences(of: " ", with: "") : t }

    /// Joins two lines, deciding whether a hyphen at the break belongs to the word.
    private func join(_ a: String, _ b: String, _ between: String = "") -> String {
        let a = a.replacing("\\s+$", ""), b = b.replacing("^\\s+", "")
        if a.hasSuffix("\u{AD}") { return a.dropLast() + between.trimmed + b }
        if let m = a.groups("([\\p{L}]+(?:-[\\p{L}]+)*)-$").first?[1].lowercased(), let n = b.groups("^\\W{0,2}([\\p{L}]+)").first?[1], n.first!.isLowercase {
            let whole = vocab[m + n.lowercased()] ?? 0, split = vocab[m + "-" + n.lowercased()] ?? 0
            return (split > whole || whole == 0 && !m.contains("-") && Self.isWord(m) && Self.isWord(n) && !Self.isWord(m + n) || m.contains("-") ? a : String(a.dropLast())) + between.trimmed + b }
        if a.matches("[—–/]$") || a.matches("\\p{L}-$") || a.matches("(doi:|https?:)\\S*$") && between.isEmpty && a.matches("[/._-]$") { return a + between + b }
        return a + (between.isEmpty ? " " : between + " ") + b
    }
    static func isWord(_ s: String) -> Bool { NSSpellChecker.shared.checkSpelling(of: s, startingAt: 0).location == NSNotFound }

    private func render(_ l: Line, _ page: Int, heading: Bool) -> String {
        let big = l.runs.map(\.size).max() ?? 0; var segs: [(String, Bool, Bool, Bool)] = [], before = ""
        for r in l.runs {
            let small = r.size < big * 0.8 && r.size > 0 && !before.trimmed.isEmpty
            if small, r.text.trimmed.matches("^\\d{1,4}([,–-]\\s*\\d{1,4})*$"), !before.matches("(^|[^\\p{L}])(H|CO|O|N|SO|NO|CH|NH|PM|B|D|T|FEV)$") {
                segs.append((r.text.trimmed.split { !$0.isNumber }.map { "\u{E005}\(page)/\($0)\u{E004}" }.joined() + (r.text.hasSuffix(" ") ? " " : ""), false, false, true)) }
            else if let x = segs.last, !x.3, x.1 == r.italic && x.2 == r.bold || r.text.trimmed.isEmpty, !(segs.last?.3 ?? true) { segs[segs.count - 1].0 += r.text }
            else { segs.append((r.text, r.italic, r.bold, false)) }
            before += r.text }
        return segs.map { $0.3 || heading ? $0.0 : MD.emphasise(MD.escape($0.0), italic: $0.1, bold: $0.2 && !l.bold) }.joined()
            .replacing(" +(?=\u{E005})", "").replacing("(?:[.·•…_]\\s?){6,}", " … ").replacing("[ \\t]+", " ").trimmed
    }

    // MARK: Notes

    struct Endnotes { var title = "", lead: [(String, Int)] = [], items: [(n: Int, text: String, page: Int)] = [], broken = false }
    private var notePages = Set<Int>()
    private var footText: [String: Int] = [:]

    /// Small numbered lines at the foot of a page.
    private func footnotes(_ i: Int) -> [CGRect] {
        let p = pages[i]; if p.machine { return [] }
        let ls = merge(p.lines); var start: Int?
        for k in ls.indices.reversed() { let l = ls[k]; if l.size > body * 0.93 || l.box.midY > p.bounds.minY + p.bounds.height * 0.6 { break }
            if l.text.trimmed.matches("^\\d{1,4}[.)]?\\s*\\S") { start = k } }
        guard let s = start, s > 0 else { return [] }
        // It's a footnote only if its number is used higher up the page.
        let used = Set(ls[..<s].flatMap { l in l.runs.dropFirst().filter { $0.size < l.size * 0.8 }.flatMap { $0.text.split { !$0.isNumber }.map(String.init) } })
        var cur: Int?, boxes: [CGRect] = [], text: [Int: String] = [:]
        for l in ls[s...] {
            if let m = l.text.trimmed.groups("^(\\d{1,4})[.)]?\\s*(.*)$").first, used.contains(m[1]), cur == nil || Int(m[1])! > cur! { cur = Int(m[1]); text[cur!] = strip(render(l, i, heading: false), m[1]) }
            else if let c = cur { text[c] = join(text[c]!, render(l, i, heading: false)) } else { return [] }
            boxes.append(l.box); kept.append((i, l.text)) }
        for (n, t) in text { let k = 2_000_000 + i * 10_000 + n; d.notes[k] = Note(label: String(n), text: t); footText["\(i)/\(n)"] = k }
        return text.isEmpty ? [] : boxes
    }
    private func strip(_ s: String, _ n: String) -> String { s.replacing("^\\s*[*]*(\u{E005}\\d+/\(n)\u{E004}|\(n))[*]*[.)]?\\s*", "") }

    private struct Ev { var n: Int?, text: String, x: Double, heading = false }
    private static let noteHead = "^(\\W*\\d*\\W*)(end ?notes|notes|references|bibliography|citations|sources|notes and references)\\b"

    /// Numbered notes or references gathered at the end of the book or of a chapter.
    /// Numbering that starts again at 1 begins a new list: mixing lists up would attach the wrong source to a sentence.
    private func endnotes() -> [Endnotes] {
        var out: [Endnotes] = [], cur = Endnotes(), open = false, x1 = 0.0, held: String?, prev: Ev?
        func close() { if let h = held, !cur.items.isEmpty { cur.items[cur.items.count - 1].text = join(cur.items.last!.text, h) }; held = nil; if !cur.items.isEmpty || !cur.lead.isEmpty { out.append(cur) }; cur = Endnotes() }
        for (i, p) in pages.enumerated() {
            if p.machine { if open { close(); open = false }; continue }
            let ls = merge(p.lines); guard !ls.isEmpty else { continue }
            let head = ls.first { isHeading($0, machine: false) } ?? ls.first!
            let opens = spaced(head.text).lowercased().matches(Self.noteHead)
            if !opens { guard open else { continue }
                if ls.contains(where: { isHeading($0, machine: false) && $0.size >= body * 1.3 }) { close(); open = false; continue } }
            let ev = events(ls.filter { opens ? $0.box != head.box : true }, i)
            // A page with no numbers at its line starts isn't a page of numbered notes.
            let hits = ev.filter { $0.n != nil }.count
            if hits == 0 && !(open && !cur.items.isEmpty && !opens) || opens && !open && !ev.contains(where: { $0.n == 1 }) { if open { close(); open = false }; continue }
            open = true
            for e in ev {
                defer { prev = e }
                if let n = e.n, n == (cur.items.last?.n ?? 0) + 1 {
                    if let h = held { if cur.items.isEmpty { cur.title = h } else { cur.items[cur.items.count - 1].text = join(cur.items.last!.text, h) }; held = nil }
                    if n == 1 { x1 = e.x }
                    cur.items.append((n, e.text, i)); continue }
                if e.n == 1, !cur.items.isEmpty, held != nil || abs(e.x - x1) < 4 { var t = held; held = nil
                    if t == nil, let q = prev, q.n != nil, q.text.count < 90, !q.text.matches("[.,;]$"), let z = cur.items.last, z.text.hasSuffix(q.text), let c = z.text.range(of: "\\s*\\d+ \\Q\(q.text)\\E$", options: .regularExpression) { t = "\(q.n!) \(q.text)"; cur.items[cur.items.count - 1].text.removeSubrange(c) }
                    close(); cur.title = t ?? ""; x1 = e.x; cur.items.append((1, e.text, i)); continue }
                // A number or two went missing: keep going, since each note still carries its own number. A bigger jump means the list can't be trusted.
                if let n = e.n, let z = cur.items.last?.n, n > z, abs(e.x - x1) < 14 { if n <= z + 3 { if let h = held { cur.items[cur.items.count - 1].text = join(cur.items.last!.text, h); held = nil }; cur.items.append((n, e.text, i)); continue }; if n < z + 30 { cur.broken = true } }
                let t = e.n.map { "\($0) \(e.text)" } ?? e.text
                if e.heading { if let h = held { held = h + " " + t } else { held = t }; continue }
                if let h = held { held = nil; if cur.items.isEmpty { cur.lead.append((h, i)) } else { cur.items[cur.items.count - 1].text = join(cur.items.last!.text, h) } }
                if cur.items.isEmpty { cur.lead.append((t, i)) } else { cur.items[cur.items.count - 1].text = join(cur.items.last!.text, t) }
            }
            notePages.insert(i); for l in p.lines where l.box != head.box || !opens { kept.append((i, l.text)) }
        }
        if open { close() }
        return out
    }

    /// Splits a page of notes into numbered starts, headings and running text.
    private func events(_ ls: [Line], _ page: Int) -> [Ev] {
        func headish(_ l: Line) -> Bool { let t = l.text.trimmed; return t.count < 90 && !t.matches("^\\[?\\d{1,4}[\\].)]?\\s+\\S.*[.,:;]$") && (isHeading(l, machine: false) || t.matches("^(?i)(chapter|part|section|foreword|preface|introduction|prologue|epilogue|afterword|conclusion|appendix)\\b[^.]*$")) }
        // Some layouts store a page's note numbers together, away from the notes. Pull them out first.
        var pool: [Int] = [], rest: [Line] = []
        for l in pages[page].lines where ls.contains(where: { $0.box.intersects(l.box) || $0.box.contains(l.box) }) {
            var x = l
            if let f = x.runs.first, f.text.trimmed.matches("^\\d+(\\s+\\d+){2,}$") { pool += f.text.split(separator: " ").compactMap { Int($0) }; x.runs.removeFirst()
                // its box covers the whole column of numbers; the text belongs beside the first of them
                x.box = CGRect(x: l.box.minX, y: l.box.maxY - 12.5, width: l.box.width, height: 12.5) }
            if !x.text.trimmed.isEmpty { rest.append(x) } }
        if pool.count >= 3 {
            var single: [Int] = [], b: [Line] = []
            for var l in rest where !headish(l) { if let f = l.runs.first, l.runs.count > 1, f.text.trimmed.matches("^\\d{1,4}$"), l.box.height < 30 { single.append(Int(f.text.trimmed)!); l.runs.removeFirst() }; b.append(l) }
            b = merge(b); let gaps = zip(b, b.dropFirst()).map { Double($0.box.maxY - $1.box.maxY) }.sorted(), nums = (pool + single).sorted()
            if !gaps.isEmpty, nums == Array(nums.first!...nums.last!) {
                // Notes are set apart by slightly larger gaps: find the cut that gives one block per number.
                for extra in 0...1 { for cut in Set(gaps.map { ($0 * 2).rounded() / 2 - 0.25 }).sorted() {
                    var blocks: [String] = []
                    for (k, l) in b.enumerated() { let t = render(l, page, heading: false); if k == 0 || Double(b[k - 1].box.maxY - l.box.maxY) > cut { blocks.append(t) } else { blocks[blocks.count - 1] = join(blocks.last!, t) } }
                    if blocks.count == nums.count + extra { return (extra == 1 ? [Ev(n: nil, text: blocks[0], x: 0)] : []) + zip(nums, blocks.dropFirst(extra)).map { Ev(n: $0, text: $1, x: 0) } } } } }
            d.warnings.append("The numbered notes on p. \(pages[page].label ?? "\(page + 1)") couldn't be matched to their numbers. Check them against the original.")
            return [Ev(n: nil, text: rest.map { render($0, page, heading: false) }.joined(separator: " "), x: 0)]
        }
        return ls.map { l in let t = render(l, page, heading: false), x = Double(l.box.minX)
            if headish(l) { return Ev(n: nil, text: spaced(render(l, page, heading: true)), x: x, heading: true) }
            if let m = l.text.trimmed.groups("^\\[?(\\d{1,4})[\\].)]?(\\s+\\S|$)").first ?? l.text.trimmed.groups("^(\\d{1,4})[.](\\p{Lu})").first, let n = Int(m[1]) { return Ev(n: n, text: t.replacing("^\\s*[*]*\\[?(\u{E005}\\d+/\(n)\u{E004}|\(n))[*]*(\\\\?[\\].)])?[*]*\\s*", ""), x: x) }
            return Ev(n: nil, text: t, x: x) }
    }

    /// Connects the small raised numbers in the text to the notes found.
    private func resolveNotes(_ ends: [Endnotes]) {
        for (e, x) in ends.enumerated() { for i in x.items { d.notes[3_000_000 + e * 10_000 + i.n] = Note(label: String(i.n), text: i.text) } }
        let rx = "\u{E005}(\\d+)/(\\d+)\u{E004}"
        let L = ends.indices.filter { !ends[$0].items.isEmpty }, sizes = L.map { ends[$0].items.last!.n }; var listOf: [Int: Int] = [:]
        // The text's numbers in reading order, cut into runs wherever they start again at 1.
        var runs: [Int] = [], runOf: [Int] = [], last = 0
        var heads: [[String]] = [], seenHeads: [String] = []
        for x in d.nodes { if case .heading(_, let h) = x.block { seenHeads.append(h) }
            for m in x.block.text.groups(rx) { let n = Int(m[2])!; guard !notePages.contains(Int(m[1])!), footText["\(m[1])/\(n)"] == nil else { continue }
                if runs.isEmpty || n == 1 && last > 1 || n <= 2 && last > n + 4 { runs.append(0); heads.append(seenHeads); seenHeads = [] }
                runs[runs.count - 1] = max(runs.last!, n); runOf.append(runs.count - 1); last = n } }
        /// Does the note list's own title, such as "Chapter 3", name the chapter this run is in?
        func named(_ r: Int, _ l: Int) -> Bool { let t = ends[L[l]].title.skeleton; guard t.count > 3 else { return false }
            return heads[r].contains { let h = MD.plain($0).skeleton; return h == t || h.count > 9 && t.contains(h) || t.count > 9 && h.contains(t) } }
        /// "Chapter 5" in the text can never use the notes headed "Chapter 2".
        func clash(_ r: Int, _ l: Int) -> Bool { func num(_ s: String) -> String? { s.lowercased().groups("^\\W*(?:chapter|part|appendix)\\s+(\\w+)").first?[1] }
            guard let a = num(ends[L[l]].title) else { return false }; let b = heads[r].compactMap { num(MD.plain($0)) }; return !b.isEmpty && !b.contains(a) }
        // Pair runs with lists in order, and only where the counts agree. A wrong source is worse than none.
        func score(_ r: Int, _ l: Int) -> Double { let m = runs[r], z = sizes[l]; if m > z || ends[L[l]].broken || clash(r, l) { return 0 }; if named(r, l) { return 3 }; // Short lists often match by chance, so they count only when every list has its own run.
            if z < 6 { return runs.count == sizes.count && r == l ? 1 : 0 }
            if m == z { return 1.5 }; if runs.count == 1 && sizes.count == 1 { return 1 }
            return Double(m) >= Double(z) * 0.8 && z >= 6 ? 1 : 0 }
        if !runs.isEmpty, !L.isEmpty {
            let R = runs.count, N = L.count, zero = [[Double]](repeating: [Double](repeating: 0, count: N + 1), count: R + 1)
            var after = zero, before = zero   // best total for everything after, and before, a pair
            for r in stride(from: R - 1, through: 0, by: -1) { for l in stride(from: N - 1, through: 0, by: -1) { let c = score(r, l); after[r][l] = max(after[r + 1][l], after[r][l + 1], c > 0 ? c + after[r + 1][l + 1] : 0) } }
            for r in 1...R { for l in 1...N { let c = score(r - 1, l - 1); before[r][l] = max(before[r - 1][l], before[r][l - 1], c > 0 ? c + before[r - 1][l - 1] : 0) } }
            // Accept a pair only if it beats every other home for that run by a clear margin.
            for r in 0..<R { let all = (0..<N).compactMap { l -> (Double, Int)? in let c = score(r, l); return c > 0 ? (before[r][l] + c + after[r + 1][l + 1], l) : nil }.sorted { $0.0 > $1.0 }
                if let b = all.first, b.0 >= after[0][0] - 0.01, all.count == 1 || b.0 - all[1].0 >= 0.45 { listOf[r] = L[b.1] } }
        }
        var k = 0, lost = 0
        func swap(_ s: String) -> String {
            guard s.contains("\u{E005}") else { return s }; var o = s
            for m in s.groups(rx) { let pg = Int(m[1])!, n = Int(m[2])!; var r = "<sup>\(n)</sup>"
                if let f = footText["\(pg)/\(n)"] { r = Token.note(f) }
                else if !notePages.contains(pg) {
                    if let e = listOf[runOf[k]], d.notes[3_000_000 + e * 10_000 + n] != nil { r = Token.note(3_000_000 + e * 10_000 + n) } else if n > 999 { r = String(n) } else { lost += 1 }
                    k += 1 }
                if let at = o.range(of: m[0]) { o.replaceSubrange(at, with: r) } }
            return o }
        for i in d.nodes.indices { d.nodes[i].block = d.nodes[i].block.mapText(swap) }
        for k in d.notes.keys { d.notes[k]!.text = d.notes[k]!.text.replacing(rx, "<sup>$2</sup>") }
        if lost > 0 { d.warnings.append("\(lost) raised number\(lost == 1 ? "" : "s") in the text couldn't be safely matched to a note, so \(lost == 1 ? "it was" : "they were") kept as \(lost == 1 ? "a small number" : "small numbers"). Look the source up in the book before citing it.") }
        if L.count > 1, !listOf.isEmpty { d.facts.append("Notes start again at 1 in each chapter, so Digby matched them by order and count. Check a note against the book before citing it.") }
    }

    /// Every line taken from the PDF should be somewhere in the result. Anything that isn't is reported by page.
    private func check() {
        var all = d.nodes.map { MD.plain($0.block.text) }.joined(separator: " "); all += d.notes.values.map { " " + MD.plain($0.text) }.joined()
        let hay = Array(all.skeleton.utf8); var lost: [Int: Int] = [:]
        func has(_ x: String) -> Bool { let n = Array(x.utf8); return hay.withUnsafeBytes { h in n.withUnsafeBytes { memmem(h.baseAddress!, h.count, $0.baseAddress!, $0.count) != nil } } }
        guard !hay.isEmpty else { return }
        for (p, t) in kept { let s = t.replacing("(?:[.·•…_]\\s?){6,}", "").trimmed.skeleton; guard s.count > 5, !has(s) else { continue }
            // Lines holding raised numbers or list numbers differ slightly; compare the words instead.
            let words = t.lowercased().groups("\\p{L}{3,}").map { $0[0].skeleton }; if words.isEmpty || words.allSatisfy(has) { continue }
            lost[p, default: 0] += 1 }
        d.facts.append("Checked \(kept.count) lines against the original.")
        if !lost.isEmpty { let pp = lost.keys.sorted(); d.warnings.append("Some words may be missing or changed on page\(pp.count == 1 ? "" : "s") \(pp.prefix(12).map { pages[$0].label ?? "\($0 + 1)" }.joined(separator: ", "))\(pp.count > 12 ? " and \(pp.count - 12) more" : "").") }
        let blank = pages.indices.filter { pages[$0].lines.isEmpty && pages[$0].machine }; if !blank.isEmpty { d.facts.append("\(blank.count) page\(blank.count == 1 ? "" : "s") had pictures but no readable words.") }
    }
}

/// Finds where pictures are drawn on a page by following the page's drawing instructions.
enum PDFImages {
    private final class State { var m = [CGAffineTransform.identity], out: [CGRect] = [], res: [CGPDFDictionaryRef] = [], depth = 0; var table: CGPDFOperatorTableRef! }
    static func find(_ page: PDFPage) -> [CGRect] {
        guard let p = page.pageRef else { return [] }
        let st = State(), t = CGPDFOperatorTableCreate()!; st.table = t
        CGPDFOperatorTableSetCallback(t, "q") { _, i in let s = Unmanaged<State>.fromOpaque(i!).takeUnretainedValue(); s.m.append(s.m.last!) }
        CGPDFOperatorTableSetCallback(t, "Q") { _, i in let s = Unmanaged<State>.fromOpaque(i!).takeUnretainedValue(); if s.m.count > 1 { s.m.removeLast() } }
        CGPDFOperatorTableSetCallback(t, "cm") { sc, i in let s = Unmanaged<State>.fromOpaque(i!).takeUnretainedValue(); var v = [CGPDFReal](repeating: 0, count: 6)
            for k in (0..<6).reversed() { guard CGPDFScannerPopNumber(sc, &v[k]) else { return } }
            s.m[s.m.count - 1] = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]).concatenating(s.m.last!) }
        CGPDFOperatorTableSetCallback(t, "Do") { sc, i in
            let s = Unmanaged<State>.fromOpaque(i!).takeUnretainedValue(); var n: UnsafePointer<CChar>?
            guard CGPDFScannerPopName(sc, &n), let n else { return }
            guard let o = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(sc), "XObject", n) else { return }
            var stream: CGPDFStreamRef?; guard CGPDFObjectGetValue(o, .stream, &stream), let stream, let dict = CGPDFStreamGetDictionary(stream) else { return }
            var sub: UnsafePointer<CChar>?; guard CGPDFDictionaryGetName(dict, "Subtype", &sub), let sub else { return }
            if String(cString: sub) == "Image" { s.out.append(CGRect(x: 0, y: 0, width: 1, height: 1).applying(s.m.last!)) }
            else if String(cString: sub) == "Form", s.depth < 6 {
                var m = CGAffineTransform.identity, a: CGPDFArrayRef?
                if CGPDFDictionaryGetArray(dict, "Matrix", &a), let a { var v = [CGPDFReal](repeating: 0, count: 6); for k in 0..<6 { CGPDFArrayGetNumber(a, k, &v[k]) }; m = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]) }
                var r: CGPDFDictionaryRef?; CGPDFDictionaryGetDictionary(dict, "Resources", &r)
                let cs = CGPDFContentStreamCreateWithStream(stream, r ?? dict, CGPDFScannerGetContentStream(sc))
                s.m.append(m.concatenating(s.m.last!)); s.depth += 1; let n = s.m.count
                let k = CGPDFScannerCreate(cs, s.table, i); CGPDFScannerScan(k); CGPDFScannerRelease(k); CGPDFContentStreamRelease(cs)
                s.m.removeLast(s.m.count - n + 1); s.depth -= 1 } }
        let cs = CGPDFContentStreamCreateWithPage(p), sc = CGPDFScannerCreate(cs, t, Unmanaged.passUnretained(st).toOpaque())
        CGPDFScannerScan(sc); CGPDFScannerRelease(sc); CGPDFContentStreamRelease(cs); CGPDFOperatorTableRelease(t)
        return st.out.map(\.standardized)
    }
}
