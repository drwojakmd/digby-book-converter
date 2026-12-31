import AppKit

enum PlainReader {
    static func html(_ url: URL) throws -> Draft {
        let t = decodeText(try Data(contentsOf: url)), h = HTMLReader(); var d = Draft(); d.format = "Web page"
        d.title = t.groups("(?is)<title[^>]*>(.*?)</title>").first.map { EPUBReader.strip($0[1]) } ?? ""
        d.authors = t.groups("(?i)<meta[^>]*name=[\"']author[\"'][^>]*content=[\"']([^\"']+)").map { Entities.decode($0[1]) }
        for m in t.groups("(?s)<style[^>]*>(.*?)</style>") { h.css.merge(HTMLReader.parseCSS(m[1])) { a, _ in a } }
        let dir = url.deletingLastPathComponent().standardizedFileURL; var left = 0
        h.link = { $0.hasPrefix("#") ? "b" + $0 : $0 }
        h.image = { s in   // only pictures saved beside the page; nothing is fetched from the web
            if let m = s.groups("(?s)^data:image/[^;]+;base64,(.*)$").first, let x = Data(base64Encoded: m[1], options: .ignoreUnknownCharacters), let e = Images.ext(x) { let n = "image-\(d.images.count + 1).\(e)"; d.images[n] = x; return n }
            let u = dir.appendingPathComponent(s.removingPercentEncoding ?? s).standardizedFileURL
            guard !s.contains(":"), u.path.hasPrefix(dir.path + "/"), let x = try? Data(contentsOf: u), let e = Images.ext(x) else { left += 1; return nil }
            let n = Images.name(s, e, taken: Set(d.images.keys)); d.images[n] = x; return n }
        h.read(t, file: "b"); d.nodes = h.nodes
        if left > 0 { d.warnings.append("\(left) picture\(left == 1 ? "" : "s") on this page \(left == 1 ? "isn't" : "aren't") saved with it. Digby doesn't fetch anything from the web, so \(left == 1 ? "it was" : "they were") left out.") }
        Assemble.resolveLinks(&d); return d
    }

    /// RTF, old Word (.doc) and OpenDocument, through macOS's own text system.
    static func rich(_ url: URL) throws -> Draft {
        var info: NSDictionary?
        let type: NSAttributedString.DocumentType = ["rtf": .rtf, "rtfd": .rtfd, "doc": .docFormat, "odt": .openDocument][url.pathExtension.lowercased()] ?? .rtf
        guard let a = try? NSAttributedString(url: url, options: [.documentType: type], documentAttributes: &info), a.length > 0 else {
            throw BookError("Digby couldn't read this document.", "Open it in Word or Pages and save it as .docx, then try again.") }
        var d = Draft(); d.format = ["rtf": "RTF", "rtfd": "RTF", "doc": "Word 97", "odt": "OpenDocument"][url.pathExtension.lowercased()] ?? "Document"
        d.title = info?[NSAttributedString.DocumentAttributeKey.title] as? String ?? ""; d.authors = [info?[NSAttributedString.DocumentAttributeKey.author] as? String].compactMap { $0 }.filter { !$0.isEmpty }
        let s = a.string as NSString; var sizes: [Int: Int] = [:]
        a.enumerateAttribute(.font, in: NSRange(location: 0, length: a.length)) { v, r, _ in sizes[Int(((v as? NSFont)?.pointSize ?? 12) * 2), default: 0] += r.length }
        let body = sizes.max { $0.value < $1.value }!.key, big = sizes.keys.filter { Double($0) >= Double(body) * 1.12 }.sorted(by: >)
        var at = 0, pics = 0
        while at < s.length {
            let r = s.paragraphRange(for: NSRange(location: at, length: 0)); at = NSMaxRange(r)
            var segs: [(String, Bool, Bool)] = [], size = 0, bold = true
            a.enumerateAttributes(in: r) { at, rr, _ in
                let f = at[.font] as? NSFont, tr = f?.fontDescriptor.symbolicTraits ?? [], t = s.substring(with: rr).replacingOccurrences(of: "\u{FFFC}", with: "").replacingOccurrences(of: "\u{2028}", with: " ")
                if at[.attachment] != nil { pics += 1 }
                if t.trimmed.isEmpty { if !segs.isEmpty { segs[segs.count - 1].0 += t }; return }
                size = max(size, Int((f?.pointSize ?? 12) * 2)); if !tr.contains(.bold) { bold = false }
                if let l = segs.last, l.1 == tr.contains(.italic), l.2 == tr.contains(.bold) { segs[segs.count - 1].0 += t } else { segs.append((t, tr.contains(.italic), tr.contains(.bold))) } }
            let plain = segs.map(\.0).joined().trimmed; if plain.isEmpty { continue }
            let hl = (a.attribute(.paragraphStyle, at: r.location, effectiveRange: nil) as? NSParagraphStyle)?.headerLevel ?? 0
            if hl > 0 { d.nodes.append(Node(.heading(hl, plain))) }
            else if plain.count < 160, let l = big.firstIndex(of: size) { d.nodes.append(Node(.heading(min(6, l + 1), plain))) }
            else if bold, plain.count < 100, !plain.hasSuffix(".") { d.nodes.append(Node(.heading(min(6, big.count + 1), plain))) }
            else { let t = segs.map { MD.emphasise(MD.escape($0.0), italic: $0.1, bold: $0.2) }.joined().replacing("[ \\t]+", " ").trimmed
                if let m = plain.groups("^([•◦‣▪–-])\\s+").first { d.nodes.append(Node(.item(t.replacing("^\\W*?\\Q\(m[1])\\E\\s+", ""), depth: 0, number: nil))) } else { d.nodes.append(Node(.para(t))) } }
        }
        if pics > 0 { d.warnings.append("\(pics) picture\(pics == 1 ? "" : "s") couldn't be taken from this kind of document. Save it as .docx to keep them.") }
        return d
    }

