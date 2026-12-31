import Foundation

enum EPUBReader {
    static func read(_ url: URL) throws -> Draft {
        let z = try ZipFile(url)
        let locked = BookError("This book is copy-protected.", "Digby doesn't open protected books. Use a copy from the publisher without protection, or your own manuscript.")
        if z.names.contains("META-INF/rights.xml") || z.names.contains("META-INF/sinf.xml") { throw locked }
        if let e = z.text("META-INF/encryption.xml") {
            // Scrambled fonts are harmless; anything else encrypted means protection.
            for m in e.groups("(?s)<(?:\\w+:)?EncryptedData.*?</(?:\\w+:)?EncryptedData>") where !m[0].contains("font") && !m[0].lowercased().matches("\\.(ttf|otf|woff2?)") { throw locked }
        }
        guard let c = z.text("META-INF/container.xml"), let opfPath = c.groups("full-path\\s*=\\s*[\"']([^\"']+)[\"']").first?[1], let opf = z.text(opfPath) else {
            throw BookError("This EPUB is missing its contents file.", "Open it in another reader and export it again, or try a different copy.") }
        var d = Draft(); d.format = "EPUB"
        func meta(_ n: String) -> [String] { opf.groups("(?s)<(?:\\w+:)?\(n)(?:\\s[^>]*)?>(.*?)</(?:\\w+:)?\(n)>").map { Entities.decode($0[1].replacing("<[^>]+>", "")).replacing("\\s+", " ").trimmed }.filter { !$0.isEmpty } }
        d.title = meta("title").first ?? ""; d.authors = meta("creator"); d.language = meta("language").first ?? ""
        d.year = meta("date").first?.groups("\\d{4}").first?[0] ?? ""
        func att(_ s: String, _ n: String) -> String { Entities.decode(s.groups("(?<![\\w-])\(n)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')").first.map { $0[1] + $0[2] } ?? "") }
        var items: [String: (String, String, String)] = [:]
        for m in opf.groups("<(?:\\w+:)?item\\s[^>]*>") { items[att(m[0], "id")] = (resolve(att(m[0], "href"), opfPath), att(m[0], "media-type"), att(m[0], "properties")) }
        let spine = opf.groups("<(?:\\w+:)?itemref\\s[^>]*>").compactMap { items[att($0[0], "idref")] }.filter { $0.1.contains("html") || $0.1.contains("xml") }
        guard !spine.isEmpty else { throw BookError("This EPUB doesn't list any text.", "Try a different copy of the book.") }

        // Contents list: the EPUB 3 page if there is one, otherwise the older NCX file.
        var toc: [(String, String, Int)] = [], pages: [String: String] = [:]
        if let n = items.values.first(where: { $0.2.contains("nav") }), let t = z.text(n.0) {
            for m in t.groups("(?s)<nav\\b([^>]*)>(.*?)</nav>") {
                if m[1].contains("page-list") { for a in m[2].groups("(?s)<a\\b([^>]*)>(.*?)</a>") { pages[resolve(att(a[1], "href"), n.0)] = strip(a[2]) } }
                else if m[1].contains("toc") || !m[1].contains("epub:type") && toc.isEmpty {
                    var level = 0
                    for a in m[2].groups("(?s)<ol\\b|</ol>|<a\\b([^>]*)>(.*?)</a>") {
                        if a[0].hasPrefix("<ol") { level += 1 } else if a[0].hasPrefix("</ol") { level -= 1 } else { toc.append((strip(a[2]), resolve(att(a[1], "href"), n.0), level)) } } }
            }
        }
        if let n = items.values.first(where: { $0.1.contains("dtbncx") || $0.0.hasSuffix(".ncx") }), let t = z.text(n.0) {
            if toc.isEmpty {
                var level = 0, title = ""
                for m in t.groups("(?s)<(?:\\w+:)?navPoint\\b|</(?:\\w+:)?navPoint>|<(?:\\w+:)?navMap>|<(?:\\w+:)?text>(.*?)</(?:\\w+:)?text>|<(?:\\w+:)?content\\s([^>]*)>|<(?:\\w+:)?pageList") {
                    if m[0].hasSuffix("pageList") { break }
                    if m[0].hasSuffix("navMap>") { level = 0 } else if m[0].hasSuffix("navPoint") { level += 1 } else if m[0].hasSuffix("navPoint>") { level -= 1 }
                    else if !m[2].isEmpty { if level > 0 { toc.append((title, resolve(att(m[2], "src"), n.0), level)) } } else { title = strip(m[1]) } }
            }
            if pages.isEmpty { for m in t.groups("(?s)<(?:\\w+:)?pageTarget\\b.*?</(?:\\w+:)?pageTarget>") {
                if let l = m[0].groups("(?s)<(?:\\w+:)?text>(.*?)</").first?[1], let s = m[0].groups("src\\s*=\\s*[\"']([^\"']+)").first?[1] { pages[resolve(s, n.0)] = strip(l) } } }
        }

        let h = HTMLReader(); h.pageAnchors = pages.filter { $0.key.contains("#") }
        for i in items.values where i.1 == "text/css" { if let t = z.text(i.0) { h.css.merge(HTMLReader.parseCSS(t)) { a, _ in a } } }
        var names: [String: String] = [:], missing = 0, lost = 0
        for s in spine {
            guard let t = z.text(s.0) else { missing += 1; continue }
            h.css.merge(t.groups("(?s)<style[^>]*>(.*?)</style>").reduce(into: [:]) { $0.merge(HTMLReader.parseCSS($1[1])) { a, _ in a } }) { a, _ in a }
            h.link = { $0.matches("^[a-z]+:") ? $0 : resolve($0, s.0) }
            h.image = { src in
                let p = resolve(src, s.0); if let n = names[p] { return n }
                guard let data = z.read(p), let ext = Images.ext(data) else { lost += 1; return nil }
                let n = Images.name(p, ext, taken: Set(names.values)); names[p] = n; d.images[n] = data; return n }
            h.read(t, file: s.0)
        }
        d.nodes = h.nodes
        if missing > 0 { d.warnings.append("\(missing) part\(missing == 1 ? "" : "s") of this EPUB couldn't be read, so some text may be missing.") }
        var at: [String: Int] = [:]; for (i, n) in d.nodes.enumerated() { for a in n.anchors where at[a] == nil { at[a] = i } }
        d.toc = toc.compactMap { t in (at[t.1] ?? at[t.1.components(separatedBy: "#")[0]]).map { TocEntry(title: t.0, node: $0, level: t.2) } }
        d.hasPrintedPages = d.nodes.contains { if case .page = $0.block { return true }; return $0.block.text.contains("<!-- p. ") }
        Images.report(lost, &d); Assemble.resolveLinks(&d)
        return d
    }
    static func strip(_ s: String) -> String { Entities.decode(s.replacing("<[^>]+>", "")).replacing("\\s+", " ").trimmed }
    /// "../Text/a%20b.xhtml#x" relative to "OEBPS/nav.xhtml" → "OEBPS/Text/a b.xhtml#x"
    static func resolve(_ href: String, _ base: String) -> String {
        let p = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let frag = p.count > 1 ? "#" + (p[1].removingPercentEncoding ?? p[1]) : ""
        if p[0].isEmpty { return base + frag }
        var parts = p[0].hasPrefix("/") ? [] : base.split(separator: "/").dropLast().map(String.init)
        for c in (p[0].removingPercentEncoding ?? p[0]).split(separator: "/") { if c == ".." { _ = parts.popLast() } else if c != "." { parts.append(String(c)) } }
        return parts.joined(separator: "/") + frag
    }
}

enum Images {
    static func report(_ lost: Int, _ d: inout Draft) { if lost > 0 { d.warnings.append("\(lost) picture\(lost == 1 ? "" : "s") in this file couldn't be read, so \(lost == 1 ? "it was" : "they were") left out.") } }
    static func ext(_ d: Data) -> String? {
        if d.starts(with: [0xFF, 0xD8]) { return "jpg" }; if d.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if d.starts(with: Array("GIF8".utf8)) { return "gif" }; if d.starts(with: Array("BM".utf8)) { return "bmp" }
        if d.count > 12, d.sub(8, 4) == Data("WEBP".utf8) { return "webp" }
        if d.starts(with: [0x49, 0x49, 0x2A, 0]) || d.starts(with: [0x4D, 0x4D, 0, 0x2A]) { return "tiff" }
        if String(decoding: d.prefix(400), as: UTF8.self).contains("<svg") { return "svg" }
        return nil
    }
    static func name(_ path: String, _ ext: String, taken: Set<String>) -> String {
        let base = Library.slug(((path as NSString).lastPathComponent as NSString).deletingPathExtension); var n = "\(base).\(ext)", c = 2
        while taken.contains(n) { n = "\(base)-\(c).\(ext)"; c += 1 }
        return n
    }
}
