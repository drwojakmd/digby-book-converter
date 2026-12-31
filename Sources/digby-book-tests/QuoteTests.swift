import Foundation
@testable import DigbyBookCore

/// A repeatable stream of random numbers, so a failure can be run again.
struct Dice: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) } }

/// Takes real passages, changes them, and makes sure none of the changed ones is called exact.
/// The referee is separate, simpler code: a changed passage may only pass if those very words are somewhere in the library.
struct Tamper {
    let checker: QuoteChecker, passages: [[String]], pool: [String], corpus: Set<String>, texts: [String]
    static func bare(_ s: String) -> String { s.replacing("[^\\p{L}\\p{N}'’%$£€.+<>=−/-]+", " ").replacingOccurrences(of: "’", with: "'").lowercased().split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".'-")) }.filter { !$0.isEmpty }.joined(separator: " ") }

    init(_ c: QuoteChecker, count: Int, seed: UInt64) {
        checker = c; var d = Dice(s: seed); let store = TextStore(c); var ps: [[String]] = [], pool: [String] = [], texts: [String] = []
        let chapters = c.volumes.indices.flatMap { v in c.volumes[v].files.indices.map { (v, $0) } }
        for _ in 0..<count * 3 where ps.count < count { let (v, f) = chapters.randomElement(using: &d)!; guard let s = store.file(v, f)?.main, s.words.count > 60 else { continue }
            let n = [4, 5, 6, 8, 12, 20, 35, 60].randomElement(using: &d)!, a = Int.random(in: 0..<s.words.count - n - 1, using: &d); let w = s.words[a..<a + n]
            guard !w.contains(where: { $0.flags & (QuoteWord.foot | QuoteWord.heading) != 0 || $0.norm.contains("^") }), s.words[a + n - 1].flags & QuoteWord.hyphen == 0, a == 0 || s.words[a - 1].flags & QuoteWord.hyphen == 0, s.words[a + n].norm != "–", a == 0 || s.words[a - 1].norm != "–", w.first!.isWord, w.last!.isWord else { continue }
            let z = s.words[a + n - 1].end, before = a == 0 ? " " : s.text(max(0, w.first!.start - 1), w.first!.start), after = s.text(z, min(z + 1, s.plain.count))
            guard before.allSatisfy({ !$0.isNumber && !"-–−$£€.%/".contains($0) }), !after.contains(where: { "-–%/°".contains($0) }) else { continue }
            let t = s.text(w.first!.start, z).replacing("\\s+", " ").trimmed; guard !t.contains(where: { "“”\"‘[]…<>*\\".contains($0) }), !t.contains(".."), !t.contains(". ."), QuotePattern(t).length >= 4, !t.hasPrefix("'") else { continue }
            ps.append(t.components(separatedBy: " ")); pool += w.filter { $0.isWord && $0.norm.count > 2 && $0.flags & QuoteWord.hyphen == 0 }.map(\.norm) }
        passages = ps; self.pool = pool
        for (v, f) in chapters { let raw = (try? String(contentsOf: c.root.appendingPathComponent(c.volumes[v].files[f].path), encoding: .utf8)) ?? ""; texts.append(" " + Self.bare(raw.replacing("<!--.*?-->", " ").replacing("\\[\\^[^\\]]*\\]", "").replacing("[*`\\\\]", "").replacing("(?m)^#+ ", "")) + " ") }
        self.texts = texts; corpus = []
    }
    func really(_ s: String) -> Bool { let t = " " + Self.bare(s) + " "; return texts.contains { $0.contains(t) } }

    enum Change: String, CaseIterable { case swapWord, dropWord, addWord, dropNot, addNot, number, order, ending, decimal, percent, oneLetter }
    func change(_ p: [String], _ k: Change, _ d: inout Dice) -> String? {
        guard p.count > 3 else { return nil }; var w = p; let inner = 1..<max(2, w.count - 1); let i = Int.random(in: inner, using: &d); func low(_ s: String) -> String { Self.bare(s) }
        func like(_ old: String, _ new: String) -> String { let c = low(old); guard !c.isEmpty, let r = old.lowercased().replacingOccurrences(of: "’", with: "'").range(of: c) else { return new }; let o = old.replacingOccurrences(of: "’", with: "'"); let a = o.distance(from: o.startIndex, to: o.index(o.startIndex, offsetBy: old.lowercased().distance(from: old.lowercased().startIndex, to: r.lowerBound))); return String(o.prefix(a)) + new + String(o.dropFirst(a + c.count)) }
        switch k {
        case .swapWord: let n = pool.randomElement(using: &d)!; guard low(w[i]) != n, !low(w[i]).isEmpty else { return nil }; w[i] = like(w[i], n)
        case .dropWord: guard low(w[i]) != low(w[i - 1]), w.count < i + 2 || low(w[i]) != low(w[i + 1]), !low(w[i]).isEmpty, w.count > 5 else { return nil }; w.remove(at: i)
        case .addWord: let n = pool.randomElement(using: &d)!; guard n != low(w[i]), n != low(w[i - 1]) else { return nil }; w.insert(n, at: i)
        case .dropNot: guard let j = inner.filter({ $0 < w.count && ["not", "no", "never"].contains(low(w[$0])) }).randomElement(using: &d), w.count > 5 else { return nil }; w.remove(at: j)
        case .addNot: guard low(w[i]) != "not", low(w[i - 1]) != "not" else { return nil }; w.insert("not", at: i)
        case .number: guard let j = w.indices.filter({ w[$0].contains(where: \.isASCIIDigit) }).randomElement(using: &d) else { return nil }; var c = Array(w[j]); let x = c.indices.filter { c[$0].isASCIIDigit }.randomElement(using: &d)!; c[x] = Character(String((c[x].wholeNumberValue! + Int.random(in: 1...9, using: &d)) % 10)); w[j] = String(c)
        case .order: guard i + 1 < w.count, low(w[i]) != low(w[i + 1]), !low(w[i]).isEmpty, !low(w[i + 1]).isEmpty else { return nil }; w.swapAt(i, i + 1)
        case .ending: let c = low(w[i]); guard c.count > 3, c.allSatisfy(\.isLetter) else { return nil }; w[i] = like(w[i], c.hasSuffix("s") ? String(c.dropLast()) : c + "s")
        case .decimal: guard let j = w.indices.first(where: { w[$0].matches("\\d\\.\\d") }) else { return nil }; w[j] = w[j].replacing("(\\d)\\.(\\d)", "$1$2")
        case .percent: guard let j = w.indices.first(where: { w[$0].contains("%") }) else { return nil }; w[j] = w[j].replacingOccurrences(of: "%", with: "")
        case .oneLetter: let c = low(w[i]); guard c.count > 3, c.allSatisfy(\.isLetter) else { return nil }; var x = Array(c); let j = Int.random(in: 0..<x.count, using: &d); x[j] = x[j] == "e" ? "a" : "e"; w[i] = like(w[i], String(x)) }
        return w.joined(separator: " ") }

    /// Changes only the typography: every one of these must still be exact.
    func dress(_ p: [String], _ d: inout Dice) -> String {
        var t = p.joined(separator: " ")
        switch Int.random(in: 0..<8, using: &d) {
        case 0: t = t.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "—", with: " -- ")
        case 1: t = t.replacingOccurrences(of: "fi", with: "ﬁ").replacingOccurrences(of: "fl", with: "ﬂ").replacingOccurrences(of: "ff", with: "ﬀ")
        case 2: var w = p; w[w.count / 2] = "\n" + w[w.count / 2]; t = w.joined(separator: " ").replacingOccurrences(of: " \n", with: "\n")
        case 3: var w = p; if let i = w.firstIndex(where: { $0.count > 7 && $0.allSatisfy(\.isLetter) }) { w[i] = w[i].prefix(4) + "-\n" + w[i].dropFirst(4) }; t = w.joined(separator: " ")
        case 4: var w = p; let i = w.count / 2; w[i] = "*" + w[i] + "*"; t = w.joined(separator: " ")
        case 5: t = p.joined(separator: "\u{A0}").decomposedStringWithCanonicalMapping
        case 6: var w = p; if let i = w.indices.dropLast().first(where: { w[$0].last == "." && w[$0].count > 5 }) { w[i] += "[12]" }; t = w.joined(separator: " ")
        default: if let i = t.firstIndex(where: \.isLetter), i == t.startIndex { t = (t.first!.isUppercase ? t.prefix(1).lowercased() : t.prefix(1).uppercased()) + t.dropFirst() } }
        return t }

    struct Tally { var tried = 0, wrong: [String] = [], near = 0 }
    func run(seed: UInt64) -> (plain: Tally, dressed: Tally, changed: [Change: Tally]) {
        var d = Dice(s: seed), drafts: [(String, Change?, Bool)] = []
        for p in passages { drafts.append((p.joined(separator: " "), nil, false)); drafts.append((dress(p, &d), nil, true)); for k in Change.allCases { if let t = change(p, k, &d), QuotePattern(t).length >= 4 { drafts.append((t, k, false)) } } }
        let r = checker.check(drafts.map { "“\($0.0)”" }.joined(separator: "\n\n")); var a = Tally(), b = Tally(), c: [Change: Tally] = [:]
        guard r.count == drafts.count else { a.wrong = ["\(r.count) results for \(drafts.count) quotes"]; return (a, b, c) }
        for (x, y) in zip(drafts, r) { let ex = y.verdict == .exact || y.verdict == .exactMachineRead
            if let k = x.1 { c[k, default: Tally()].tried += 1; if ex, !really(x.0) { c[k]!.wrong.append(x.0 + "  ⇒ " + (y.best?.passage ?? "")) }; if y.verdict == .different { c[k]!.near += 1 } }
            else if x.2 { b.tried += 1; if !ex { b.wrong.append(x.0 + "  ⇒ \(y.verdict) " + y.pieces.filter { $0.kind != .same }.map { "\($0.kind):\($0.text)" }.joined(separator: " ")) } }
            else { a.tried += 1; if !ex { a.wrong.append(x.0 + "  ⇒ \(y.verdict) " + y.pieces.filter { $0.kind != .same }.map { "\($0.kind):\($0.text)" }.joined(separator: " ")) } } }
        return (a, b, c) }
}
extension Character { var isASCIIDigit: Bool { self >= "0" && self <= "9" } }

