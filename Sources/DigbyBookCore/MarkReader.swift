import PDFKit
import Vision
import AppKit

/// Collects the marks from a whole marked-up PDF.
public enum MarkReader {
    /// `book` is the converted clean copy, or the converted marked file itself when there is no clean copy.
    public static func read(marked: URL, clean: URL?, book: Book, only: Set<Int>? = nil, progress: @escaping (String) -> Void = { _ in }) throws -> MarkSet {
        guard marked.pathExtension.lowercased() == "pdf" else { throw BookError("Digby collects marks from PDFs only.", "Export your marked-up book as a PDF from your e-reader or reading app.") }
        guard let doc = PDFDocument(url: marked) else { throw BookError("Digby couldn't open the marked PDF.", "It may be damaged. Try exporting it again.") }
        if doc.isLocked { throw BookError("The marked PDF needs a password.", "Open it in Preview, enter the password, then export a copy without one.") }
        if let c = clean, c.pathExtension.lowercased() != "pdf" { throw BookError("The clean copy has to be a PDF too.", "Digby lines the two up page by page, and only PDFs have fixed pages.") }
        let n = doc.pageCount, separate = (0..<n).contains { doc.page(at: $0)?.annotations.contains(where: Strokes.isMark) ?? false }
        var grams: [Set<String>] = []
        if let c = clean { guard let cd = PDFDocument(url: c), !cd.isLocked else { throw BookError("Digby couldn't open the clean copy.", "Check that it opens in Preview without a password.") }
            grams = (0..<cd.pageCount).map { i in autoreleasepool { triples(tokens(cd.page(at: i)?.string ?? "")) } }
            if grams.filter({ $0.count > 20 }).count < max(1, grams.count / 4) { throw BookError("The clean copy has no text to match against.", "It's made of pictures only. Leave out the clean copy and Digby will read the marked file on its own.") } }

        // Each worker opens its own copy of the files, because PDFKit isn't safe to share.
        let workers = min(5, max(1, n)), lock = NSLock(); var next = 0, done = 0; var pages = [PageOut?](repeating: nil, count: n)
        DispatchQueue.concurrentPerform(iterations: workers) { _ in
            guard let m = PDFDocument(url: marked) else { return }; let c = clean.flatMap { PDFDocument(url: $0) }
            while true { lock.lock(); let i = next; next += 1; lock.unlock(); guard i < n else { return }; if let only, !only.contains(i + 1) { continue }
                let o = autoreleasepool { page(m, i, c, grams, separate) }
                lock.lock(); pages[i] = o; done += 1; if done % 25 == 0 { progress("Looking for marks: page \(done) of \(n)") }; lock.unlock() } }

        // Some e-readers leave the same tiny tick at the same spot on page after page. That isn't the reader's mark.
        var ticks = 0; do { var all: [(Int, Int, CGRect)] = []; for (i, o) in pages.enumerated() { for (k, m) in (o?.marks ?? []).enumerated() where m.0.kind == .symbol && m.0.spot.width < 0.04 && m.0.spot.height < 0.04 { all.append((i, k, m.0.spot)) } }
            let repeated = all.filter { a in Set(all.filter { abs($0.2.midX - a.2.midX) < 0.02 && abs($0.2.midY - a.2.midY) < 0.08 && abs($0.2.width - a.2.width) < 0.008 && abs($0.2.height - a.2.height) < 0.008 }.map(\.0)).count >= max(6, n / 12) }
            ticks = repeated.count; for (i, k, _) in repeated.sorted(by: { $0.1 > $1.1 }) { pages[i]!.marks.remove(at: k) } }
        var set = MarkSet(book: book); set.sheets = n; set.source = marked.lastPathComponent; var unmatched: [Int] = [], stray = 0, read = 0
        for (i, o) in pages.enumerated() where only?.contains(i + 1) ?? true { guard let o else { set.look.append(("file page \(i + 1)", "couldn't be read")); continue }
            let L = book.draft.pageLabels; var label = "file page \(i + 1)"
            if clean != nil { if let k = o.cleanPage, k < L.count { label = L[k] } else { unmatched.append(i + 1) } } else if i < L.count { label = L[i] }
            if label.hasPrefix("PDF ") { label = "file page \(label.dropFirst(4))" }
            for (k, x) in o.marks.enumerated() { var m = x.0; m.page = label; m.sheet = i + 1
                if let p = x.1 { let name = "page-\(Library.slug(label))-\(k + 1).png"; var nm = name, c = 2; while set.pictures[nm] != nil { nm = name.replacingOccurrences(of: ".png", with: "-\(c).png"); c += 1 }; set.pictures[nm] = p; m.picture = nm }
                set.marks.append(m) }
            if let w = o.look { set.look.append((label, w)) }; stray += o.stray; if o.machine && !o.marks.isEmpty { read += 1 } }
        if clean != nil, !unmatched.isEmpty { set.warnings.append("\(unmatched.count) page\(unmatched.count == 1 ? "" : "s") of the marked file didn't match any page of the clean copy (file page\(unmatched.count == 1 ? "" : "s") \(list(unmatched.map(String.init)))). Their marks were read from the marked file alone.") }
        if read > 0 { set.warnings.append("On \(read) page\(read == 1 ? "" : "s"), the marked words were read by machine. Compare them with the book before quoting.") }
        if !separate { set.facts.append(clean == nil ? "The marks are part of the page pictures and there was no clean copy to compare with, so faint marks may be missed, and printed drawings or table lines may be listed as marks." : "The marks were found by comparing each page with the clean copy.") }
        let twins = pages.filter { $0?.twin ?? false }.count; if twins > 0 { set.facts.append("\(twins) page\(twins == 1 ? " shows" : "s show") the same page twice, side by side. Only the left one was read.") }
        if stray > 0 { set.facts.append("\(stray) tiny dot\(stray == 1 ? "" : "s") and slip\(stray == 1 ? "" : "s") of the pen \(stray == 1 ? "was" : "were") ignored.") }
        if ticks > 0 { set.facts.append("The same tiny tick sits in the same place on \(ticks) pages. It looks like a slip of the device, so it was left out.") }
        if set.marks.isEmpty { set.warnings.append("No marks were found in this file.") }
        return set
    }
    static func list(_ a: [String]) -> String { a.prefix(12).joined(separator: ", ") + (a.count > 12 ? " and \(a.count - 12) more" : "") }

