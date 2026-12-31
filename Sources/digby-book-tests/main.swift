import Foundation
import AppKit
import PDFKit
@testable import DigbyBookCore

// Plain test runner: no Xcode needed. Every file here is made up on the spot in a temporary folder.
var passed = 0, failures: [String] = []
func ok(_ c: Bool, _ what: String, _ detail: @autoclosure () -> String = "") { if c { passed += 1 } else { failures.append(what); print("✗ \(what) \(detail().suffix(700))") } }
let fm = FileManager.default
let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("digby-book-tests-\(UUID().uuidString)")
try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
func file(_ n: String, _ d: Data) -> URL { let u = tmp.appendingPathComponent(n); try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try! d.write(to: u); return u }
func file(_ n: String, _ s: String) -> URL { file(n, Data(s.utf8)) }
/// A zip made with macOS's own tool, so our reader is tested against someone else's writer.
func zip(_ n: String, _ f: [(String, Data)]) -> URL {
    let d = tmp.appendingPathComponent("z-" + n); for (p, x) in f { let u = d.appendingPathComponent(p); try! fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try! x.write(to: u) }
    let out = tmp.appendingPathComponent(n), p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/zip"); p.arguments = ["-q", "-r", out.path, "."]; p.currentDirectoryURL = d; try! p.run(); p.waitUntilExit(); return out }
func problem(_ u: URL) -> String { do { _ = try Converter.read(u); return "no error" } catch { return "\(error)" } }
func text(_ c: Chapter) -> String { Markdown.render(c, false, [:]) }
func all(_ b: Book) -> String { b.chapters.map { "# \($0.title)\n" + Markdown.render($0, b.draft.rawMarkdown, b.machineText) }.joined(separator: "\n") }
func picture(_ s: String, _ w: CGFloat = 900, _ h: CGFloat = 220, size: CGFloat = 34) -> Data {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w), pixelsHigh: Int(h), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r); NSColor.white.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
    NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.black]).draw(in: NSRect(x: 30, y: 10, width: w - 60, height: h - 30)); NSGraphicsContext.restoreGraphicsState()
    return r.representation(using: .png, properties: [:])! }

// MARK: Zip
do {
    let u = zip("a.zip", [("one.txt", Data("hello".utf8)), ("deep/två.txt", Data(String(repeating: "abc ", count: 9000).utf8))]); let z = try ZipFile(u)
    ok(z.text("one.txt") == "hello", "zip: stored file"); ok(z.names.contains { $0.hasPrefix("deep/tv") } && z.names.compactMap { z.read($0) }.contains { $0.count == 36000 }, "zip: compressed file and accented name")
    ok(problem(file("broken.epub", "not a zip at all")) != "no error", "zip: damaged file is refused")
    let whole = try Data(contentsOf: u); ok(problem(file("cut.epub", whole.prefix(whole.count / 2))) != "no error", "zip: half a file is refused")
}

