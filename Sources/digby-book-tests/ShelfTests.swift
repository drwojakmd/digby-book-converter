import Foundation
import PDFKit
@testable import DigbyBookCore

/// The side of the library the app reads: books, marks, corrections, color meanings, and a first look at a file.
func shelfTests(_ markedPDF: URL) {
    do {
        let l = Library(tmp.appendingPathComponent("shelf")); ok(l.books().isEmpty, "shelf: no library yet is simply empty")
        let md = file("shelf-src/A Book.md", "---\ntitle: A \"Quoted\" Book\nauthor: Ann Author\n---\n# One\n\nfirst words here\n\n# Two\n\nmore words here"); _ = try Converter.convert(md, into: l)
        let r = try l.write(try Converter.read(markedPDF), source: markedPDF), set = try MarkReader.read(marked: markedPDF, clean: nil, book: try Converter.read(markedPDF)); _ = try l.write(set, into: r, marked: markedPDF)
        let b = l.books(); ok(b.count == 2 && b.contains { $0.title == "A \"Quoted\" Book" && $0.report.author == "Ann Author" && !$0.hasMarks } && b.contains(where: \.hasMarks), "shelf: lists both books", "\(b)")
        let a = b.first { !$0.hasMarks }!, m = b.first(where: \.hasMarks)!; ok(l.chapters(of: a).map(\.title) == ["One", "Two"] && l.chapters(of: a).allSatisfy { fm.fileExists(atPath: l.folder(of: a).appendingPathComponent($0.file).path) }, "shelf: chapters in order", "\(l.chapters(of: a))")
        ok(l.marks(of: a) == nil, "shelf: a book without marks has none"); ok(m.pageLabels.count == 1, "shelf: page labels are kept for PDFs")
        guard let s = l.marks(of: m), let note = s.items.first(where: { $0.mark.kind == .note }), let pic = note.mark.picture else { return ok(false, "shelf: marks can be read back") }
        ok(s.items.count == set.marks.count && s.file == markedPDF.standardizedFileURL.path && s.corrected.isEmpty, "shelf: marks can be read back")
        ok(note.spot.map { $0.count == 4 && $0.allSatisfy { (-0.01...1.01).contains($0) } } ?? false, "shelf: a note knows its place on the page", "\(String(describing: note.spot))")
        try l.correct(pic, to: "see *page* 9\nand 10", in: m); ok(l.marks(of: m)?.corrected[pic] == "see *page* 9 and 10", "shelf: a correction is saved and read back", "\(String(describing: l.marks(of: m)?.corrected))")
        _ = try l.write(set, into: r, marked: markedPDF); ok(l.marks(of: m)?.corrected[pic] == "see *page* 9 and 10", "shelf: a correction survives collecting the marks again")
        try l.correct(pic, to: " ", in: m); ok(l.marks(of: m)?.corrected.isEmpty == true, "shelf: an empty correction puts the rough reading back")
        ok((try? l.correct("nope.png", to: "x", in: m)) == nil, "shelf: correcting a missing note is refused")

        let index = l.root.appendingPathComponent("INDEX.md"); try (read(index) + "\nmy own line\n").write(to: index, atomically: true, encoding: .utf8)
        try l.setColors(["yellow": "Key point", "red": "  "]); try l.setColors(["yellow": "Main idea"]); let t = read(index)
        ok(l.colors() == ["yellow": "Main idea"] && t.contains("- Yellow: Main idea") && !t.contains("Key point") && t.contains("my own line"), "shelf: color meanings are listed once", t)
        _ = try Converter.convert(md, into: l); ok(read(index).contains("Main idea"), "shelf: color meanings survive another conversion"); try l.setColors([:]); ok(!read(index).contains("highlight colors") && read(index).contains("my own line"), "shelf: color meanings can be removed")

        // Many conversions at once must all end up in the list, each in its own folder.
        let many = Library(tmp.appendingPathComponent("many")), src = (0..<12).map { file("many-src/\($0)/Same Title.md", "# Part\n\nbook number \($0)") }
        DispatchQueue.concurrentPerform(iterations: 12) { _ = try? Converter.convert(src[$0], into: many) }
        ok(many.books().count == 12 && read(many.root.appendingPathComponent("INDEX.md")).components(separatedBy: "Same%20Title").count == 13, "shelf: twelve conversions at once, none lost", "\(many.books().count)")

        let p = Peek(markedPDF); ok(p.isPDF && p.marked && !p.scanned && p.length == "1 page", "peek: a marked PDF", "\(p)"); ok(Peek(file("x.kfx", "x")).quality == .no && Peek(file("e.epub", "")).quality == .no && Peek(file("bad.pdf", "nope")).quality == .no, "peek: files Digby can't open say why"); ok(Peek(md).quality == .good, "peek: Markdown")
    } catch { ok(false, "shelf: \(error)") }
}