    static func text(_ url: URL, markdown: Bool) throws -> Draft {
        var t = decodeText(try Data(contentsOf: url)).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        guard !t.trimmed.isEmpty else { throw BookError("This file is empty.", "There is no text in it to convert.") }
        var d = Draft(); d.format = markdown ? "Markdown" : "Text"
        if markdown {
            if let m = t.groups("(?s)^---\\n(.*?)\\n---\\n").first {
                func v(_ k: String) -> String { m[1].groups("(?mi)^\(k):\\s*[\"']?(.*?)[\"']?\\s*$").first?[1] ?? "" }
                d.title = v("title"); if !v("author").isEmpty { d.authors = [v("author")] }; t = String(t.dropFirst(m[0].count)) }
            var buf: [String] = [], fence = false
            func flush() { let s = buf.joined(separator: "\n"); if !s.trimmed.isEmpty { d.nodes.append(Node(.code(s))) }; buf = [] }
            for l in t.components(separatedBy: "\n") {
                if l.hasPrefix("```") || l.hasPrefix("~~~") { fence.toggle() }
                if !fence, let h = l.groups("^(#{1,6})\\s+(.*?)\\s*#*$").first { flush(); d.nodes.append(Node(.heading(h[1].count, h[2]))) } else { buf.append(l) } }
            flush(); d.rawMarkdown = true; return d
        }
        // Plain text: blank lines part paragraphs. If there are none, each line is its own paragraph.
        let paras = t.matches("\\n[ \\t]*\\n") ? t.replacing("\\n[ \\t]*(\\n[ \\t]*)+", "\u{1}").components(separatedBy: "\u{1}") : t.components(separatedBy: "\n")
        for p in paras { let s = p.replacing("\\s*\\n\\s*", " ").replacing("[ \\t]+", " ").trimmed; if s.isEmpty { continue }
            if s.count < 90, s.matches("^(?i)(chapter|part|book|section|appendix)\\s+([0-9]+|[ivxlc]+|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)\\b") || ["prologue", "epilogue", "introduction", "preface", "foreword", "conclusion", "afterword"].contains(s.lowercased()) { d.nodes.append(Node(.heading(1, s))) }
            else { d.nodes.append(Node(.para(MD.escape(s)))) } }
        return d
    }
}