    struct PageOut { var marks: [(Mark, Data?)] = [], cleanPage: Int? = nil, machine = false, stray = 0, look: String? = nil, twin = false }
    static func tokens(_ s: String) -> [String] { s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 1 } }
    static func triples(_ t: [String]) -> Set<String> { t.count < 3 ? [] : Set((0..<(t.count - 2)).map { t[$0] + " " + t[$0 + 1] + " " + t[$0 + 2] }) }

    /// The page's own words and where they are.
    static func words(_ p: PDFPage) -> [Word] {
        guard let s = p.string, !s.isEmpty else { return [] }; let ns = s as NSString
        return Rx.get("\\S+").matches(in: s, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard let b = p.selection(for: m.range)?.bounds(for: p), b.width > 0.5, b.height > 0.5 else { return nil }; return Word(text: ns.substring(with: m.range), box: b) } }
    private struct Seen { var words: [Word], confidence: Double, box: CGRect }
    private static func recognise(_ g: CGImage, _ b: CGRect, quick: Bool = false) -> [Seen] {
        let r = VNRecognizeTextRequest(); r.recognitionLevel = quick ? .fast : .accurate; r.usesLanguageCorrection = true   // turning this off halves the time, but it lost a highlight in the "flat without a clean copy" test
        try? VNImageRequestHandler(cgImage: g).perform([r])
        func at(_ q: CGRect) -> CGRect { CGRect(x: b.minX + q.minX * b.width, y: b.minY + q.minY * b.height, width: q.width * b.width, height: q.height * b.height) }
        return (r.results ?? []).compactMap { o in guard let t = o.topCandidates(1).first else { return nil }
            let w = Rx.get("\\S+").matches(in: t.string, range: NSRange(t.string.startIndex..., in: t.string)).compactMap { m -> Word? in guard let x = Range(m.range, in: t.string) else { return nil }
                let q = (try? t.boundingBox(for: x))?.boundingBox ?? o.boundingBox; return Word(text: String(t.string[x]), box: CGRect(x: at(q).minX, y: at(o.boundingBox).minY, width: at(q).width, height: at(o.boundingBox).height)) }
            return Seen(words: w, confidence: Double(t.confidence), box: at(o.boundingBox)) }
            .sorted { abs($0.box.midY - $1.box.midY) > min($0.box.height, $1.box.height) * 0.5 ? $0.box.midY > $1.box.midY : $0.box.minX < $1.box.minX }
    }

    static func page(_ md: PDFDocument, _ i: Int, _ cd: PDFDocument?, _ grams: [Set<String>], _ separate: Bool) -> PageOut {
        var o = PageOut(); guard let p = md.page(at: i) else { return o }; var b = p.bounds(for: .cropBox)
        let found = separate ? Strokes.read(p) : Strokes.Found()
        if separate, found.strokes.isEmpty, found.quads.isEmpty, found.comments.isEmpty { o.cleanPage = 0; if cd != nil { o.cleanPage = match(words(p), grams)?.0 }; return o }
        var w = words(p); let own = w.count >= 15
        var scale = min(4, 1300 / b.width), im: CGImage?, seen: [Seen] = []; if scale <= 0 { scale = 1 }
        if !own || !separate { im = PDFReader.render(p, b, scale, marks: !separate); if !own, let im { // with a clean copy, these words only have to find the right page, so a quick read will do
            seen = recognise(im, b, quick: cd != nil); w = seen.flatMap(\.words)
            if cd != nil, match(w, grams).map({ $0.1 < 0.35 }) ?? true { seen = recognise(im, b); w = seen.flatMap(\.words) } } }
        // Some exports print the page twice, side by side, the second time in odd colours. Read the first only.
        if !separate { let l = triples(tokens(w.filter { $0.box.midX < b.midX }.map(\.text).joined(separator: " "))), r = triples(tokens(w.filter { $0.box.midX > b.midX }.map(\.text).joined(separator: " ")))
            if l.count > 20, r.count > 20, Double(l.intersection(r).count) > Double(min(l.count, r.count)) * 0.6 { b.size.width /= 2; scale = min(4, 1300 / b.width); im = PDFReader.render(p, b, scale, marks: true); o.twin = true
                if own { w = w.filter { $0.box.midX < b.maxX } } else if let im { seen = recognise(im, b); w = seen.flatMap(\.words) } } }
        o.machine = !own || PDFImages.find(p).contains { $0.width * $0.height > b.width * b.height * 0.8 }

        // Line the page up with the clean copy.
        var fit: (CGAffineTransform, PDFPage)?
        if let cd, let (k, _) = match(w, grams), let cp = cd.page(at: k) { let cw = words(cp)
            if let t = align(cw, w) { o.cleanPage = k; fit = (t, cp); if !own { w = cw.map { Word(text: $0.text, box: $0.box.applying(t)) }.filter { b.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }; o.machine = PDFImages.find(cp).contains { $0.width * $0.height > cp.bounds(for: .cropBox).width * cp.bounds(for: .cropBox).height * 0.8 } } } }

        if separate {
            let pm = PageMarks(w); var r = pm.read(found.strokes)
            for q in found.quads { let on = pm.words.indices.filter { i in let c = CGPoint(x: pm.words[i].box.midX, y: pm.words[i].box.midY); return q.boxes.contains { $0.insetBy(dx: -1, dy: -1).contains(c) } }
                var m = Mark(kind: q.kind == "Highlight" ? .highlight : q.kind == "StrikeOut" ? .struck : .underline); m.color = q.kind == "Highlight" ? PageMarks.color(q.color) : nil; m.text = pm.passages(Dictionary(uniqueKeysWithValues: on.map { ($0, "q") })).map { pm.text($0.1) }.joined(separator: " … "); m.top = q.boxes.map { Double($0.maxY) }.max() ?? 0; m.spot = q.boxes.reduce(CGRect.null) { $0.union($1) }
                if !q.note.isEmpty, q.note.skeleton != m.text.skeleton { m.reading = q.note }; if !m.text.isEmpty || m.reading != nil { r.marks.append(m) } }
            for c in found.comments { var m = Mark(kind: .comment); m.reading = c.1; m.top = c.0.maxY; m.spot = c.0; m.beside = pm.beside(c.0); r.marks.append(m) }
            finish(&o, r, b) { draw($0) }; return o }

        guard let im, let M = Pixels(im) else { o.look = "couldn't be drawn"; return o }
        let S = M.w == 0 ? 1 : CGFloat(M.w) / b.width; var printed = w, C: Pixels?
        if let (t0, cp) = fit { let t = refine(M, cp, t0, b, S); printed = words(cp).map { Word(text: $0.text, box: $0.box.applying(t)) }.filter { b.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }; let u = t.concatenating(CGAffineTransform(translationX: -b.minX, y: -b.minY)).concatenating(CGAffineTransform(scaleX: S, y: S)); C = Pixels(M.w, M.h) { c in c.concatenate(u); if let g = cp.pageRef { c.drawPDFPage(g) } } }
        else if !own { printed = print_(seen).flatMap(\.words) }
        // Pictures printed in the book aren't marks.
        let art = own && fit == nil ? PDFImages.find(p).filter { $0.width * $0.height < b.width * b.height * 0.8 } : []
        var pm = PageMarks(printed); let R = Raster(M, C, pm, b, S, art); pm.feet = R.feet; if C != nil { pm.reach = 0.22 }   // the printing is masked exactly, so ink on the letters' feet can count
        var r = pm.read(R.ink, lit: R.lit)
        // Writing the Mac could see but not read, and that wasn't saved as a note either.
        if fit == nil, !own { let kept = r.groups.map { $0.1.reduce(CGRect.null) { $0.union($1.box) }.insetBy(dx: -4, dy: -4) } + r.marks.map(\.spot), page = printed.reduce(CGRect.null) { $0.union($1.box) }
            if seen.contains(where: { s in s.confidence < 0.45 && s.box.width > pm.h * 2 && s.words.reduce(0) { $0 + $1.text.filter(\.isLetter).count } > 3 && !page.contains(CGPoint(x: s.box.midX, y: s.box.midY)) && !kept.contains { $0.intersects(s.box) } }) { r.look = "something written outside the text that couldn't be told apart from printing" } }
        finish(&o, r, b) { R.cut($0, p) }
        if cd != nil, fit == nil, !w.isEmpty { o.look = "didn't match the clean copy" }
        return o
    }

    private static func finish(_ o: inout PageOut, _ r: PageMarks.Result, _ b: CGRect, _ pic: ([Stroke]) -> CGImage?) {
        func share(_ q: CGRect) -> CGRect { q.isNull ? .zero : CGRect(x: (q.minX - b.minX) / b.width, y: (q.minY - b.minY) / b.height, width: q.width / b.width, height: q.height / b.height) }
        var all: [(Mark, Data?)] = r.marks.map { var m = $0; if m.spot != .zero { m.spot = share(m.spot) }; return (m, nil) }; o.stray = r.stray; if o.look == nil { o.look = r.look }
        for (m, g) in r.groups { var m = m; m.spot = share(m.spot); guard var im = pic(g) else { continue }
            if m.kind == .note { let (g2, t) = transcribe(im); im = g2; m.reading = t.isEmpty ? nil : t }
            all.append((m, NSBitmapImageRep(cgImage: im).representation(using: .png, properties: [:]))) }
        for k in all.indices where o.machine && !all[k].0.text.isEmpty { all[k].0.machineRead = true }
        o.marks = all.sorted { $0.0.top > $1.0.top } }

    /// Printed lines on a page picture: the size and position most lines share. Handwriting stands out from both.
    private static func print_(_ s: [Seen]) -> [Seen] {
        let l = s.filter { $0.confidence >= 0.45 && $0.words.count > 1 }; guard l.count > 3 else { return s.filter { $0.confidence >= 0.45 } }
        let hs = l.map { Double($0.box.height) }.sorted(), h = hs[hs.count / 2], long = l.filter { abs(Double($0.box.height) - h) < h * 0.35 }.sorted { $0.box.width > $1.box.width }, core = Array(long.prefix(max(3, long.count / 2)))
        let x0 = core.map(\.box.minX).sorted()[core.count / 10], x1 = core.map(\.box.maxX).sorted()[core.count * 9 / 10]
        return s.map { Seen(words: $0.words.filter { !$0.text.matches("^[*+#★☆✓✗]+$") && $0.box.midX > x0 - h && $0.box.midX < x1 + h * 0.6 }, confidence: $0.confidence, box: $0.box) }.filter { !$0.words.isEmpty && $0.confidence >= 0.45 && $0.box.height > h * 0.55 && $0.box.height < h * 2.6 } }

    static func match(_ w: [Word], _ g: [Set<String>]) -> (Int, Double)? {
        let t = triples(tokens(w.map(\.text).joined(separator: " "))); guard t.count >= 5 else { return nil }; var best = (0, 0.0)
        for (k, s) in g.enumerated() { let v = Double(t.intersection(s).count) / Double(t.count); if v > best.1 { best = (k, v) } }
        return best.1 > 0.2 ? best : nil }

    /// Finds the scale and shift that lay the clean page over the marked one, using words that appear once on each.
    static func align(_ clean: [Word], _ marked: [Word]) -> CGAffineTransform? {
        func once(_ w: [Word]) -> [String: CGRect] { var c: [String: Int] = [:], b: [String: CGRect] = [:]; for x in w { let k = x.text.skeleton; if k.count > 2 { c[k, default: 0] += 1; b[k] = x.box } }; return b.filter { c[$0.key] == 1 } }
        let a = once(clean), z = once(marked); let k = a.keys.filter { z[$0] != nil }; guard k.count >= 8 else { return nil }
        var X = k.map { (Double(a[$0]!.midX), Double(z[$0]!.midX)) }, Y = k.map { (Double(a[$0]!.midY), Double(z[$0]!.midY)) }; var fx = (1.0, 0.0), fy = (1.0, 0.0)
        func line(_ p: [(Double, Double)]) -> (Double, Double) { let n = Double(p.count), mx = p.reduce(0) { $0 + $1.0 } / n, my = p.reduce(0) { $0 + $1.1 } / n; let v = p.reduce(0) { $0 + ($1.0 - mx) * ($1.0 - mx) }, q = p.reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }; let s = v > 0.01 ? q / v : 1; return (s, my - s * mx) }
        for _ in 0..<6 { fx = line(X); fy = line(Y); let e = zip(X, Y).map { max(abs(fx.0 * $0.0.0 + fx.1 - $0.0.1), abs(fy.0 * $0.1.0 + fy.1 - $0.1.1)) }, m = e.sorted()[e.count / 2], cut = max(1.5, m * 2.5); let on = e.indices.filter { e[$0] <= cut }; if on.count < 6 || on.count == e.count { break }; X = on.map { X[$0] }; Y = on.map { Y[$0] } }
        guard fx.0 > 0.2, fx.0 < 5, fy.0 > 0.2, abs(fx.0 / fy.0 - 1) < 0.15 else { return nil }
        return CGAffineTransform(a: fx.0, b: 0, c: 0, d: fy.0, tx: fx.1, ty: fy.1) }

    /// Words give a rough fit. This nudges it until the printing itself lies on top of the printing.
    static func refine(_ M: Pixels, _ cp: PDFPage, _ t: CGAffineTransform, _ b: CGRect, _ S: CGFloat) -> CGAffineTransform {
        let toPix = CGAffineTransform(translationX: -b.minX, y: -b.minY).concatenating(CGAffineTransform(scaleX: S, y: S)), W = M.w, H = M.h; var t = t
        for reach in [9, 3] {
            let u = t.concatenating(toPix), C = Pixels(W, H) { c in c.concatenate(u); if let g = cp.pageRef { c.drawPDFPage(g) } }
            var pts: [(Int, Int)] = []; for y in stride(from: 0, to: H, by: 2) { for x in 0..<W { let c = C.rgb(x, y); if c.0 + c.1 + c.2 < 300 { pts.append((x, y)) } } }
            guard pts.count > 200 else { return t }
            func best(_ q: [(Int, Int)]) -> (Double, Double)? { guard q.count > 150 else { return nil }; let q = stride(from: 0, to: q.count, by: max(1, q.count / 3000)).map { q[$0] }; var top = (-1, 0, 0)
                for dy in -reach...reach { for dx in -reach...reach { var n = 0; for (x, y) in q { let xx = x + dx, yy = y + dy; if xx >= 0, yy >= 0, xx < W, yy < H { let c = M.rgb(xx, yy); if c.0 + c.1 + c.2 < 330 { n += 1 } } }; if n > top.0 || n == top.0 && abs(dx) + abs(dy) < abs(top.1) + abs(top.2) { top = (n, dx, dy) } } }
                return (Double(top.1), Double(top.2)) }
            let xs = pts.map(\.0).sorted(), ys = pts.map(\.1).sorted(), n = pts.count, xl = xs[n / 3], xr = xs[n * 2 / 3], yl = ys[n / 3], yr = ys[n * 2 / 3]
            guard let all = best(pts) else { return t }
            var cx = (all.0, 0.0), cy = (all.1, 0.0)   // shift at zero, and stretch
            if reach == 3 { let a = pts.filter { $0.0 < xl }, z = pts.filter { $0.0 > xr }; if let p = best(a), let q = best(z) { let ma = Double(a.reduce(0) { $0 + $1.0 }) / Double(a.count), mz = Double(z.reduce(0) { $0 + $1.0 }) / Double(z.count); if mz - ma > Double(W) / 5 { let k = (q.0 - p.0) / (mz - ma); cx = (p.0 - k * ma, k) } }
                let d = pts.filter { $0.1 < yl }, e = pts.filter { $0.1 > yr }; if let p = best(d), let q = best(e) { let ma = Double(d.reduce(0) { $0 + $1.1 }) / Double(d.count), mz = Double(e.reduce(0) { $0 + $1.1 }) / Double(e.count); if mz - ma > Double(H) / 5 { let k = (q.1 - p.1) / (mz - ma); cy = (p.1 - k * ma, k) } } }
            t = u.concatenating(CGAffineTransform(a: 1 + cx.1, b: 0, c: 0, d: 1 + cy.1, tx: cx.0, ty: cy.0)).concatenating(toPix.inverted()) }
        return t }

    // MARK: Pictures of handwriting

    static func draw(_ g: [Stroke]) -> CGImage? {
        let b = g.reduce(CGRect.null) { $0.union($1.box) }.insetBy(dx: -8, dy: -8), s = min(4, 2400 / max(b.width, b.height))
        guard let c = CGContext(data: nil, width: Int(b.width * s) + 1, height: Int(b.height * s) + 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height)); c.scaleBy(x: s, y: s); c.translateBy(x: -b.minX, y: -b.minY); c.setLineCap(.round); c.setLineJoin(.round)
        for x in g { c.setStrokeColor(CGColor(red: x.color.0, green: x.color.1, blue: x.color.2, alpha: 1)); c.setLineWidth(max(0.9, x.width)); c.beginPath(); c.move(to: x.pts[0]); if x.pts.count == 1 { c.addLine(to: CGPoint(x: x.pts[0].x + 0.1, y: x.pts[0].y)) }; for p in x.pts.dropFirst() { c.addLine(to: p) }; c.strokePath() }
        return c.makeImage() }

    /// A rough reading. Notes written up the side of a page are turned the right way first.
    static func transcribe(_ im: CGImage) -> (CGImage, String) {
        func go(_ g: CGImage) -> (String, Double) { let r = VNRecognizeTextRequest(); r.recognitionLevel = .accurate; r.usesLanguageCorrection = true; try? VNImageRequestHandler(cgImage: g).perform([r])
            let W = Double(g.width), H = Double(g.height), up = (r.results ?? []).filter { let dx = Double($0.bottomRight.x - $0.bottomLeft.x) * W, dy = Double($0.bottomRight.y - $0.bottomLeft.y) * H; return dx > abs(dy) }   // Vision also reads sideways and upside down
            let q = up.sorted { $0.boundingBox.midY > $1.boundingBox.midY }.compactMap { $0.topCandidates(1).first }; return (q.map(\.string).joined(separator: " "), q.reduce(0) { $0 + Double($1.confidence) * Double($1.string.filter(\.isLetter).count) }) }
        var best = (im, go(im)); if Double(im.height) > Double(im.width) * 1.25, best.1.1 < max(4, Double(best.1.0.filter(\.isLetter).count) * 0.45) { for cw in [true, false] { if let t = turn(im, cw) { let v = go(t); if v.1 > best.1.1 { best = (t, v) } } } }
        return (best.0, best.1.0.trimmed) }
    static func turn(_ g: CGImage, _ cw: Bool) -> CGImage? {
        guard let c = CGContext(data: nil, width: g.height, height: g.width, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        if cw { c.translateBy(x: 0, y: CGFloat(g.width)); c.rotate(by: -.pi / 2) } else { c.translateBy(x: CGFloat(g.height), y: 0); c.rotate(by: .pi / 2) }; c.draw(g, in: CGRect(x: 0, y: 0, width: g.width, height: g.height)); return c.makeImage() }
}