func editTests(_ markedPDF: URL) {
    do {
        let l = Library(tmp.appendingPathComponent("edits")), book = try Converter.read(markedPDF), r = try l.write(book, source: markedPDF), set = try MarkReader.read(marked: markedPDF, clean: nil, book: book); _ = try l.write(set, into: r, marked: markedPDF)
        let b = l.books()[0], dir = l.folder(of: b); func md() -> String { read(dir.appendingPathComponent("my-marks.md")) }; func items() -> [ShelfMarks.Item] { l.marks(of: b)?.items ?? [] }; let before = md(), n = items().count
        let hl = items().first { $0.mark.text == "quick brown fox" }!; var m = hl.mark; m.text = "quick brown fox jumps"; m.color = "green"; try l.edit(hl, to: m, in: b)
        ok(md().contains("**Highlight, green:** quick brown fox jumps") && items().count == n, "edits: a mark's words and color can be changed", md())
        let again = items().first { $0.mark.text == "quick brown fox jumps" }!; m.color = "blue"; try l.edit(again, to: m, in: b); ok(try md().contains("Highlight, blue") && l.edits(dir).count == 1, "edits: changing it twice is still one edit")
        try l.edit(items().first { $0.mark.text == "lazy dogs" }!, to: nil, in: b); ok(!md().contains("lazy dogs") && items().count == n - 1, "edits: a false mark can be removed")
        let note = items().first { $0.mark.kind == .note }!, pic = dir.appendingPathComponent("handwriting/" + note.mark.picture!); try l.edit(note, to: nil, in: b); ok(!md().contains("](handwriting/") && fm.fileExists(atPath: pic.path), "edits: removing a note keeps its picture, so it can come back")
        var add = Mark(kind: .underline); add.text = "ancient bridge near"; add.page = hl.mark.page; add.sheet = 1; try l.edit(nil, to: add, in: b); ok(md().contains("**Underlined:** ancient bridge near"), "edits: a missed mark can be added")
        _ = try l.write(set, into: try l.write(book, source: markedPDF), marked: markedPDF); let t = md(); ok(t.contains("Highlight, blue:** quick brown fox jumps") && !t.contains("lazy dogs") && t.contains("ancient bridge near") && !t.contains("](handwriting/"), "edits: all of them survive collecting the marks again", t)
        try l.undoEdits(in: b, items().first { $0.mark.text == "quick brown fox jumps" }!.edit); ok(md().contains("Highlight, yellow:** quick brown fox\n"), "edits: one can be undone"); try l.undoEdits(in: b); ok(md() == before, "edits: undoing everything gives the first file back", md())
        try l.correct(note.mark.picture!, to: "my reading", in: b); try l.edit(items().first { $0.mark.text == "lazy dogs" }!, to: nil, in: b); ok(md().contains("Reading: my reading"), "edits: a corrected reading survives another edit")

        // A library saved by an earlier version, and one that can't be read.
        let mj = dir.appendingPathComponent(".marks.json"), good = try Data(contentsOf: mj); var j = try JSONSerialization.jsonObject(with: good) as! [String: Any]
        j["items"] = (j["items"] as! [[String: Any]]).map { i -> [String: Any] in var i = i, k = i["mark"] as! [String: Any]; k["spot"] = nil; k["machineRead"] = nil; i["mark"] = k; return i }
        try JSONSerialization.data(withJSONObject: j).write(to: mj); ok(items().count == n - 1, "marks: files saved by an earlier version still open", "\(items().count) of \(n - 1)")
        let kept = md(); try Data("{broken".utf8).write(to: mj); ok((try? l.edit(nil, to: add, in: b)) == nil && md() == kept, "marks: nothing is saved over marks that can't be read")
        try good.write(to: mj); let ej = dir.appendingPathComponent(".mark-edits.json"), hadEdits = try Data(contentsOf: ej); try Data("{broken".utf8).write(to: ej)
        ok((try? l.edit(nil, to: add, in: b)) == nil && read(ej) == "{broken" && md() == kept, "marks: nor over changes that can't be read"); try hadEdits.write(to: ej)

        let kin = "\u{FEFF}The Case: A Study (Smith, Ann)\r\n- Your Highlight on page 12 | location 170-172 | Added on Monday, March 2, 2026 9:01:02 AM\r\n\r\nfirst try at words\r\n==========\r\nThe Case: A Study (Smith, Ann)\r\n- Your Highlight on page 12 | location 170-173 | Added on Monday, March 2, 2026 9:01:09 AM\r\n\r\nfirst try at words, longer\r\n==========\r\nThe Case: A Study (Smith, Ann)\r\n- Your Note on page 12 | location 172 | Added on Monday, March 2, 2026 9:02:00 AM\r\n\r\ncheck this\r\n==========\r\nThe Case: A Study (Smith, Ann)\r\n- Your Bookmark on location 300 | Added on Monday, March 2, 2026 9:03:00 AM\r\n\r\n\r\n==========\r\nOther Book (Lee (ed.))\r\n- Your Highlight on location 5-6 | Added on Monday, March 2, 2026 9:04:00 AM\r\n\r\nother words\r\n==========\r\n"
        let c = try Clippings.read(file("My Clippings.txt", kin)); ok(c.count == 2 && c[0].author == "Ann Smith" && c[0].marks.count == 2 && c[0].marks[0].text == "first try at words, longer" && c[0].marks[1].reading == "check this" && c[1].marks[0].page == "location 5" && c[1].author == "Lee (ed.)", "Kindle: clippings are read", "\(c)")
        let cb = file("edits-src/case.md", "---\ntitle: The Case\nauthor: Ann Smith\n---\n# One\n\nfirst try at words, longer"); _ = try Converter.convert(cb, into: l); let shelf = l.books(), hit = Clippings.match(c[0], in: shelf); ok(hit?.title == "The Case" && Clippings.match(c[1], in: shelf) == nil, "Kindle: matched to the right book")
        if let hit { ok(try l.add(c[0].marks, to: hit, from: "My Clippings.txt") == 2 && l.add(c[0].marks, to: hit, from: "My Clippings.txt") == 0, "Kindle: adding twice adds nothing"); let t = read(l.folder(of: hit).appendingPathComponent("my-marks.md")); ok(t.contains("## Page 12") && t.contains("first try at words, longer") && t.contains("**Typed note:** check this") && l.books().first { $0.folder == hit.folder }!.hasMarks && read(l.folder(of: hit).appendingPathComponent("book.md")).contains("(my-marks.md)"), "Kindle: highlights reach my-marks.md", t) }
        ok((try? Clippings.read(file("other.txt", "hello"))) == nil, "Kindle: another text file is refused")

        let table = (0..<6).map { r in ("Row\(r)       \(r * 7 + 11).2       \(r + 40)%       0.0\(r + 1)", 480 - Double(r) * 20) }; ok(try Converter.read(marked([("Results of the first trial follow here", 520)] + table, [])).draft.warnings.contains { $0.contains("table") }, "PDF: a page with a table is pointed out")
        ok(try !book.draft.warnings.contains { $0.contains("table") } && !(Converter.read(marked((0..<8).map { ("In 19\(10 + $0) there were 12 or 14 ships of 200 tons", 500 - Double($0) * 20) }, [])).draft.warnings.contains { $0.contains("table") }), "PDF: figures in sentences aren't a table")
    } catch { ok(false, "edits: \(error)") }
}

/// A file someone else made must not be able to pull other files from this Mac into the book.
func trapTests() {
    let secret = file("trap/secret.txt", "PRIVATE-WORDS")
    let x = "<!DOCTYPE w:document [<!ENTITY loc SYSTEM \"\(secret.absoluteString)\">]><w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body><w:p><w:r><w:t>Before &loc; after</w:t></w:r></w:p></w:body></w:document>"
    let l = Library(tmp.appendingPathComponent("trap-lib")); let r = try? Converter.convert(zip("trap/a.docx", [("word/document.xml", Data(x.utf8))]), into: l)
    let t = r.map { read(l.root.appendingPathComponent($0.folder + "/chapters/01-a.md")) } ?? ""; ok(!t.contains("PRIVATE-WORDS") && t.contains("Before"), "privacy: a Word file can't pull in another file from this Mac", t)
}