/// Makes up a book: sentences from a fixed list of words, with numbers, hyphens, notes, page marks and headings.
private func invent(_ title: String, _ seed: UInt64, chapters: Int, words: Int) -> String {
    var d = Dice(s: seed); let v = "the of and to in a that it was for not on with as his they be at one have this from or had by but some what there we can out other were all your when up use word how said an each she which do their time if will way about many then them would write like so these her long make thing see him two has look more day could go come did my sound no most number who over know water than call first people may down side been now find any new work part take get place made live where after back little only round man year came show every good me give our under name very through just form much great think say help low line before turn cause same mean differ move right boy old too does tell sentence set three want air well also play small end put home read hand port large spell add even land here must big high such follow act why ask men change went light kind off need house picture try us again animal point mother world near build self earth father head stand own page should country found answer school grow study still learn plant cover food sun four thought let keep eye never last door between city tree cross since hard start might story saw far sea draw left late run while press close night real life few stop open seem together next white children begin got walk example ease paper often always music those both mark book letter until mile river car feet care second group carry took rain eat room friend began idea fish mountain north once base hear horse cut sure watch color face wood main enough plain girl usual young ready above ever red list though feel talk bird soon body dog family direct pose leave song measure state product black short numeral class wind question happen complete ship area half rock order fire south problem piece told knew pass farm top whole king size heard best hour better true during hundred remember step early hold west ground interest reach fast five sing listen six table travel less morning ten simple several vowel toward war lay against pattern slow center love person money serve appear road map science rule govern pull cold notice voice fall power town fine certain fly unit lead cry dark machine note wait plan figure star box noun field rest correct able pound done beauty drive stood contain front teach week final gave green quick develop sleep warm free minute strong special mind behind clear tail produce fact street inch lot nothing course stay wheel full force blue object decide surface deep moon island foot yet busy test record boat common gold possible plane age dry wonder laugh thousand ago ran check game shape yes hot miss brought heat snow bed bring sit perhaps fill east weight language among".split(separator: " ").map(String.init)
    var o = "# \(title)\n\n"; for c in 1...chapters { o += "# Chapter \(c): \(v.randomElement(using: &d)!.capitalized) \(v.randomElement(using: &d)!.capitalized)\n\n"; var n = 0, para = 0
        while n < words { var s: [String] = []; for k in 0..<Int.random(in: 6...22, using: &d) { var w = v.randomElement(using: &d)!
                switch Int.random(in: 0..<60, using: &d) { case 0: w = String(Int.random(in: 2...1999, using: &d)); case 1: w = "\(Int.random(in: 1...99, using: &d)).\(Int.random(in: 1...9, using: &d))"; case 2: w = "\(Int.random(in: 1...99, using: &d))%"; case 3: w += "-" + v.randomElement(using: &d)!; case 4: w = "don’t"; case 5: w = "*\(w)*"; case 6: w += ","; case 7: w = "$1,\(Int.random(in: 100...999, using: &d))"; case 8: w = "café"; case 9: w += "—" + v.randomElement(using: &d)!; default: break }
                s.append(k == 0 ? w.prefix(1).uppercased() + w.dropFirst() : w) }
            n += s.count; o += s.joined(separator: " ") + "."; para += 1; if para % 4 == 0 { o += "\n\n"; if para % 20 == 0 { o += "## \(v.randomElement(using: &d)!.capitalized) again\n\n" } } else { o += " " } }
        o += "\n\n" }
    return o }

