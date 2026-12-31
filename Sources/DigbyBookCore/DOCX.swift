import Foundation

enum DOCXReader {
    static func read(_ url: URL) throws -> Draft {
        let z = try ZipFile(url)
        guard let main = z.names.first(where: { $0 == "word/document.xml" }) ?? z.names.first(where: { $0.hasSuffix("/document.xml") }), let data = z.read(main), let doc = try? XMLDocument(data: data, options: .nodeLoadExternalEntitiesNever), let root = doc.rootElement() else {
            throw BookError("Digby couldn't read this Word document.", "Open it in Word or Pages and save a new copy, then try again.") }
        var d = Draft(); d.format = "Word"
        if let c = z.text("docProps/core.xml") {
            func m(_ t: String) -> String { c.groups("(?s)<\(t)[^>]*>(.*?)</\(t)>").first.map { Entities.decode($0[1]).trimmed } ?? "" }
            d.title = m("dc:title"); d.authors = [m("dc:creator")].filter { !$0.isEmpty }; d.year = String(m("dcterms:created").prefix(4)) }
        var rels: [String: String] = [:]
        func loadRels(_ p: String) { for m in (z.text(p) ?? "").groups("<Relationship\\s[^>]*>") {
            let a = { (n: String) in m[0].groups("\(n)=\"([^\"]*)\"").first?[1] ?? "" }; rels[p + "|" + a("Id")] = Entities.decode(a("Target")) } }
        let dir = (main as NSString).deletingLastPathComponent
        for p in ["document", "footnotes", "endnotes"] { loadRels("\(dir)/_rels/\(p).xml.rels") }

        // Styles: which ones are headings, titles or lists, following "based on".
        var level: [String: Int] = [:], base: [String: String] = [:], quote = Set<String>(), listStyle: [String: (String, Int)] = [:]
        if let s = z.read("\(dir)/styles.xml").flatMap({ try? XMLDocument(data: $0, options: .nodeLoadExternalEntitiesNever) })?.rootElement() {
            for e in s.elements(forName: "w:style") {
                let id = e.a("w:styleId"), n = e.kid("w:name")?.a("w:val").lowercased() ?? ""
                base[id] = e.kid("w:basedOn")?.a("w:val")
                if let l = n.groups("^heading (\\d)").first?[1] { level[id] = Int(l) } else if n == "title" { level[id] = 0 }
                else if let o = e.kid("w:pPr")?.kid("w:outlineLvl")?.a("w:val"), let v = Int(o), v < 9 { level[id] = v + 1 }
                if n.contains("quote") { quote.insert(id) }
                if let np = e.kid("w:pPr")?.kid("w:numPr") { listStyle[id] = (np.kid("w:numId")?.a("w:val") ?? "", Int(np.kid("w:ilvl")?.a("w:val") ?? "") ?? 0) }
            }
        }
        func inherited<T>(_ id: String, _ t: [String: T]) -> T? { var s: String? = id, n = 0; while let k = s, n < 12 { if let v = t[k] { return v }; s = base[k]; n += 1 }; return nil }
        var absOf: [String: String] = [:], ordered: [String: Bool] = [:]
        if let s = z.read("\(dir)/numbering.xml").flatMap({ try? XMLDocument(data: $0, options: .nodeLoadExternalEntitiesNever) })?.rootElement() {
            for e in s.elements(forName: "w:abstractNum") { for l in e.elements(forName: "w:lvl") { ordered[e.a("w:abstractNumId") + "/" + l.a("w:ilvl")] = !["bullet", "none"].contains(l.kid("w:numFmt")?.a("w:val") ?? "bullet") } }
            for e in s.elements(forName: "w:num") { absOf[e.a("w:numId")] = e.kid("w:abstractNumId")?.a("w:val") }
        }
        var counts: [String: Int] = [:], names: [String: String] = [:], removed = 0, comments = 0, boxes = 0
        let relDoc = "\(dir)/_rels/document.xml.rels"
        var imgs: [Block] = []

        func inline(_ e: XMLElement, _ rel: String) -> String {
            var runs: [(String, Bool, Bool)] = []   // text, italic, bold; raw tokens carry neither
            var out = ""
            func flush() { for r in runs { out += MD.emphasise(MD.escape(r.0), italic: r.1, bold: r.2) }; runs = [] }
            func add(_ t: String, _ i: Bool, _ b: Bool) {
                if let l = runs.last, l.1 == i && l.2 == b || t.trimmed.isEmpty { runs[runs.count - 1].0 += t } else { runs.append((t, i, b)) } }
            func walk(_ n: XMLElement) {
                for k in n.children ?? [] { guard let k = k as? XMLElement else { continue }
                    switch k.name ?? "" {
                    case "w:r":
                        let p = k.kid("w:rPr"); func on(_ t: String) -> Bool { p?.kid(t).map { !["0", "false"].contains($0.a("w:val")) } ?? false }
                        if on("w:vanish") { continue }
                        let v = p?.kid("w:vertAlign")?.a("w:val") ?? ""
                        for c in k.children ?? [] { guard let c = c as? XMLElement else { continue }
                            switch c.name ?? "" {
                            case "w:t": let t = c.stringValue ?? ""
                                if v == "superscript" || v == "subscript" { flush(); let g = v == "superscript" ? "sup" : "sub"; out += "<\(g)>\(MD.escape(t))</\(g)>" } else { add(t, on("w:i"), on("w:b")) }
                            case "w:tab": add(" ", false, false)
                            case "w:br", "w:cr": if c.a("w:type").isEmpty || c.a("w:type") == "textWrapping" { flush(); out += "  \n" }
                            case "w:noBreakHyphen": add("-", on("w:i"), on("w:b"))
                            case "w:footnoteReference": flush(); out += Token.note(Int(c.a("w:id")) ?? -9)
                            case "w:endnoteReference": flush(); out += Token.note(1_000_000 + (Int(c.a("w:id")) ?? -9))
                            case "w:drawing", "w:pict", "w:object", "mc:AlternateContent": picture(c, rel)
                            default: break } }
                    case "w:hyperlink":
                        let u = rels[rel + "|" + k.a("r:id")] ?? ""; flush(); let before = out; out = ""; walk(k); flush(); let t = out
                        out = before + (u.hasPrefix("http") && !t.trimmed.isEmpty ? "[\(t)](\(u.replacingOccurrences(of: ")", with: "%29").replacingOccurrences(of: " ", with: "%20")))" : t)
                    case "w:del", "w:moveFrom": removed += 1
                    case "w:commentRangeStart": comments += 1
                    case "w:ins", "w:moveTo", "w:smartTag", "w:sdt", "w:sdtContent", "w:fldSimple": walk(k)
                    case "m:oMath", "m:oMathPara": add(k.stringValue ?? "", false, false)
                    default: break }
                }
            }
            walk(e); flush()
            return out.replacing("[ \\t\\u00A0]+(?!\\n)", " ").replacing("^\\s+|\\s+$", "")
        }
        func picture(_ e: XMLElement, _ rel: String) {
            // Word stores a second copy of each drawing for old versions; use only the first.
            let src = e.name == "mc:AlternateContent" ? (e.kid("mc:Choice") ?? e) : e
            let alt = (try? src.nodes(forXPath: ".//*[local-name()='docPr']/@descr"))?.first?.stringValue ?? ""
            for n in (try? src.nodes(forXPath: ".//*[local-name()='blip']/@*[local-name()='embed'] | .//*[local-name()='imagedata']/@*[local-name()='id']")) ?? [] {
                guard let t = rels[rel + "|" + (n.stringValue ?? "")] else { continue }
                let p = t.hasPrefix("/") ? String(t.dropFirst()) : EPUBReader.resolve(t, main)
                if names[p] == nil, let data = z.read(p) { if let x = Images.ext(data) { let nm = Images.name(p, x, taken: Set(names.values)); names[p] = nm; d.images[nm] = data } else { d.warnings.append("A picture (\((p as NSString).lastPathComponent)) is in a format Digby can't read, so it was left out.") } }
                if let nm = names[p] { imgs.append(.image(name: nm, alt: alt.trimmed, caption: "")) }
            }
            for n in (try? src.nodes(forXPath: ".//*[local-name()='txbxContent']")) ?? [] { if let x = n as? XMLElement { boxes += 1; for p in x.elements(forName: "w:p") { para(p) } } }
        }
        func para(_ p: XMLElement) {
            let pp = p.kid("w:pPr"), style = pp?.kid("w:pStyle")?.a("w:val") ?? ""
            let t = inline(p, relDoc); defer { for i in imgs { d.nodes.append(Node(i)) }; imgs = [] }
            guard !t.trimmed.isEmpty else { return }
            var lv = inherited(style, level); if let o = pp?.kid("w:outlineLvl")?.a("w:val"), let v = Int(o), v < 9 { lv = v + 1 }
            if let l = lv {
                let clean = t.replacing("(?<!\\\\)\\*+|\\s*\\n", " ").replacing(" {2,}", " ").trimmed
                if l == 0 { if d.nodes.isEmpty, d.title.isEmpty { d.title = MD.plain(clean) }; d.nodes.append(Node(.heading(1, clean))) } else { d.nodes.append(Node(.heading(l, clean))) }
                return }
            var num: (String, Int)? = inherited(style, listStyle)
            if let n = pp?.kid("w:numPr") { num = (n.kid("w:numId")?.a("w:val") ?? num?.0 ?? "", Int(n.kid("w:ilvl")?.a("w:val") ?? "") ?? 0) }
            if let (id, l) = num, id != "0", !id.isEmpty {
                for k in counts.keys where k.hasPrefix(id + "/") && Int(k.split(separator: "/")[1])! > l { counts[k] = 0 }
                counts["\(id)/\(l)", default: 0] += 1
                d.nodes.append(Node(.item(t, depth: l, number: ordered["\(absOf[id] ?? "")/\(l)"] == true ? counts["\(id)/\(l)"] : nil))); return }
            d.nodes.append(Node(inherited(style, quote.reduce(into: [:]) { $0[$1] = true }) == true ? .quote(t) : .para(t)))
        }
        func body(_ e: XMLElement) {
            for k in e.children ?? [] { guard let k = k as? XMLElement else { continue }
                switch k.name ?? "" {
                case "w:p": para(k)
                case "w:tbl":
                    let rows = k.elements(forName: "w:tr").map { r in r.elements(forName: "w:tc").map { c in c.elements(forName: "w:p").map { inline($0, relDoc) }.filter { !$0.isEmpty }.joined(separator: " ") } }
                    if rows.map(\.count).max() ?? 0 > 1 { d.nodes.append(Node(.table(rows))) } else { for r in rows { for c in r where !c.isEmpty { d.nodes.append(Node(.para(c))) } } }
                    for i in imgs { d.nodes.append(Node(i)) }; imgs = []
                case "w:sdt", "w:sdtContent", "w:ins", "w:moveTo", "w:customXml", "w:smartTag": body(k)
                default: break } }
        }
        if let b = root.kid("w:body") { body(b) }
        // Notes, numbered in the order they appear, as Word shows them.
        for (file, add, tag) in [("footnotes", 0, "w:footnote"), ("endnotes", 1_000_000, "w:endnote")] {
            guard let r = z.read("\(dir)/\(file).xml").flatMap({ try? XMLDocument(data: $0, options: .nodeLoadExternalEntitiesNever) })?.rootElement() else { continue }
            for n in r.elements(forName: tag) where n.a("w:type").isEmpty || n.a("w:type") == "normal" {
                let t = n.elements(forName: "w:p").map { inline($0, "\(dir)/_rels/\(file).xml.rels") }.filter { !$0.isEmpty }.joined(separator: " ")
                d.notes[add + (Int(n.a("w:id")) ?? 0)] = Note(label: "", text: t) }
        }
        var n = 0
        for x in d.nodes { for m in x.block.text.groups("\(Token.noteOpen)(\\d+)\(Token.noteClose)") { let k = Int(m[1])!; if d.notes[k]?.label == "" { n += 1; d.notes[k]!.label = String(n) } } }
        let unused = d.notes.filter { $0.value.label.isEmpty && !$0.value.text.isEmpty }.count
        if unused > 0 { d.warnings.append("\(unused) footnote\(unused == 1 ? " isn't" : "s aren't") linked to any text, so \(unused == 1 ? "it was" : "they were") left out.") }
        if removed > 0 { d.warnings.append("This document has tracked changes. Digby used the text as it would read with every change accepted.") }
        if comments > 0 { d.warnings.append("This document has \(comments) comment\(comments == 1 ? "" : "s"). Comments are not included.") }
        if boxes > 0 { d.warnings.append("Text from \(boxes) text box\(boxes == 1 ? "" : "es") was placed near where each box is anchored. Check the order.") }
        return d
    }
}
extension XMLElement {
    func a(_ n: String) -> String { attribute(forName: n)?.stringValue ?? "" }
    func kid(_ n: String) -> XMLElement? { elements(forName: n).first }
}