// MARK: EPUB
func epub(_ n: String, extra: [(String, Data)] = [], chapters: [(String, String)], nav: String? = nil, css: String = "") -> URL {
    let man = chapters.map { "<item id=\"\($0.0)\" href=\"Text/\($0.0).xhtml\" media-type=\"application/xhtml+xml\"/>" }.joined(), sp = chapters.map { "<itemref idref=\"\($0.0)\"/>" }.joined()
    return zip(n, [("META-INF/container.xml", Data("<container><rootfiles><rootfile full-path=\"OEBPS/c.opf\"/></rootfiles></container>".utf8)),
        ("OEBPS/c.opf", Data("<package><metadata><dc:title>Test &amp; Book</dc:title><dc:creator>A. Writer</dc:creator><dc:date>2001-02-03</dc:date></metadata><manifest>\(man)<item id=\"nav\" href=\"nav.xhtml\" properties=\"nav\" media-type=\"application/xhtml+xml\"/><item id=\"css\" href=\"s.css\" media-type=\"text/css\"/></manifest><spine>\(sp)</spine></package>".utf8)),
        ("OEBPS/nav.xhtml", Data("<html><body><nav epub:type=\"toc\"><ol>\(nav ?? chapters.map { "<li><a href=\"Text/\($0.0).xhtml\">\($0.0)</a></li>" }.joined())</ol></nav></body></html>".utf8)), ("OEBPS/s.css", Data(css.utf8))] + chapters.map { ("OEBPS/Text/\($0.0).xhtml", Data("<html><head><title>x</title></head><body>\($0.1)</body></html>".utf8)) } + extra)
}
do {
    let u = epub("good.epub", extra: [("OEBPS/img/pic one.png", picture("Figure text"))], chapters: [
        ("c1", "<h1>One</h1><p>First with <span class=\"it\">slanted</span> words<sup><a id=\"r1\" href=\"notes.xhtml#n1\">1</a></sup> and <b>bold</b>.</p><p><span epub:type=\"pagebreak\" id=\"p2\" title=\"2\"/>On page two.</p><ul><li>Apple</li><li>Pear</li></ul><img src=\"../img/pic%20one.png\" alt=\"A pic\"/><table><tr><td>a</td><td>b</td></tr><tr><td>c</td><td>d</td></tr></table>"),
        ("c2", "<h1>Two</h1><p>Again<sup><a id=\"r2\" href=\"notes.xhtml#n2\">1</a></sup>. See <a href=\"https://example.com/a\">the site</a>.</p>"),
        ("notes", "<h1>Notes</h1><p id=\"n1\"><a href=\"c1.xhtml#r1\">1</a>. Source A, <i>Journal</i>.</p><p id=\"n2\"><a href=\"c2.xhtml#r2\">1</a>. Source B.</p>")],
        nav: "<li><a href=\"Text/c1.xhtml\">One</a></li><li><a href=\"Text/c2.xhtml\">Two</a></li><li><a href=\"Text/notes.xhtml\">Notes</a></li>", css: ".it{font-style:italic}")
    let b = try Converter.read(u, readPictures: false), t = b.chapters.map(text)
    ok(b.draft.title == "Test & Book" && b.draft.authors == ["A. Writer"] && b.draft.year == "2001", "epub: title, author, year")
    ok(b.chapters.map(\.title).prefix(2) == ["One", "Two"], "epub: chapters from the contents list", "\(b.chapters.map(\.title))")
    ok(t[0].contains("*slanted*") && t[0].contains("**bold**"), "epub: italics from style sheet, bold", t[0])
    ok(t[0].contains("words[^1]") && t[0].contains("[^1]: Source A, *Journal*."), "epub: note moved to its chapter", t[0])
    ok(t[1].contains("Again[^1]") && t[1].contains("[^1]: Source B."), "epub: same number, different chapter, right source", t[1])
    ok(t[0].contains("<!-- p. 2 -->"), "epub: printed page mark"); ok(t[0].contains("- Apple\n- Pear"), "epub: list"); ok(t[0].contains("| a | b |\n|---|---|\n| c | d |"), "epub: table", t[0])
    ok(t[0].contains("![A pic](../images/pic-one.png)") && b.draft.images["pic-one.png"] != nil, "epub: picture", t[0]); ok(t[1].contains("[the site](https://example.com/a)"), "epub: web link"); ok(!t.joined().contains("\u{E000}") && !t.joined().contains("\u{E003}"), "epub: no internal marks left")
    let locked = epub("locked.epub", extra: [("META-INF/encryption.xml", Data("<encryption><enc:EncryptedData><enc:CipherReference URI=\"OEBPS/Text/c1.xhtml\"/></enc:EncryptedData></encryption>".utf8))], chapters: [("c1", "<p>x</p>")])
    ok(problem(locked).contains("copy-protected"), "epub: protected book is refused")
    let fonts = epub("fonts.epub", extra: [("META-INF/encryption.xml", Data("<encryption><enc:EncryptedData><enc:CipherReference URI=\"OEBPS/a.ttf\"/></enc:EncryptedData></encryption>".utf8))], chapters: [("c1", "<p>Fine text here.</p>")])
    ok(problem(fonts) == "no error", "epub: scrambled fonts alone are fine", problem(fonts))
    let idx = try Converter.read(epub("index.epub", chapters: [("c1", "<h1>One</h1><p id=\"pg\">12 monkeys sat.</p>"), ("c2", "<h1>Index</h1><p>Monkeys, <a href=\"c1.xhtml#pg\">1</a></p>")]), readPictures: false)
    ok(idx.chapters.allSatisfy { $0.notes.isEmpty } && all(idx).contains("12 monkeys sat."), "epub: index links are not notes", all(idx))
    let long = try Converter.read(epub("long.epub", chapters: [("c1", "<h1>Big</h1>" + String(repeating: "<p>" + String(repeating: "word ", count: 100) + "</p>", count: 200))]), readPictures: false)
    ok(long.chapters.count == 3 && long.chapters.allSatisfy { $0.title.contains("Big (part") }, "long chapter is split by length", "\(long.chapters.map(\.title))")
}

// MARK: Word
func docx(_ n: String, _ body: String, _ extra: [(String, Data)] = []) -> URL {
    let ns = "xmlns:w=\"w\" xmlns:r=\"r\" xmlns:a=\"a\" xmlns:wp=\"wp\" xmlns:mc=\"mc\""
    return zip(n, [("word/document.xml", Data("<w:document \(ns)><w:body>\(body)</w:body></w:document>".utf8)),
        ("word/styles.xml", Data("<w:styles \(ns)><w:style w:styleId=\"H1\"><w:name w:val=\"heading 1\"/></w:style><w:style w:styleId=\"Mine\"><w:name w:val=\"Mine\"/><w:basedOn w:val=\"H1\"/></w:style></w:styles>".utf8)),
        ("word/numbering.xml", Data("<w:numbering \(ns)><w:abstractNum w:abstractNumId=\"0\"><w:lvl w:ilvl=\"0\"><w:numFmt w:val=\"decimal\"/></w:lvl></w:abstractNum><w:num w:numId=\"3\"><w:abstractNumId w:val=\"0\"/></w:num></w:numbering>".utf8)),
        ("word/footnotes.xml", Data("<w:footnotes \(ns)><w:footnote w:type=\"separator\" w:id=\"0\"><w:p/></w:footnote><w:footnote w:id=\"7\"><w:p><w:r><w:t>Seventh id, first note.</w:t></w:r></w:p></w:footnote></w:footnotes>".utf8)),
        ("word/_rels/document.xml.rels", Data("<Relationships><Relationship Id=\"p1\" Target=\"media/a.png\"/><Relationship Id=\"h1\" Target=\"https://example.com/\"/></Relationships>".utf8)), ("word/media/a.png", picture("x"))] + extra) }
do {
    func p(_ t: String, _ pr: String = "", _ rp: String = "") -> String { "<w:p><w:pPr>\(pr)</w:pPr><w:r><w:rPr>\(rp)</w:rPr><w:t>\(t)</w:t></w:r></w:p>" }
    let u = docx("good.docx", p("Start", "<w:pStyle w:val=\"H1\"/>") + "<w:p><w:r><w:t xml:space=\"preserve\">Claim </w:t></w:r><w:r><w:rPr><w:i/></w:rPr><w:t>here</w:t></w:r><w:r><w:footnoteReference w:id=\"7\"/></w:r><w:del><w:r><w:delText>gone</w:delText></w:r></w:del><w:ins><w:r><w:t xml:space=\"preserve\"> added</w:t></w:r></w:ins></w:p>"
        + p("First", "<w:numPr><w:ilvl w:val=\"0\"/><w:numId w:val=\"3\"/></w:numPr>") + p("Second", "<w:numPr><w:ilvl w:val=\"0\"/><w:numId w:val=\"3\"/></w:numPr>") + "<w:p><w:r><w:drawing><wp:inline><wp:docPr descr=\"My chart\"/><a:blip r:embed=\"p1\"/></wp:inline></w:drawing></w:r></w:p>"
        + p("Next", "<w:pStyle w:val=\"Mine\"/>") + "<w:tbl><w:tr><w:tc>\(p("a"))</w:tc><w:tc>\(p("b"))</w:tc></w:tr></w:tbl><w:p><w:hyperlink r:id=\"h1\"><w:r><w:t>site</w:t></w:r></w:hyperlink></w:p>")
    let b = try Converter.read(u, readPictures: false), t = b.chapters.map(text)
    ok(b.chapters.map(\.title) == ["Start", "Next"], "word: headings, including a style based on one", "\(b.chapters.map(\.title))")
    ok(t[0].contains("Claim *here*[^1] added") && t[0].contains("[^1]: Seventh id, first note.") && !t[0].contains("gone"), "word: footnote, italics, tracked changes", t[0])
    ok(b.draft.warnings.contains { $0.contains("tracked changes") }, "word: tracked changes are reported"); ok(t[0].contains("1. First\n2. Second"), "word: numbered list", t[0])
    ok(t[0].contains("![My chart](../images/a.png)"), "word: picture with description", t[0]); ok(t[1].contains("| a | b |") && t[1].contains("[site](https://example.com/)"), "word: table and link", t[1])
}

// MARK: MOBI, built by hand
func be(_ v: Int, _ n: Int) -> Data { Data((0..<n).reversed().map { UInt8(v >> (8 * $0) & 255) }) }
func mobi(_ n: String, _ html: Data, encryption: Int = 0, compression: Int = 1, cp: Int = 65001, pack: (Data) -> Data = { $0 }, images: [Data] = []) -> URL {
    let parts: [Data] = stride(from: 0, to: html.count, by: 4096).map { pack(html.sub($0, min(4096, html.count - $0))) }, title = Data("Hand Book".utf8)
    var h = Data(); for (v, w) in [(compression, 2), (0, 2), (html.count, 4), (parts.count, 2), (4096, 2), (encryption, 2), (0, 2)] { h.append(be(v, w)) }
    h.append(Data("MOBI".utf8)); for v in [232, 2, cp] { h.append(be(v, 4)) }
    h.append(Data(count: 248 - h.count)); func put(_ o: Int, _ v: Int) { h.replaceSubrange(o..<(o + 4), with: be(v, 4)) }
    put(36, 6); put(84, 248); put(88, title.count); put(0x6C, 1 + parts.count); h.append(title)
    let recs: [Data] = [h] + parts + images; var out = Data(count: 60), at = 78 + 8 * recs.count + 2
    out.append(Data("BOOKMOBI".utf8)); out.append(Data(count: 8)); out.append(be(recs.count, 2))
    for r in recs { out.append(be(at, 4)); out.append(be(0, 4)); at += r.count }
    out.append(be(0, 2)); for r in recs { out.append(r) }
    return file(n, out)
}
do {
    var html = "<html><head><guide><reference type=\"toc\" title=\"C\" filepos=AAAAAAAAAA /></guide></head><body><p>Café <i>opening</i> words.</p><mbp:pagebreak/><p><a filepos=BBBBBBBBBB>Alpha</a></p><p><a filepos=CCCCCCCCCC>Beta</a></p><mbp:pagebreak/>"
    let toc = html.range(of: "<p><a filepos=B")!.lowerBound; let tocAt = html[..<toc].utf8.count, a = html.utf8.count; html += "<p>Alpha</p><p>Text of alpha.<sup><a filepos=DDDDDDDDDD>1</a></sup></p><img recindex=\"00001\"/>"; let b = html.utf8.count; html += "<p>Beta</p><p>Text of beta.</p>"; let n = html.utf8.count; html += "<p>1 The alpha note.</p></body></html>"
    for (k, v) in [("AAAAAAAAAA", tocAt), ("BBBBBBBBBB", a), ("CCCCCCCCCC", b), ("DDDDDDDDDD", n)] { html = html.replacingOccurrences(of: k, with: String(format: "%010d", v)) }
    let raw = Data(html.utf8), pic = picture("pic")
    // PalmDOC packing that uses every kind of code: raw letters, literal runs, space pairs and look-back copies.
    func palm(_ d: Data) -> Data { let s = [UInt8](d); var o = [UInt8](), i = 0
        while i < s.count { var best = 0, dist = 0; if i + 3 <= s.count { for p in max(0, i - 2047)..<i { var l = 0; while l < 10, i + l < s.count, s[p + l] == s[i + l] { l += 1 }; if l > best { best = l; dist = i - p } } }
            if best >= 3 { let v = 0x8000 | dist << 3 | (best - 3); o += [UInt8(v >> 8), UInt8(v & 255)]; i += best } else if s[i] == 32, i + 1 < s.count, s[i + 1] >= 0x40, s[i + 1] < 0x80 { o.append(s[i + 1] | 0x80); i += 2 } else if s[i] >= 0x80 { o += [1, s[i]]; i += 1 } else { o.append(s[i]); i += 1 } }
        return Data(o) }
    for (name, c, f) in [("plain.mobi", 1, { $0 }), ("packed.mobi", 2, palm)] as [(String, Int, (Data) -> Data)] {
        let x = try Converter.read(mobi(name, raw, compression: c, pack: f, images: [pic]), readPictures: false), t = all(x)
        ok(x.draft.title == "Hand Book" && t.contains("Café *opening* words."), "\(name): title, accents, italics", t); ok(x.chapters.map(\.title).contains("Alpha") && x.chapters.map(\.title).contains("Beta"), "\(name): chapters from its contents page", "\(x.chapters.map(\.title))")
        ok(t.contains("Text of alpha.[^1]") && t.contains("[^1]: The alpha note."), "\(name): note", t); ok(x.draft.images.count == 1 && t.contains("image-001.png"), "\(name): picture", t) }
    let old = try Converter.read(mobi("old.mobi", "<html><body><p>Caf\u{E9} \u{201C}x\u{201D} words</p></body></html>".data(using: .windowsCP1252)!, cp: 1252), readPictures: false); ok(all(old).contains("Café “x” words"), "mobi: older letter encoding", all(old))
    ok(problem(mobi("locked.azw3", raw, encryption: 2)).contains("copy-protected"), "mobi: protected book is refused"); ok(problem(file("k.azw3", Data("CONT".utf8) + Data(count: 200))).contains("KFX"), "mobi: KFX is explained")
    ok(problem(file("junk.mobi", Data((0..<5000).map { UInt8(($0 * 7919) & 255) }))) != "no error", "mobi: junk is refused"); var cut = try Data(contentsOf: tmp.appendingPathComponent("packed.mobi")); ok(problem(file("cut.mobi", cut.prefix(450))) != "no error", "mobi: half a book is refused")
    let noPic = try Converter.read(file("nopic.mobi", cut.prefix(cut.count - pic.count + 2)), readPictures: false); ok(noPic.draft.warnings.contains { $0.contains("1 picture") }, "mobi: a lost picture is reported", "\(noPic.draft.warnings)")
}

// MARK: PDF
struct T { var s: String, x: CGFloat, y: CGFloat, size: CGFloat = 11, font = "Times-Roman" }
func pdf(_ n: String, password: String? = nil, _ pages: [([T], [(Data, CGRect)])]) -> URL {
    let u = tmp.appendingPathComponent(n); var box = CGRect(x: 0, y: 0, width: 420, height: 600)
    let c = CGContext(u as CFURL, mediaBox: &box, password.map { [kCGPDFContextUserPassword: $0, kCGPDFContextOwnerPassword: $0] as CFDictionary })!
    for (ts, ims) in pages { c.beginPDFPage(nil); for (d, r) in ims { c.draw(OCR.image(d)!, in: r) }
        for t in ts { let l = CTLineCreateWithAttributedString(NSAttributedString(string: t.s, attributes: [.font: NSFont(name: t.font, size: t.size)!])); c.textPosition = CGPoint(x: t.x, y: t.y); CTLineDraw(l, c) }
        c.endPDFPage() }
    c.closePDF(); return u }
/// One line that holds a raised number partway along.
func raised(_ a: String, _ n: String, _ b: String, _ x: CGFloat, _ y: CGFloat) -> [T] {
    let w = { (s: String, z: CGFloat) in NSAttributedString(string: s, attributes: [.font: NSFont(name: "Times-Roman", size: z)!]).size().width }
    return [T(s: a, x: x, y: y), T(s: n, x: x + w(a, 11), y: y + 4, size: 6.5)] + (b.isEmpty ? [] : [T(s: b, x: x + w(a, 11) + w(n, 6.5), y: y)]) }
let fill = ["The river ran past the old stone mill and the", "miller watched it every single morning before", "the first carts came down from the hill with", "grain for the town, which was always hungry."]
func para(_ y: CGFloat) -> [T] { fill.enumerated().map { T(s: $1, x: $0 == 0 ? 60 : 48, y: y - CGFloat($0) * 14) } }
do {
    // Headers, printed numbers, chapters, a word split over two lines, a sentence over two pages, notes that restart.
    var pages: [([T], [(Data, CGRect)])] = []
    for ch in 1...3 { for k in 0..<2 { let no = 10 + pages.count; var t = [T(s: "The Mill Book", x: 170, y: 575, size: 9), T(s: "\(no)", x: 205, y: 22, size: 9)]
        if k == 0 { t += [T(s: "Chapter \(ch)", x: 48, y: 530, size: 22, font: "Times-Bold")] + raised("Fact one of chapter \(ch)", "1", " is stated here with some", 60, 490) + [T(s: "extra-", x: 48, y: 476), T(s: "ordinary care by the author.", x: 48, y: 462)] + para(448) + [T(s: "This sentence starts on one page and", x: 60, y: 392)] }
        else { t += [T(s: "finishes on the next one, unit \(ch).", x: 48, y: 530)] + para(516) + raised("Fact two of chapter \(ch)", "2", ch == 1 ? "" : " and more words follow", 60, 455) + para(441) + (ch == 3 ? [] : raised("Fact three of chapter \(ch)", "3", "", 60, 380)) }
        pages.append((t, [])) } }
    var notes = [T(s: "Notes", x: 48, y: 530, size: 22, font: "Times-Bold"), T(s: "The Mill Book", x: 170, y: 575, size: 9), T(s: "16", x: 205, y: 22, size: 9)]; var y: CGFloat = 500
    for ch in 1...3 { notes.append(T(s: "Chapter \(ch)", x: 48, y: y, size: 11, font: "Times-Bold")); y -= 16; for n in 1...(ch == 3 ? 2 : 3) { notes.append(T(s: "\(n). Source \(ch)-\(n), a journal.", x: 48, y: y)); y -= 14 } }
    pages.append((notes, []))
    let b = try Converter.read(pdf("book.pdf", pages), readPictures: false), t = b.chapters.map(text), whole = all(b)
    ok(b.chapters.map(\.title).prefix(3) == ["Chapter 1", "Chapter 2", "Chapter 3"], "pdf: chapters from type size", "\(b.chapters.map(\.title))")
    ok(!whole.contains("The Mill Book"), "pdf: running header removed"); ok(whole.contains("<!-- p. 10 -->") && whole.contains("<!-- p. 15 -->") && !whole.contains("p. 1 -->"), "pdf: printed page numbers used", whole)
    ok(whole.contains("extraordinary care"), "pdf: word rejoined over a line break", t[0]); ok(whole.contains("starts on one page and <!-- p. 11 --> finishes on the next"), "pdf: sentence rejoined over a page", t[0])
    ok(whole.contains("hungry.\n\n"), "pdf: paragraphs separated")
    for ch in 1...3 where t.count >= 3 { let want = (1...(ch == 3 ? 2 : 3)).allSatisfy { t[ch - 1].contains("[^\($0)]: Source \(ch)-\($0), a journal.") }; ok(want && t[ch - 1].contains("Fact one of chapter \(ch)[^1] is"), "pdf: restarting notes go to the right chapter (\(ch))", t[ch - 1]) }
    ok(!b.draft.warnings.contains { $0.contains("missing") }, "pdf: nothing reported lost", "\(b.draft.warnings)")

    // Lists whose counts don't agree with the text must not be linked.
    var odd = pages; odd[6].0 = notes.filter { !$0.s.contains("Chapter") && !$0.s.contains("Source 1") && !$0.s.contains("Source 2-3") && !$0.s.contains("Source 3") }
    let o = try Converter.read(pdf("odd.pdf", odd), readPictures: false); ok(!all(o).contains("[^1]: Source") && o.draft.warnings.contains { $0.contains("safely matched") }, "pdf: doubtful notes are left unlinked and reported", all(o) + "\(o.draft.warnings)")

    // "Ibid." at the foot of three full pages is a note, not a footer.
    var ib: [([T], [(Data, CGRect)])] = [], n = 0
    for k in 0..<4 { var t = k == 0 ? [T(s: "Notes", x: 48, y: 560, size: 22, font: "Times-Bold")] : []; for r in 0..<34 { n += 1; t.append(T(s: "\(n)", x: 48, y: 530 - CGFloat(r) * 15)); t.append(T(s: r == 33 ? "Ibid." : "Title number \(n) of the series, London.", x: 72, y: 530 - CGFloat(r) * 15)) }; ib.append((t, [])) }
    let i = all(try Converter.read(pdf("ibid.pdf", ib), readPictures: false)); ok(i.matches("34\\\\\\. Ibid") && i.matches("102\\\\\\. Ibid") && i.contains("136\\. Ibid."), "pdf: repeated last lines of notes are kept", i)

    // Two columns.
    var L = [T(s: "Magazine piece", x: 40, y: 560, size: 20, font: "Times-Bold")]; for k in 0..<20 { L.append(T(s: "left column line \(k) words", x: 40, y: 520 - CGFloat(k) * 14)); L.append(T(s: "right column line \(k) words", x: 225, y: 520 - CGFloat(k) * 14)) }
    let two = all(try Converter.read(pdf("two.pdf", [(L, [])]), readPictures: false)); ok((two.range(of: "left column line 19")?.lowerBound ?? two.endIndex) < (two.range(of: "right column line 0")?.lowerBound ?? two.startIndex), "pdf: columns read one after the other", two)

    // A picture with a caption, and a page that is only a scan.
    let cap = pdf("pic.pdf", [([T(s: "Heading here", x: 48, y: 560, size: 20)] + para(530) + para(474) + [T(s: "Sales by year, in tons", x: 60, y: 268, size: 8)] + para(240), [(picture("Total sales rose sharply"), CGRect(x: 60, y: 285, width: 280, height: 70))]), ([], [(picture("This scanned page says the harvest was poor that year.", 1200, 1700, size: 36), CGRect(x: 0, y: 0, width: 420, height: 600))])])
    let c = try Converter.read(cap), ct = all(c); ok(c.draft.images.count == 1 && ct.contains("Caption: Sales by year, in tons"), "pdf: picture and caption", ct); ok(ct.lowercased().contains("machine-read):** total sales rose sharply"), "pdf: words in a picture, marked", ct)
    ok(ct.lowercased().replacing("\\s+", " ").contains("the harvest was poor") && ct.contains("p. 2, machine-read") && c.draft.warnings.contains { $0.contains("read by machine") }, "pdf: scanned page is read and marked", ct)
    let sheet = (picture("x", 420, 600), CGRect(x: 0, y: 0, width: 420, height: 600)); let sc = try Converter.read(pdf("ocrd.pdf", [(para(500) + para(444), [sheet]), (para(500) + para(444), [sheet])]), readPictures: false)
    ok(all(sc).contains("The river ran past") && sc.draft.warnings.contains { $0.contains("another program") }, "pdf: a scan that already has text is used and flagged", all(sc) + "\(sc.draft.warnings)")
    let bl = try Converter.read(pdf("blank.pdf", [([], []), (para(500), [])]), readPictures: false); ok(!bl.draft.warnings.contains { $0.contains("made of pictures") }, "pdf: a blank page isn't called a scan", "\(bl.draft.warnings)")
    ok(problem(pdf("locked.pdf", password: "abc", [(para(500), [])])).contains("password"), "pdf: locked file is explained"); ok(problem(file("bad.pdf", "%PDF-nope")) != "no error", "pdf: damaged file is refused")
}

// MARK: Plain documents
do {
    let b = try Converter.read(file("t.txt", "Chapter 1\n\nIt was 5 * 3 = 15 and\nmore on it.\n\n1984. A year.\n\nChapter 2\n\nEnd.")); ok(b.chapters.count == 2 && all(b).contains("5 \\* 3 = 15 and more on it.") && all(b).contains("1984\\. A year."), "text: chapters, joined lines, symbols kept literal", all(b))
    let latin = try Converter.read(file("l.txt", "Caf\u{E9} life is good here".data(using: .windowsCP1252)!)); ok(all(latin).contains("Café life"), "text: older encoding")
    let m = try Converter.read(file("m.md", "---\ntitle: My Piece\n---\n# A\n\n- *x*\n\n```\n# not a heading\n```\n\n# B\n\ntext")); ok(m.draft.title == "My Piece" && m.chapters.map(\.title) == ["A", "B"] && all(m).contains("- *x*") && all(m).contains("# not a heading"), "markdown: passed through", all(m))
    let h = try Converter.read(file("h.html", "<title>Page</title><h1>Top</h1><p>One &mdash; two</p><script>bad()</script><img src=\"https://example.com/x.png\">")); ok(all(h).contains("One — two") && !all(h).contains("bad()") && h.draft.warnings.contains { $0.contains("fetch") }, "web page: text, no scripts, nothing fetched", all(h) + "\(h.draft.warnings)")
    let s = NSMutableAttributedString(string: "Big Title\n", attributes: [.font: NSFont.systemFont(ofSize: 24)]); s.append(NSAttributedString(string: "Body words that go on for a while in this paragraph.\n", attributes: [.font: NSFont.systemFont(ofSize: 12)]))
    let r = try Converter.read(file("r.rtf", s.rtf(from: NSRange(location: 0, length: s.length), documentAttributes: [:])!)); ok(r.chapters.first?.title == "Big Title" && all(r).contains("Body words"), "rtf: heading and text", all(r))
    ok(problem(file("e.txt", "")).contains("empty"), "empty file is explained"); ok(problem(file("x.xyz", "a")).contains("doesn't read"), "unknown format is explained"); ok(problem(tmp.appendingPathComponent("gone.pdf")).contains("can't open"), "missing file is explained")
}

// MARK: Library
do {
    let lib = Library(tmp.appendingPathComponent("Library")), src = file("My Book.md", "# One\n\nfirst text\n\n# Two\n\nsecond text"), before = try Data(contentsOf: src)
    let r = try Converter.convert(src, into: lib), dir = lib.root.appendingPathComponent("My Book"); func rd(_ n: String) -> String { (try? String(contentsOf: dir.appendingPathComponent(n), encoding: .utf8)) ?? "" }
    ok(r.chapters == 2 && rd("chapters/01-one.md").contains("# One\n\nfirst text") && rd("book.md").contains("(chapters/02-two.md)"), "library: files written", rd("book.md")); ok((try? String(contentsOf: lib.root.appendingPathComponent("INDEX.md"), encoding: .utf8))?.contains("[My Book](My%20Book/book.md)") ?? false, "library: index lists the book")
    try "my notes".write(to: dir.appendingPathComponent("notes.md"), atomically: true, encoding: .utf8); try (rd("chapters/01-one.md") + "MY EDIT").write(to: dir.appendingPathComponent("chapters/01-one.md"), atomically: true, encoding: .utf8)
    let ix = lib.root.appendingPathComponent("INDEX.md"); try ((try String(contentsOf: ix, encoding: .utf8)) + "\nMy own line\n").write(to: ix, atomically: true, encoding: .utf8)
    try Data("# One\n\nnew text".utf8).write(to: src); let r2 = try Converter.convert(src, into: lib)
    ok(rd("notes.md") == "my notes", "library: notes are never touched"); ok(rd("chapters/01-one (your edits).md").contains("MY EDIT") && rd("chapters/01-one.md").contains("new text"), "library: an edited file is kept beside the new one"); ok(r2.warnings.contains { $0.contains("your edits") }, "library: and reported", "\(r2.warnings)")
    ok(!fm.fileExists(atPath: dir.appendingPathComponent("chapters/02-two.md").path), "library: old untouched chapter is cleared"); ok((try String(contentsOf: ix, encoding: .utf8)).contains("My own line"), "library: your words in the index survive")
    try before.write(to: src); let other = file("other/My Book.md", "# Else\n\nhi"); let r3 = try Converter.convert(other, into: lib); ok(r3.folder == "My Book (2)", "library: two books with one title stay apart", r3.folder)
    let mine = lib.root.appendingPathComponent("Diary"); try fm.createDirectory(at: mine, withIntermediateDirectories: true); try "secret".write(to: mine.appendingPathComponent("book.md"), atomically: true, encoding: .utf8); let r4 = try Converter.convert(file("Diary.md", "# X\n\ny"), into: lib)
    ok(try r4.folder == "Diary (2)" && (String(contentsOf: mine.appendingPathComponent("book.md"), encoding: .utf8)) == "secret", "library: a folder Digby didn't make is left alone"); ok(try Data(contentsOf: src) == before, "library: the original is unchanged")
    ok(Library.folderName("../a/b: c?") == "a b c" && Library.slug("Émile’s “Tale”") == "emiles-tale", "library: safe names", Library.folderName("../a/b: c?") + Library.slug("Émile’s “Tale”"))
    ok(Converter.gather([lib.root, src]).contains { $0.lastPathComponent == "My Book.md" }, "folders and files are gathered")
}
// MARK: Marks
func read(_ u: URL) -> String { (try? String(contentsOf: u, encoding: .utf8)) ?? "" }
func files(_ d: URL) -> [String] { (try? fm.contentsOfDirectory(atPath: d.path)) ?? [] }

/// Writes a one-page PDF by hand, so the marks have exactly the structure the apps use.
func marked(_ lines: [(String, Double)], _ ann: [(CGRect, String, Double)], extra: [String] = []) -> URL {
    var objs = ["<</Type/Catalog/Pages 2 0 R>>", "<</Type/Pages/Kids[3 0 R]/Count 1>>"]; let first = 6, all = ann.count
    let refs = (0..<all).map { "\(first + $0 * 2) 0 R" } + extra.indices.map { "\(first + all * 2 + $0) 0 R" }
    objs.append("<</Type/Page/Parent 2 0 R/MediaBox[0 0 400 600]/Contents 4 0 R/Resources<</Font<</F 5 0 R>>>>/Annots[\(refs.joined(separator: " "))]>>")
    let c = "BT /F 12 Tf " + lines.map { "1 0 0 1 50 \($0.1) Tm (\($0.0)) Tj" }.joined(separator: " ") + " ET"; objs.append("<</Length \(c.utf8.count)>>stream\n\(c)\nendstream"); objs.append("<</Type/Font/Subtype/Type1/BaseFont/Courier/Encoding/WinAnsiEncoding>>")
    for (i, a) in ann.enumerated() { let r = "[\(a.0.minX) \(a.0.minY) \(a.0.maxX) \(a.0.maxY)]"; objs.append("<</Type/Annot/Subtype/Stamp/Rect\(r)/CA \(a.2)/AP<</N \(first + i * 2 + 1) 0 R>>>>"); objs.append("<</Type/XObject/Subtype/Form/BBox\(r)/Resources<</ExtGState<</G<</CA \(a.2)>>>>>>/Length \(a.1.utf8.count + 6)>>stream\n/G gs \(a.1)\nendstream") }
    objs += extra; var o = "%PDF-1.4\n", at: [Int] = []; for (i, x) in objs.enumerated() { at.append(o.utf8.count); o += "\(i + 1) 0 obj\n\(x)\nendobj\n" }
    let x = o.utf8.count; o += "xref\n0 \(objs.count + 1)\n0000000000 65535 f \n" + at.map { String(format: "%010d 00000 n \n", $0) }.joined() + "trailer<</Size \(objs.count + 1)/Root 1 0 R>>\nstartxref\n\(x)\n%%EOF"; return file("marked-\(UUID().uuidString).pdf", Data(o.utf8)) }
func path(_ p: [(Double, Double)], _ w: Double, _ c: String) -> String { "\(c) RG \(w) w \(p[0].0) \(p[0].1) m " + p.dropFirst().map { "\($0.0) \($0.1) l" }.joined(separator: " ") + " S" }
func full(_ p: [(Double, Double)], _ w: Double, _ c: String, _ a: Double) -> (CGRect, String, Double) { let x = p.map(\.0), y = p.map(\.1); return (CGRect(x: x.min()! - w, y: y.min()! - w, width: x.max()! - x.min()! + 2 * w, height: y.max()! - y.min()! + 2 * w), path(p, w, c), a) }
let prose = ["The quick brown fox jumps over", "lazy dogs while seven wizards", "mix strange potions beneath the", "ancient bridge near our village", "where nobody ever walks alone", "after midnight without lantern"], rows = prose.enumerated().map { ($0.element, 500 - Double($0.offset) * 24) }
let ch = 7.2   // width of one Courier letter at 12 pt
func pos(_ row: Int, _ from: Int, _ to: Int) -> (Double, Double, Double) { (50 + Double(from) * ch, 50 + Double(to) * ch, rows[row].1) }
func wave(_ a: Double, _ b: Double, _ y: Double) -> [(Double, Double)] { stride(from: a, through: b, by: 1).map { ($0, y + 1.1 * sin($0)) } }
func ring(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double) -> [(Double, Double)] { stride(from: 0, through: 6.4, by: 0.1).map { (x + rx * cos($0), y + ry * sin($0)) } }
let q0 = pos(0, 4, 19), q1 = pos(1, 0, 9), q2 = pos(2, 4, 19), q3 = pos(3, 8, 14), q4 = pos(4, 6, 17)
let strokes = [
    full([(q0.0, q0.2 + 4), (q0.1, q0.2 + 4)], 12, "0.94 1 0", 0.498),          // yellow over "quick brown fox"
    full([(q1.0, q1.2 + 4), (q1.1, q1.2 + 4)], 12, "1 0.38 0.39", 0.498),       // red over "lazy dogs"
    full([(q2.0, q2.2 - 3), (q2.1, q2.2 - 4)], 0.8, "0 0 0", 1),                // straight underline: "strange potions"
    full(ring((q3.0 + q3.1) / 2, q3.2 + 4, 32, 11), 0.8, "0 0 0", 1),           // ring round "bridge"
    full(wave(q4.0, q4.1, q4.2 - 4), 0.8, "0 0 0", 1),                          // wavy underline: "nobody ever"
    full([(300, 420), (306, 440), (312, 420), (303, 432), (311, 432)], 1, "1 0 0", 1), full([(322, 420), (322, 440), (334, 440), (334, 420)], 1, "1 0 0", 1), full([(344, 420), (350, 440), (356, 420)], 1, "1 0 0", 1)]   // red writing beside the text
let vec = marked(rows, strokes, extra: ["<</Type/Annot/Subtype/Highlight/Rect[50 375 300 395]/C[0 0.8 0.2]/QuadPoints[50 392 \(50 + 14 * ch) 392 50 376 \(50 + 14 * ch) 376]>>", "<</Type/Annot/Subtype/Text/Rect[350 500 370 520]/Contents(check this date)>>"])
do {
    let set = try MarkReader.read(marked: vec, clean: nil, book: try Converter.read(vec)); func has(_ k: Mark.Kind, _ t: String, _ c: String? = nil) -> Bool { set.marks.contains { $0.kind == k && $0.text == t && (c == nil || $0.color == c) } }
    ok(has(.highlight, "quick brown fox", "yellow"), "marks: yellow highlighter stroke"); ok(has(.highlight, "lazy dogs", "red"), "marks: red highlighter stroke")
    ok(has(.underline, "strange potions"), "marks: hand-drawn underline"); ok(has(.underline, "nobody ever"), "marks: wavy underline"); ok(has(.circle, "bridge"), "marks: ring round a word")
    ok(has(.highlight, "after midnight", "green"), "marks: standard PDF highlight"); ok(set.marks.contains { $0.kind == .comment && $0.reading == "check this date" }, "marks: typed note")
    let n = set.marks.filter { $0.kind == .note || $0.kind == .symbol }; ok(n.count == 1 && set.pictures.count == 1, "marks: writing stays one note (\(n.count))"); ok(n.first?.color == "red", "marks: coloured pen")
    ok(set.marks.filter { [.highlight, .underline, .circle].contains($0.kind) }.count == 6, "marks: nothing invented"); ok(!set.marks.contains(where: \.machineRead), "marks: clean text isn't labelled machine-read")

    // Into the library, and again: what the reader changed must survive.
    let l = Library(tmp.appendingPathComponent("marks-lib")), rep = try l.write(try Converter.read(vec), source: vec), m = try l.write(set, into: rep), dir = l.root.appendingPathComponent(rep.folder), md = dir.appendingPathComponent("my-marks.md")
    ok(m.highlights == 3 && m.underlines == 2 && m.circles == 1, "marks: counts in the report"); let t = read(md); ok(t.contains("**Highlight, yellow:** quick brown fox"), "marks: file lists the highlight"); ok(t.contains("](handwriting/"), "marks: file links the picture"); ok(read(dir.appendingPathComponent("book.md")).contains("(my-marks.md)"), "marks: book page points to them")
    ok(try l.write(set, into: try l.write(try Converter.read(vec), source: vec)).saved.isEmpty && read(md) == t, "marks: a second run changes nothing"); ok(read(dir.appendingPathComponent("book.md")).contains("(my-marks.md)"), "marks: link survives reconverting")
    let user = dir.appendingPathComponent("notes.md"); try "mine".write(to: user, atomically: true, encoding: .utf8)
    try t.replacingOccurrences(of: "Rough reading: ", with: "Reading: check against 1906 edition, was ").write(to: md, atomically: true, encoding: .utf8); let again = try l.write(set, into: rep)
    ok(read(md).contains("Reading: check against 1906 edition"), "marks: a corrected reading is kept"); ok(again.saved.isEmpty, "marks: a correction alone needs no second copy"); try (read(md) + "\nmy own line\n").write(to: md, atomically: true, encoding: .utf8); let third = try l.write(set, into: rep); ok(!third.saved.isEmpty && !read(md).contains("my own line") && read(md).contains("1906 edition") && files(dir).contains { $0.contains("my-marks (your edits)") }, "marks: an edited file is set aside, not lost"); ok(read(user) == "mine", "marks: the reader's notes are untouched")
} catch { ok(false, "marks: \(error)") }

// The same page flattened to a picture, with and without a clean copy.
do {
    let page = PDFDocument(url: marked(rows, strokes))!.page(at: 0)!, b = page.bounds(for: .mediaBox), im = PDFReader.render(page, b, 3)!, clean = marked(rows, [])
    let flatURL = tmp.appendingPathComponent("flat.pdf"); var box = b; let c = CGContext(flatURL as CFURL, mediaBox: &box, nil)!; c.beginPDFPage(nil); c.draw(im, in: CGRect(x: 6, y: -4, width: 400, height: 600)); c.endPDFPage(); c.closePDF()   // shifted a little, as real exports are
    for (name, cl) in [("with a clean copy", clean as URL?), ("without a clean copy", nil)] {
        let set = try MarkReader.read(marked: flatURL, clean: cl, book: try Converter.read(cl ?? flatURL)); func has(_ k: Mark.Kind, _ t: String, _ c: String? = nil) -> Bool { set.marks.contains { $0.kind == k && $0.text.contains(t) && (c == nil || $0.color == c) } }
        ok(has(.highlight, "quick brown fox", "yellow"), "flat \(name): yellow"); ok(has(.highlight, "lazy dogs", "red"), "flat \(name): red"); ok(has(.underline, "strange potions"), "flat \(name): underline"); ok(has(.underline, cl == nil ? "nobody" : "nobody ever"), "flat \(name): wavy underline"); ok(!has(.underline, "bridge"), "flat \(name): a ring isn't an underline"); ok(has(.circle, "bridge"), "flat \(name): ring")
        ok(set.marks.filter { $0.kind == .note || $0.kind == .symbol }.count == 1, "flat \(name): one note, no false ones (\(set.marks.filter { $0.kind == .note || $0.kind == .symbol }.count))")
        ok(set.marks.filter { !$0.text.isEmpty }.allSatisfy { $0.machineRead == (cl == nil) }, "flat \(name): machine-read label") }
    let none = try MarkReader.read(marked: clean, clean: nil, book: try Converter.read(clean)); ok(none.marks.isEmpty && none.warnings.contains { $0.contains("No marks") }, "marks: an unmarked PDF says so", "\(none.marks) \(none.warnings)")
    ok((try? MarkReader.read(marked: file("a.txt", "x"), clean: nil, book: try Converter.read(clean))) == nil, "marks: only PDFs, explained")
} catch { ok(false, "flat: \(error)") }
quoteTests()
handwritingTests()
shelfTests(vec)
editTests(vec)
trapTests()
try? fm.removeItem(at: tmp)
print(failures.isEmpty ? "✓ \(passed) checks passed" : "✗ \(failures.count) failed, \(passed) passed"); exit(failures.isEmpty ? 0 : 1)