/// A page picture as plain numbers, with y counted from the bottom like the PDF.
final class Pixels {
    let w: Int, h: Int, row: Int; private let ctx: CGContext; let p: UnsafeMutablePointer<UInt8>
    init(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) { self.w = w; self.h = h
        ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!; row = ctx.bytesPerRow; p = ctx.data!.assumingMemoryBound(to: UInt8.self)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h)); draw(ctx) }
    convenience init?(_ g: CGImage) { guard g.width > 0, g.height > 0 else { return nil }; self.init(g.width, g.height) { $0.draw(g, in: CGRect(x: 0, y: 0, width: g.width, height: g.height)) } }
    @inline(__always) func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) { let o = (h - 1 - y) * row + x * 4; return (Int(p[o]), Int(p[o + 1]), Int(p[o + 2])) }
}

/// Finds highlighter and ink in a page picture.
struct Raster {
    var lit: [Int: String] = [:], ink: [Stroke] = [], feet: [Double] = []
    private var owner: [Int32] = [], M: Pixels, b: CGRect, S: CGFloat
    init(_ M: Pixels, _ C: Pixels?, _ pm: PageMarks, _ b: CGRect, _ S: CGFloat, _ art: [CGRect] = []) {
        self.M = M; self.b = b; self.S = S; let W = M.w, H = M.h, h = pm.h * Double(S); feet = pm.feet
        func px(_ r: CGRect) -> CGRect { CGRect(x: (r.minX - b.minX) * S, y: (r.minY - b.minY) * S, width: r.width * S, height: r.height * S) }
        // Paper colour: the commonest light shade.
        var hist = [Int](repeating: 0, count: 4096); for y in stride(from: 0, to: H, by: 5) { for x in stride(from: 0, to: W, by: 5) { let c = M.rgb(x, y); if c.0 + c.1 + c.2 > 480 { hist[(c.0 >> 4) << 8 | (c.1 >> 4) << 4 | c.2 >> 4] += 1 } } }
        let k = hist.indices.max { hist[$0] < hist[$1] }!, paper = ((k >> 8) * 16 + 8, (k >> 4 & 15) * 16 + 8, (k & 15) * 16 + 8), light = max(paper.0, paper.1, paper.2)
        var T = [UInt8](repeating: 0, count: W * H)   // 0 paper, 1 colour, 2 grey, 3 dark
        for y in 0..<H { for x in 0..<W { let c = M.rgb(x, y), mx = max(c.0, c.1, c.2), mn = min(c.0, c.1, c.2)
            if mx < light * 52 / 100 && mx - mn < 60 { T[y * W + x] = 3; continue }
            let d = max(abs((c.0 - c.1) - (paper.0 - paper.1)), abs((c.1 - c.2) - (paper.1 - paper.2)), abs((c.0 - c.2) - (paper.0 - paper.2))); T[y * W + x] = d > 38 ? 1 : light - mx > 16 ? 2 : 0 } }
        // Where the printing is, so it isn't taken for ink.
        var text = [Bool](repeating: false, count: W * H); let R = max(2, Int(S * 1.1))
        if let C { var dark = [Bool](repeating: false, count: W * H); for y in 0..<H { for x in 0..<W { let c = C.rgb(x, y); if c.0 + c.1 + c.2 < 620 { dark[y * W + x] = true } } }
            var side = dark   // spread sideways, then up and down
            for y in 0..<H { var n = -1000; for x in 0..<W { if dark[y * W + x] { n = x }; if x - n <= R { side[y * W + x] = true } }; n = 100000; for x in stride(from: W - 1, through: 0, by: -1) { if dark[y * W + x] { n = x }; if n - x <= R { side[y * W + x] = true } } }
            for x in 0..<W { var n = -1000; for y in 0..<H { if side[y * W + x] { n = y }; if y - n <= R { text[y * W + x] = true } }; n = 100000; for y in stride(from: H - 1, through: 0, by: -1) { if side[y * W + x] { n = y }; if n - y <= R { text[y * W + x] = true } } }
        } else {
            for (l, box) in pm.lines.enumerated() { let q = px(box), x0 = max(0, Int(q.minX)), x1 = min(W - 1, Int(q.maxX)), y0 = max(0, Int(q.minY)), y1 = min(H - 1, Int(q.maxY)); guard x1 - x0 > 4, y1 - y0 > 6 else { continue }
                // The foot of the letters: going down from the middle, where the ink thins out sharply.
                // Long unbroken runs are underlining that touches the letters, so they don't count.
                var prof: [Int] = [], runs: [(Int, Int, Int)] = []; for y in y0...y1 { var n = 0, s = -1; for x in x0...(x1 + 1) { if x <= x1, T[y * W + x] == 3 { if s < 0 { s = x } } else if s >= 0 { if Double(x - s) > h * 0.95 { runs.append((y, s, x)) } else { n += x - s }; s = -1 } }; prof.append(n) }
                let full = prof[(prof.count * 2 / 5)...(prof.count * 3 / 5)].max() ?? 1; var foot = prof.count * 24 / 100; for y in stride(from: prof.count / 2, through: 0, by: -1) { if Double(prof[y]) < Double(full) * 0.42 { foot = y; break } }
                feet[l] = Double(b.minY) + Double(y0 + foot) / Double(S)
                let top = min(H - 1, y1, y0 + foot + Int(h * 0.72)); if y0 + foot < top { for y in (y0 + foot)...top { for x in max(0, x0 - R)...min(W - 1, x1 + R) { text[y * W + x] = true } } }
                for r in runs where Double(r.0) < Double(y0 + foot) + h * 0.3 { for x in r.1..<r.2 { text[r.0 * W + x] = false } } } }
        for a in art { let q = px(a.insetBy(dx: -2, dy: -2)); for y in max(0, Int(q.minY))..<max(0, min(H, Int(q.maxY))) { for x in max(0, Int(q.minX))..<max(0, min(W, Int(q.maxX))) { T[y * W + x] = 0 } } }
        // Highlighter: colour over most of a word's background.
        for i in pm.words.indices { let q = px(pm.words[i].box); let x0 = max(0, Int(q.minX)), x1 = min(W - 1, Int(q.maxX)), y0 = max(0, Int(q.minY + q.height * 0.3)), y1 = min(H - 1, Int(q.minY + q.height * 0.72)); guard x1 > x0, y1 > y0 else { continue }
            var n = 0, on: [String: Int] = [:], grey = 0, clear = 0; for y in y0...y1 { for x in x0...x1 { let t = T[y * W + x]; if !text[y * W + x] { clear += 1 }; if t == 3 { continue }; n += 1; if t == 1 { let c = M.rgb(x, y); on[PageMarks.color((Double(c.0) / 255, Double(c.1) / 255, Double(c.2) / 255)), default: 0] += 1 } else if t == 2, !text[y * W + x] { grey += 1 } } }
            if n < 6 { continue }
            if Double(on.values.reduce(0, +)) > Double(n) * 0.5 { lit[i] = on.max { $0.value < $1.value }!.key } else if C != nil, clear > 10, Double(grey) > Double(clear) * 0.7 { lit[i] = "grey" } }

        // Pen: join touching pixels into shapes, then set aside the shapes that are printed letters or highlighter.
        owner = [Int32](repeating: -1, count: W * H); var stack: [Int] = []; let thick = max(5, Int(h * 0.55)), letters = pm.lines.map(px)
        for s in 0..<(W * H) where owner[s] == -1 && (T[s] == 3 || T[s] == 1) { let kind = T[s], id = Int32(ink.count); owner[s] = id; stack = [s]; var all: [Int] = [], x0 = W, x1 = 0, y0 = H, y1 = 0
            while let q = stack.popLast() { all.append(q); let x = q % W, y = q / W; x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
                for yy in max(0, y - 1)...min(H - 1, y + 1) { for xx in max(0, x - 1)...min(W - 1, x + 1) { let z = yy * W + xx; if T[z] == kind, owner[z] == -1 { owner[z] = id; stack.append(z) } } } }
            let w = Double(x1 - x0 + 1), t = Double(y1 - y0 + 1); var pen = max(w, t) > h * 0.12, out = all
            if pen { let free = all.filter { !text[$0] }
                if C != nil { if free.count < 5 || Double(free.count) < Double(all.count) * (max(w, t) < h * 1.2 ? 0.5 : 0.1) { pen = false }; out = free }
                else { let mid = CGPoint(x: (x0 + x1) / 2, y: (y0 + y1) / 2)
                    if letters.contains(where: { $0.insetBy(dx: -h * 0.3, dy: -$0.height * 0.12).contains(mid) && t < Double($0.height) * 1.3 && w < Double($0.height) * 3 && (w < h * 1.2 || t > h * 0.35) }) { pen = false }
                    out = free; if out.count < 5 { pen = false } } }
            if pen, kind == 1 { var broad = 0, tried = 0   // a highlighter is broad somewhere; a coloured pen only where lines cross
                for q in stride(from: 0, to: all.count, by: max(1, all.count / 400)) { let x = all[q] % W, y = all[q] / W; tried += 1
                    var l = x, r = x, u = y, d = y; while l > 0, x - l < thick, T[y * W + l] != 0 { l -= 1 }; while r < W - 1, r - l < thick, T[y * W + r] != 0 { r += 1 }; if r - l < thick { continue }
                    while d > 0, y - d < thick, T[d * W + x] != 0 { d -= 1 }; while u < H - 1, u - d < thick, T[u * W + x] != 0 { u += 1 }; if u - d >= thick { broad += 1 } }
                if max(w, t) < h * 0.35 || broad * 6 > tried { pen = false } }
            if !pen { for q in all { owner[q] = -2 }; continue }
            func at(_ q: Int) -> CGPoint { CGPoint(x: b.minX + CGFloat(q % W) / S, y: b.minY + CGFloat(q / W) / S) }
            var r = 0, g = 0, bl = 0; let step = max(1, out.count / 5000); var pts: [CGPoint] = []; for j in stride(from: 0, to: out.count, by: step) { let c = M.rgb(out[j] % W, out[j] / W); r += c.0; g += c.1; bl += c.2; pts.append(at(out[j])) }
            let n = Double(pts.count) * 255; var st = Stroke(pts: pts, width: 1, color: (Double(r) / n, Double(g) / n, Double(bl) / n), alpha: 1); st.patch = true; st.order = Int(id)
            if t > h * 0.7 { st.full = stride(from: 0, to: all.count, by: max(1, all.count / 5000)).map { at(all[$0]) } }; ink.append(st) }
    }
    /// A picture of just these patches, without the printing around them.
    func cut(_ g: [Stroke], _ p: PDFPage) -> CGImage? {
        let r = g.reduce(CGRect.null) { $0.union($1.box) }.insetBy(dx: -8, dy: -8).intersection(b), k = min(2, 2400 / max(r.width * S, r.height * S)), s = S * k
        guard let big = PDFReader.render(p, r, s, marks: true).flatMap({ Pixels($0) }) else { return nil }; let ids = Set(g.map { Int32($0.order) }), W = M.w, H = M.h, reach = 2
        // only the part of each shape that belongs to the note, not an underline it happens to touch
        var cells = Set<Int>(); for s in g { for q in s.full.isEmpty ? s.pts : s.full { let cx = Int((q.x - b.minX) * S + 0.5) / 8, cy = Int((q.y - b.minY) * S + 0.5) / 8; for y in cy - 1...cy + 1 { for x in cx - 1...cx + 1 { cells.insert(y * 10000 + x) } } } }
        let ox = Double((r.minX - b.minX) * S), oy = Double((r.minY - b.minY) * S); var keep = [Bool](repeating: false, count: W * H)
        for y in max(0, Int(oy))..<min(H, Int(oy + Double(r.height * S)) + 1) { for x in max(0, Int(ox))..<min(W, Int(ox + Double(r.width * S)) + 1) where owner[y * W + x] >= 0 && ids.contains(owner[y * W + x]) && cells.contains(y / 8 * 10000 + x / 8) { for yy in max(0, y - reach)...min(H - 1, y + reach) { for xx in max(0, x - reach)...min(W - 1, x + reach) { keep[yy * W + xx] = true } } } }
        for y in 0..<big.h { for x in 0..<big.w { let mx = Int(ox + Double(x) / Double(k)), my = Int(oy + Double(y) / Double(k)); if mx < 0 || my < 0 || mx >= W || my >= H || !keep[my * W + mx] { let o = (big.h - 1 - y) * big.row + x * 4; big.p[o] = 255; big.p[o + 1] = 255; big.p[o + 2] = 255 } } }
        return big.image() }
}
extension Pixels { func image() -> CGImage? { CGContext(data: p, width: w, height: h, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage() } }