func quoteTests() {
    func verdict(_ q: QuoteChecker, _ s: String) -> QuoteResult? { let r = q.check(s); return r.count == 1 ? r[0] : nil }
    // A small library written by hand, in exactly the shape Digby writes, with everything that gets in a quote's way.
    let root = tmp.appendingPathComponent("quotes"); func put(_ p: String, _ s: String) { let u = root.appendingPathComponent(p); try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try! s.write(to: u, atomically: true, encoding: .utf8) }
    put("River Days/book.md", "# River Days: A Memoir\n\n- Author: Ann Example\n")
    put("River Days/chapters/01-one.md", """
    ---
    book: "River Days: A Memoir"
    chapter: "One"
    pages: "3-5"
    ---

    # One

    <!-- p. 3 -->

    THE RIVER was not safe that year, and the ferry-man said so.[^1] Nearly 12.5% of the boats, worth $1,250 each, never came <!-- p. 4 --> home again. My mother didn’t mind—she had *seen* worse in 1904.

    ![Boat](../images/a.jpg)

    > **Text in picture (machine-read):** Tickets for the evening crossing cost two shillings each

    Caption: The old ferry at the north landing stage

    “We shall re-sign the papers tomorrow,” the captain told us. He would never resign from a post he loved. It measured 10<sup>2</sup> feet, at −5° in the shade. The US Coast Guard paid 10–20 men.

    ## The second summer

    Every summer after that was quieter than the last.25 We hardly spoke about it, and the talk

    [^1]: The ferry-man kept a private diary of the drownings, now lost to us.

    """)
    put("River Days/chapters/02-two.md", "---\nbook: \"River Days: A Memoir\"\nchapter: \"Two\"\npages: \"5-9\"\n---\n\n# Two\n\nended when the bridge was built over the narrow water.\n\n<!-- p. 9, machine-read -->\n\nThe bridge carried its first cart on a wet morning in April.\n\n| Year | Boats |\n|---|---|\n| 1904 | seventeen boats in all |\n")
    put("The Law/book.md", "# The Law\n\n- Author: Bea Writer\n"); put("The Law/chapters/01-a.md", "---\nbook: \"The Law\"\nchapter: \"A\"\n---\n\n# A\n\nMy mother didn’t mind—she had seen worse in 1904. The law is a plain thing, and it’s its own reward.\n")
    put("River Days/my-marks.md", "# My marks: River Days\n\n- Highlighted words are the book's own text.\n\n## Page 4 ([text](chapters/01-one.md))\n\n- **Highlight, yellow:** Nearly 12.5% of the boats\n- **Handwritten note** beside “home again”: ![Handwriting](handwriting/p.png)\n  - Reading: compare this with grandfather's ledger entries\n")
    put("River Days/chapters/01-one (your edits).md", "The ferry was painted bright orange that spring."); put("River Days/notes.md", "An AI tool wrote that the ferry was painted bright green.")
    do {
        let q = try QuoteChecker(library: root); ok(q.bookCount == 2, "quotes: books are read")
        func same(_ s: String, _ what: String) { let r = verdict(q, s); ok(r?.verdict == .exact, "quotes: \(what)", "\(String(describing: r))") }
        func differs(_ s: String, _ what: String) { let r = verdict(q, s); ok(r.map { $0.verdict == .different || $0.verdict == .notFound } ?? false, "quotes: \(what)", "\(String(describing: r))") }
        same("“The river was not safe that year, and the ferry-man said so. Nearly 12.5% of the boats”", "capitals, footnote mark"); same("\"worth $1250 each, never came home again\"", "straight quotes, page break, comma in a number")
        same("“My mother didn't mind - she had seen worse in 1904.”", "apostrophe, dash and italics"); same("“the ferry man said so”", "hyphen or space"); same("“the ferryman said so”", "hyphen or nothing")
        same("“Nearly 12.5% of the bo-\nats, worth $1,250 each”", "hyphen at a line end"); same("“never came home again. My mother didn’t mind—she had seen worse in 1904. We shall re-sign the papers tomorrow”", "across a picture and a paragraph")
        same("“and the talk ended when the bridge was built”", "across two chapter files"); same("“was quieter than the last. We hardly spoke about it”", "stray footnote number"); same("“at −5° in the shade”", "minus sign")
        same("‘The law is a plain thing, and it’s its own reward’", "single quotes with an apostrophe"); same("> Every summer after that was quieter than the last. We hardly spoke about it\n>\n> — Ann Example, p. 4", "block quote with a source line")
        same("“Every summer after that was quieter than the last.\n\n“We hardly spoke about it, and the talk”", "quote over two paragraphs"); same("“The river was not safe that year … Nearly 12.5% of the boats”", "ellipsis"); same("“[the ferry] never came home again” and nothing", "bracket at the start")
        same("“private diary of the drownings, now lost to us”", "footnote text"); same("“[E]very summer after that was quieter”", "bracketed capital"); same("“never came home [sic] again. My mother didn’t”", "[sic]"); same("The page <a href=\"x y z w\">says</a> “in the shade. The US Coast Guard”", "tags aren't quotes")
        differs("“The river was safe that year, and the ferry-man said so”", "a dropped “not”"); differs("“Nearly 125% of the boats”", "a lost decimal point"); differs("“Nearly 12.5 of the boats, worth”", "a lost percent sign"); differs("“Nearly 12.6% of the boats”", "a changed number"); differs("“worth £1,250 each, never came home”", "a changed currency")
        differs("“We shall resign the papers tomorrow”", "re-sign isn't resign"); differs("“It measured 102 feet, at”", "a power isn't a number"); differs("“at 5° in the shade”", "a lost minus sign"); differs("“paid 1020 men and more”", "a lost range"); differs("“and its its own reward”", "it's isn't its"); differs("“The us Coast Guard paid”", "US isn't us")
        differs("“quieter than the last.26 We hardly spoke”", "a changed stray number is shown"); differs("“the river was … safe that year, and the ferry-man said so”", "an ellipsis standing for “not”"); differs("“Nearly 12.5% of the boats … The river was not safe that year”", "parts in the wrong order"); differs("“The river was not safe that year … the law is a plain thing”", "parts from two books")
        differs("“safe that year, and the ferry”", "a word cut at its hyphen"); differs("“man said so. Nearly 12.5% of the boats”", "a word cut at its hyphen, at the start"); differs("“ferry-man said so. Nearly 12.5”", "a number cut before its percent sign"); differs("“1,250 each, never came home”", "a number cut after its currency"); differs("“12.5% of the boats, worth $”", "a currency cut before its number")
        differs("“the ferry was painted bright green”", "notes.md can't vouch for a quote"); differs("“the ferry was painted bright orange”", "set-aside edits can't either")
        var r = verdict(q, "“the ferry was not safe that year”")!; ok(r.verdict == .different && r.pieces.contains(.init(kind: .draftOnly, text: "ferry")) && r.pieces.contains(.init(kind: .bookOnly, text: "RIVER")), "quotes: differences are marked word by word", "\(r)")
        r = verdict(q, "“Tickets for the evening crossing cost two shillings each”")!; ok(r.verdict == .exactMachineRead, "quotes: words in a picture"); r = verdict(q, "“carried its first cart on a wet morning”")!; ok(r.verdict == .exactMachineRead && r.best?.page == "9", "quotes: machine-read page", "\(r)")
        r = verdict(q, "“worth $1,250 each, never came home again” (p. 12)")!; ok(r.best?.page == "3-4" && r.note?.contains("page 12") == true, "quotes: wrong page is pointed out", "\(r)"); r = verdict(q, "“worth $1,250 each, never came home again” (p. 4)")!; ok(r.note == nil, "quotes: right page isn't", "\(r)")
        r = verdict(q, "“My mother didn’t mind—she had seen worse in 1904.”")!; ok(r.others.count == 1 && r.best?.book != r.others[0].book, "quotes: both books are listed", "\(r)"); r = verdict(q, "As *The Law* says, “My mother didn’t mind—she had seen worse in 1904.”")!; ok(r.best?.book == "The Law" && r.note == nil, "quotes: the named book comes first", "\(r)")
        r = verdict(q, "As *The Law* says, “The river was not safe that year”")!; ok(r.note?.contains("names “The Law”") == true, "quotes: wrong book is pointed out", "\(r)"); r = verdict(q, "“It was a wholly different sentence about penguins”")!; ok(r.verdict == .notFound && r.best == nil, "quotes: not found")
        r = verdict(q, "“compare this with grandfather's ledger entries”")!; ok(r.verdict == .notFound && r.note?.contains("your own marks") == true, "quotes: your own notes aren't the book", "\(r)"); r = verdict(q, "“never came home again. My mother didn’t mind, she had seen worse”")!; ok(r.verdict == .exact, "quotes: punctuation isn't a word")
        r = verdict(q, "“The river was not safe that year, and the ferry-man said so. My mother didn’t mind”")!; ok(r.verdict == .different && r.pieces.contains { $0.kind == .bookOnly }, "quotes: a sentence left out without an ellipsis is shown", "\(r)")
        // A wrong word at either end is shown against the book's.
        func ends(_ s: String, _ draft: String, _ book: String?, _ what: String) { let r = verdict(q, s); ok(r?.verdict == .different && r!.pieces.filter { $0.kind == .draftOnly }.map(\.text) == [draft] && r!.pieces.filter { $0.kind == .bookOnly }.map(\.text) == (book.map { [$0] } ?? []) && (book.map { r!.best!.passage.contains($0) } ?? true), "quotes: \(what)", "\(String(describing: r))") }
        ends("“Every summer after that was quieter than the first.”", "first.", "last", "a wrong last word shows the book's"); ends("“Each summer after that was quieter than the last.”", "Each", "Every", "a wrong first word shows the book's")
        r = verdict(q, "“summer after that was quieter than the old days”")!; ok(r.pieces.dropFirst().map(\.text) == ["old", "last", "days"], "quotes: two wrong last words, one of them extra", "\(r)"); ends("“Every summer after that was quieter than the last indeed”", "indeed", nil, "an extra last word isn't set against the next sentence")
        ends("“Yes Every summer after that was quieter than the last”", "Yes", nil, "an extra first word isn't either"); ends("“summer after that was louder … We hardly spoke about it”", "louder", "quieter", "a wrong word before an ellipsis")
        r = verdict(q, "“The river was not safe that year, and the ferry-man said so. My mother didn’t mind”")!; ok(r.best?.passage.contains("THE RIVER was not safe") == true && r.best?.chapter == "One" && r.best?.author == "Ann Example" && r.best?.file == "River Days/chapters/01-one.md", "quotes: place", "\(r)")
        ok(q.check("He said “too short here” and “no”. The dogs’ dinner wasn't 'tis.").isEmpty && QuoteChecker.shortQuotes("He said “too short here” and “no”.").count == 2, "quotes: under four words are skipped and counted"); ok(q.check("").isEmpty, "quotes: an empty draft")
        r = q.check("He said “the river was not safe and then stopped.")[0]; ok(r.note?.contains("no closing quote mark") == true, "quotes: a missing quote mark is mentioned")
        // Search
        var h = q.search("boats"); ok(h.count == 4 && h.filter { $0.fromMarks }.count == 1, "search: books, tables and marks", "\(h)"); h = q.search("\"never came home\""); ok(h.count == 1 && h[0].place.page == "3-4", "search: a phrase over a page break", "\(h)"); h = q.search("ferry year"); ok(h.first?.place.passage.contains("ferry-man") == true, "search: words near each other", "\(h)")
        ok(q.search("grandfather ledger").first?.fromMarks == true && q.search("handwritten").isEmpty, "search: your notes, without Digby's labels"); ok(q.search("zebra").isEmpty && q.search("").isEmpty && q.search("the", limit: 2).count == 2, "search: nothing, empty, limit")
        ok((try? QuoteChecker(library: tmp.appendingPathComponent("nowhere"))) == nil, "quotes: a missing library is explained"); let e = file("empty.md", " \n"); ok((try? QuoteChecker.draftText(e)) == nil, "quotes: an empty draft file is explained")
    } catch { ok(false, "quotes: \(error)") }

    // A library Digby writes itself, then thousands of altered passages.
    do {
        let l = Library(tmp.appendingPathComponent("tamper")); for (i, t) in ["First Book", "Second Book", "Third Book"].enumerated() { _ = try Converter.convert(file("\(t).md", invent(t, UInt64(i + 1), chapters: 4, words: 2500)), into: l) }
        let q = try QuoteChecker(library: l.root); let t = Tamper(q, count: 320, seed: 7), r = t.run(seed: 11); let n = r.changed.values.reduce(0) { $0 + $1.tried }, bad = r.changed.flatMap { k, v in v.wrong.map { "\(k): \($0)" } }
        ok(r.plain.tried >= 280 && r.plain.wrong.isEmpty, "tamper: untouched passages are exact (\(r.plain.tried))", r.plain.wrong.prefix(4).joined(separator: "\n")); ok(r.dressed.wrong.isEmpty, "tamper: typography doesn't matter", r.dressed.wrong.prefix(4).joined(separator: "\n"))
        ok(n > 2000 && Tamper.Change.allCases.allSatisfy { (r.changed[$0]?.tried ?? 0) > 5 }, "tamper: enough altered passages (\(n))", "\(r.changed.mapValues(\.tried))"); ok(bad.isEmpty, "tamper: no altered passage is called exact", bad.prefix(5).joined(separator: "\n"))
        // Edited by hand after converting.
        let f = q.volumes[0].files[1], u = l.root.appendingPathComponent(f.path); try (String(contentsOf: u, encoding: .utf8) + "\n\nA sentence somebody slipped in afterwards.\n").write(to: u, atomically: true, encoding: .utf8)
        ok(try QuoteChecker(library: l.root).check("“A sentence somebody slipped in afterwards.”").first?.note?.contains("changed after Digby made it") == true, "quotes: an edited chapter is pointed out")
        try "Planted words that no book contains.".write(to: u.deletingLastPathComponent().appendingPathComponent("99-planted.md"), atomically: true, encoding: .utf8); ok(try QuoteChecker(library: l.root).check("“Planted words that no book contains.”").first?.verdict == .notFound, "quotes: a planted file can't vouch for a quote")
    } catch { ok(false, "tamper: \(error)") }

    // The same trial on a real library, when one is named: QUOTE_LIBRARY=<folder> QUOTE_COUNT=5000
    if let p = ProcessInfo.processInfo.environment["QUOTE_LIBRARY"] { let l0 = Date(); guard let q = try? QuoteChecker(library: URL(fileURLWithPath: p)) else { ok(false, "real library: couldn't be read"); return }
        func ms(_ f: () -> Void) -> Int { let t = Date(); f(); return Int(Date().timeIntervalSince(t) * 1000) }; print("read in \(Int(Date().timeIntervalSince(l0) * 1000)) ms")
        let few = Tamper(q, count: 50, seed: 99); var d = Dice(s: 5); let draft = few.passages.enumerated().map { "“\($0 % 5 == 0 ? few.change($1, .swapWord, &d) ?? $1.joined(separator: " ") : $1.joined(separator: " "))”" }.joined(separator: "\n\n")
        print("draft with 50 quotes: \(ms { _ = q.check(draft) }) ms; one quote: \(ms { _ = q.check("“\(few.passages[0].joined(separator: " "))”") }) ms; search one word: \(ms { _ = q.search("medicine") }) ms, two: \(ms { _ = q.search("public health") }) ms, a phrase: \(ms { _ = q.search("\"in the first place\"") }) ms, common words: \(ms { _ = q.search("of the") }) ms")
        let env = ProcessInfo.processInfo.environment, s = UInt64(env["QUOTE_SEED"] ?? "1")!, t0 = Date(), t = Tamper(q, count: Int(env["QUOTE_COUNT"] ?? "1000")!, seed: s), t1 = Date(), r = t.run(seed: s + 1); print("real library: \(q.bookCount) books, \(q.wordCount) words; picked in \(t1.timeIntervalSince(t0)) s, checked in \(Date().timeIntervalSince(t1)) s")
        print("  untouched \(r.plain.tried), not exact \(r.plain.wrong.count); typography only \(r.dressed.tried), not exact \(r.dressed.wrong.count)"); for x in r.plain.wrong.prefix(8) + r.dressed.wrong.prefix(12) { print("    \(x.suffix(420))") }
        for (k, v) in r.changed.sorted(by: { $0.key.rawValue < $1.key.rawValue }) { print("  \(k): \(v.tried) tried, \(v.wrong.count) called exact, \(v.near) shown as different"); for x in v.wrong.prefix(5) { print("    \(x.suffix(500))") } } }
}
