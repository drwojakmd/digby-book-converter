import Foundation

/// Turns book HTML into blocks. Deliberately forgiving: ebook HTML is often unclosed, nested wrongly or old.
final class HTMLReader {
    struct Style { var italic = false, bold = false }
    var css: [String: Style] = [:]
    var image: (String) -> String? = { _ in nil }
    var link: (String) -> String = { $0 }
    var pageAnchors: [String: String] = [:]
    private(set) var nodes: [Node] = []

    private enum Seg { case text(String, Style); case raw(String) }
    private struct Open { let tag: String; let style: Style }
    private var stack: [Open] = [], style = Style(), segs: [Seg] = [], anchors: [String] = []
    private var pendingImages: [Block] = [], skip: String?, skipDepth = 0
    private var headingLevel = 0, quote = 0, pre = 0, lists: [(ordered: Bool, n: Int)] = [], pendingItem: (Int, Int?)?
    private var rows: [[String]] = [], cell: [String]?, tables = 0, caption = 0, prefix = ""

    static let blockTags: Set<String> = ["p", "div", "section", "article", "aside", "header", "footer", "main", "body", "html", "center", "address", "dl", "dt", "dd",
        "figure", "figcaption", "caption", "h1", "h2", "h3", "h4", "h5", "h6", "li", "ul", "ol", "blockquote", "pre", "table", "tr", "td", "th", "tbody", "thead", "hr", "form", "fieldset", "mbp:pagebreak"]
    static let void: Set<String> = ["br", "hr", "img", "image", "meta", "link", "input", "col", "mbp:pagebreak", "wbr", "area", "base", "source", "param"]
    static let implied: [String: Set<String>] = ["p": ["p"], "li": ["li", "p"], "td": ["td", "th", "p"], "th": ["td", "th", "p"], "tr": ["tr", "td", "th", "p"], "dt": ["dt", "dd", "p"], "dd": ["dt", "dd", "p"]]

    static func parseCSS(_ s: String) -> [String: Style] {
        var out: [String: Style] = [:]
        for m in s.replacing("/\\*.*?\\*/", "", .dotMatchesLineSeparators).groups("([^{}]+)\\{([^{}]*)\\}") {
            let b = m[2].lowercased(); var st = Style()
            st.italic = b.matches("font-style\\s*:\\s*(italic|oblique)"); st.bold = b.matches("font-weight\\s*:\\s*(bold|[6-9]00)")
            guard st.italic || st.bold else { continue }
            for sel in m[1].split(separator: ",") {   // simple class selectors only: .x or tag.x
                if let c = String(sel).trimmed.groups("^[a-zA-Z0-9]*\\.([\\w-]+)$").first?[1] { out[c] = st }
            }
        }
        return out
    }

    /// `file` prefixes every anchor, so links between files resolve.
    func read(_ html: String, file: String) {
        prefix = file; anchors.append(file); stack = []; style = Style(); skip = nil
        let u = Array(html.utf8); var i = 0, textStart = 0
        func flushText(_ end: Int) { if end > textStart, skip == nil { addText(String(decoding: u[textStart..<end], as: UTF8.self)) } }
        while i < u.count {
            guard u[i] == 60 else { i += 1; continue }   // <
            if i + 3 < u.count, u[i + 1] == 33 {          // comment, doctype, CDATA
                flushText(i)
                if u[i + 2] == 45, u[i + 3] == 45 { i += 4; while i + 2 < u.count, !(u[i] == 45 && u[i + 1] == 45 && u[i + 2] == 62) { i += 1 }; i += 3 }
                else { while i < u.count, u[i] != 62 { i += 1 }; i += 1 }
                textStart = min(i, u.count); continue
            }
            guard i + 1 < u.count, u[i + 1] == 47 || u[i + 1] == 63 || (u[i + 1] | 32 >= 97 && u[i + 1] | 32 <= 122) else { i += 1; continue }
            flushText(i)
            var j = i + 1, q: UInt8 = 0
            while j < u.count { let c = u[j]; if q != 0 { if c == q { q = 0 } } else if c == 34 || c == 39 { if u[j - 1] == 61 || u[j - 1] == 32 { q = c } } else if c == 62 { break }; j += 1 }
            if j >= u.count { // an unclosed quote swallowed the rest: end the tag at the next ">" instead
                j = i + 1; while j < u.count, u[j] != 62 { j += 1 } }
            if u[i + 1] != 63 { tag(String(decoding: u[(i + 1)..<min(j, u.count)], as: UTF8.self)) }
            i = j + 1; textStart = min(i, u.count)
        }
        flushText(u.count); flush()
    }

    private func attrs(_ s: Substring) -> [String: String] {
        var o: [String: String] = [:]
        for m in String(s).groups("([\\w:.-]+)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'>]+))") { o[m[1].lowercased()] = Entities.decode(m[2] + m[3] + m[4]) }
        return o
    }

    private func tag(_ raw: String) {
        var s = Substring(raw); let closing = s.first == "/"; if closing { s = s.dropFirst() }
        let end = s.firstIndex { $0.isWhitespace || $0 == "/" } ?? s.endIndex
        var name = s[..<end].lowercased(); if name.hasPrefix("xhtml:") || name.hasPrefix("svg:") { name = String(name.split(separator: ":")[1]) }
        let selfClosed = raw.hasSuffix("/")
        if let sk = skip { if name == sk, !selfClosed { skipDepth += closing ? -1 : 1; if skipDepth == 0 { skip = nil } }; return }
        if closing { close(name); return }
        let a = attrs(s[end...])
        if ["head", "script", "style"].contains(name) || (name == "nav" && (a["epub:type"] ?? "").contains("toc")) || a["hidden"] != nil && name == "nav" {
            if !selfClosed { skip = name; skipDepth = 1 }; return }
        if let im = Self.implied[name] { while let t = stack.last, im.contains(t.tag) { close(t.tag) } }
        let isBlock = Self.blockTags.contains(name)
        if isBlock { flush() }
        for id in [a["id"], name == "a" ? a["name"] : nil].compactMap({ $0 }) {
            anchors.append("\(prefix)#\(id)")
            if let p = pageAnchors["\(prefix)#\(id)"] { pageMark(p) }
        }
        if (a["epub:type"] ?? "").contains("pagebreak") || a["role"] == "doc-pagebreak" {
            let p = a["title"] ?? a["aria-label"] ?? ""
            if !p.isEmpty { pageMark(p); if !selfClosed { skip = name; skipDepth = 1 }; return }
        }
        switch name {
        case "br": segs.append(.raw(pre > 0 ? "\n" : headingLevel > 0 || cell != nil ? " " : "  \n")); return
        case "hr": nodes.append(Node(.rule, take())); return
        case "img", "image":
            if let r = a["src"] ?? a["xlink:href"] ?? a["href"] ?? a["recindex"].map({ "recindex:\($0)" }), let n = image(r) {
                pendingImages.append(.image(name: n, alt: (a["alt"] ?? "").trimmed, caption: "")) }
            return
        case "mbp:pagebreak": return
        default: break
        }
        if selfClosed || Self.void.contains(name) { return }
        stack.append(Open(tag: name, style: style))
        for c in (a["class"] ?? "").split(separator: " ") { if let st = css[String(c)] { style.italic = style.italic || st.italic; style.bold = style.bold || st.bold } }
        if let st = a["style"]?.lowercased() {
            if st.matches("font-style\\s*:\\s*italic") { style.italic = true }; if st.matches("font-weight\\s*:\\s*(bold|[6-9]00)") { style.bold = true } }
        switch name {
        case "i", "em", "cite", "dfn": style.italic = true
        case "b", "strong": style.bold = true
        case "h1", "h2", "h3", "h4", "h5", "h6": headingLevel = Int(name.dropFirst())!
        case "blockquote": quote += 1
        case "pre": pre += 1
        case "ul": lists.append((false, 0))
        case "ol": lists.append((true, (Int(a["start"] ?? "") ?? 1) - 1))
        case "li":
            if lists.isEmpty { lists.append((false, 0)) }
            lists[lists.count - 1].n += 1; pendingItem = (lists.count - 1, lists.last!.ordered ? lists.last!.n : nil)
        case "table": tables += 1; if tables == 1 { rows = [] }
        case "tr": if tables == 1 { rows.append([]) }
        case "td", "th": if tables == 1 { cell = [] }
        case "figcaption", "caption": caption += 1
        case "sup": segs.append(.raw("<sup>"))
        case "sub": segs.append(.raw("<sub>"))
        case "a":
            let h = a["href"] ?? a["filepos"].map { "#fp\(Int($0) ?? 0)" }
            segs.append(.raw(h.map { "\(Token.linkOpen)\(link($0))\(Token.linkMid)" } ?? ""))
        default: break
        }
    }

    private func close(_ name: String) {
        guard let k = stack.lastIndex(where: { $0.tag == name }) else { return }
        while stack.count > k { let o = stack.last!; end(o.tag); style = o.style; stack.removeLast() }
    }

    private func end(_ name: String) {
        if Self.blockTags.contains(name) { flush() }
        switch name {
        case "h1", "h2", "h3", "h4", "h5", "h6": headingLevel = 0
        case "blockquote": quote = max(0, quote - 1)
        case "pre": pre = max(0, pre - 1)
        case "ul", "ol": _ = lists.popLast(); pendingItem = nil
        case "li": pendingItem = nil
        case "td", "th": if tables == 1, let c = cell { if rows.isEmpty { rows.append([]) }; rows[rows.count - 1].append(c.joined(separator: " ")); cell = nil }
        case "table":
            tables = max(0, tables - 1)
            if tables == 0 {
                rows = rows.filter { $0.contains { !$0.isEmpty } }
                if rows.map(\.count).max() ?? 0 > 1 { nodes.append(Node(.table(rows), take())) }
                else { for r in rows { for c in r { nodes.append(Node(.para(c), take())) } } }
                rows = []; placeImages()
            }
        case "figcaption", "caption": caption = max(0, caption - 1)
        case "sup": segs.append(.raw("</sup>"))
        case "sub": segs.append(.raw("</sub>"))
        case "a":
            // Close only a link this tag really opened (a plain <a id> opens nothing).
            for s in segs.reversed() { if case .raw(let r) = s { if r.hasPrefix(Token.linkOpen) { segs.append(.raw(Token.linkClose)); break }; if r == Token.linkClose || r.isEmpty { break } } }
        default: break
        }
    }

    private func pageMark(_ p: String) {
        if segs.contains(where: { if case .text(let t, _) = $0 { return !t.trimmed.isEmpty }; return false }) { segs.append(.raw(" <!-- p. \(p) --> ")) }
        else { nodes.append(Node(.page(p, machineRead: false))) }
    }
    private func addText(_ t: String) {
        var s = Entities.decode(t)
        if pre == 0 { s = s.replacing("[ \\t\\r\\n\\f]+", " ") }
        s = s.replacingOccurrences(of: "\u{AD}", with: "")
        if !s.isEmpty { segs.append(.text(s, style)) }
    }
    private func take() -> [String] { defer { anchors = [] }; return anchors }
    private func placeImages() { for b in pendingImages { nodes.append(Node(b, take())) }; pendingImages = [] }

    private func flush() {
        defer { segs = [] }
        let t = pre > 0 ? segs.map { if case .text(let s, _) = $0 { return s }; if case .raw("\n") = $0 { return "\n" }; return "" }.joined() : render()
        // A link left open by broken HTML must not swallow the next block.
        guard !t.trimmed.replacingOccurrences(of: "\u{A0}", with: "").isEmpty, t.contains(where: { $0.isLetter || $0.isNumber || $0.isPunctuation || $0.isSymbol }) else { if cell == nil { placeImages() }; return }
        if cell != nil { cell!.append(t); return }
        if caption > 0, pendingImages.isEmpty, let l = nodes.last, case .image(let n, let a, let c) = l.block { nodes[nodes.count - 1].block = .image(name: n, alt: a, caption: c.isEmpty ? t : c + " " + t); return }
        let b: Block
        if pre > 0 { b = .code(t.trimmingCharacters(in: .newlines)) }
        else if headingLevel > 0 { b = .heading(headingLevel, t.replacing("\\*+|\\s+\\n?", " ").replacing(" {2,}", " ").trimmed) }
        else if let (d, n) = pendingItem { b = .item(t, depth: d, number: n); pendingItem = nil }
        else if quote > 0 { b = .quote(t) }
        else { b = .para(t) }
        nodes.append(Node(b, take())); placeImages()
    }

    private func render() -> String {
        // Join neighbouring runs of the same style, then wrap each once, keeping spaces outside the marks.
        var merged: [Seg] = []
        for s in segs {
            if case .text(let t, let st) = s, case .text(let p, let ps)? = merged.last, ps.italic == st.italic && ps.bold == st.bold || t.trimmed.isEmpty { merged[merged.count - 1] = .text(p + t, ps) }
            else { merged.append(s) }
        }
        var o = ""
        for s in merged {
            switch s {
            case .raw(let r): o += r
            case .text(let t, let st): o += headingLevel > 0 ? t : MD.emphasise(MD.escape(t), italic: st.italic, bold: st.bold)
            }
        }
        if o.contains("<su") { o = o.replacing("<(su[pb])>(\\s*)</\\1>", "$2").replacing("<sup>\\s*(\(Token.linkOpen)[^\(Token.linkClose)]*\(Token.linkClose))\\s*</sup>", "$1") }
        return o.replacing(" {2,}(?!\\n)", " ").replacing("^(\\s|\\n)+|(\\s|\\n)+$", "")
    }
}

enum MD {
    static func escape(_ s: String) -> String {
        guard s.contains(where: { $0 == "*" || $0 == "<" || $0 == "`" }) else { return s }
        return s.replacingOccurrences(of: "*", with: "\\*").replacingOccurrences(of: "`", with: "\\`").replacing("<(?=[A-Za-z/!])", "\\\\<")
    }
    static func emphasise(_ t: String, italic: Bool, bold: Bool) -> String {
        guard italic || bold else { return t }
        let core = t.trimmed; guard core.contains(where: { $0.isLetter || $0.isNumber }) else { return t }
        let m = (bold ? "**" : "") + (italic ? "*" : "")
        let lead = t.prefix { $0.isWhitespace }, tail = String(t.reversed().prefix { $0.isWhitespace }.reversed())
        return lead + m + core + String(m.reversed()) + tail
    }
    /// The words alone: no emphasis, links, notes or page marks. Used for searching and checking.
    static func plain(_ s: String) -> String {
        guard s.contains(where: { "*<[\\`\u{E000}\u{E003}".contains($0) }) else { return s }
        return s.replacing("<!--.*?-->", " ").replacing("\\[\\^[^\\]]+\\]", "").replacing("\(Token.noteOpen)\\d+\(Token.noteClose)", "")
            .replacing("\(Token.linkOpen)[^\(Token.linkMid)]*\(Token.linkMid)|\(Token.linkClose)", "").replacing("\\[([^\\]]*)\\]\\([^)]*\\)", "$1")
            .replacing("</?su[pb]>", "").replacing("(?<!\\\\)\\*", "").replacing("\\\\([*`<>#+.\\-])", "$1")
    }
}

enum Entities {
    static let named: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "shy": "", "mdash": "—", "ndash": "–", "hellip": "…",
        "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "sbquo": "‚", "bdquo": "„", "laquo": "«", "raquo": "»", "copy": "©", "reg": "®", "trade": "™", "bull": "•", "middot": "·",
        "deg": "°", "plusmn": "±", "times": "×", "divide": "÷", "frac12": "½", "frac14": "¼", "frac34": "¾", "sup1": "¹", "sup2": "²", "sup3": "³", "sect": "§", "para": "¶", "dagger": "†", "Dagger": "‡",
        "euro": "€", "pound": "£", "yen": "¥", "cent": "¢", "eacute": "é", "egrave": "è", "ecirc": "ê", "euml": "ë", "aacute": "á", "agrave": "à", "acirc": "â", "auml": "ä", "aring": "å", "atilde": "ã", "aelig": "æ",
        "ccedil": "ç", "iacute": "í", "igrave": "ì", "icirc": "î", "iuml": "ï", "ntilde": "ñ", "oacute": "ó", "ograve": "ò", "ocirc": "ô", "ouml": "ö", "otilde": "õ", "oslash": "ø", "oelig": "œ", "szlig": "ß",
        "uacute": "ú", "ugrave": "ù", "ucirc": "û", "uuml": "ü", "yacute": "ý", "Eacute": "É", "Egrave": "È", "Aacute": "Á", "Agrave": "À", "Auml": "Ä", "Aring": "Å", "AElig": "Æ", "Ccedil": "Ç", "Ouml": "Ö", "Oslash": "Ø", "Uuml": "Ü",
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "mu": "μ", "pi": "π", "sigma": "σ", "le": "≤", "ge": "≥", "ne": "≠", "minus": "−", "infin": "∞", "rarr": "→", "larr": "←",
        "ensp": "\u{2002}", "emsp": "\u{2003}", "thinsp": "\u{2009}", "zwnj": "", "zwj": "", "prime": "′", "Prime": "″", "iexcl": "¡", "iquest": "¿", "ordm": "º", "ordf": "ª"]
    static func decode(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var o = "", i = s.startIndex
        while i < s.endIndex {
            if s[i] == "&", let e = s[i...].prefix(12).firstIndex(of: ";") {
                let n = String(s[s.index(after: i)..<e])
                var r = named[n]
                if n.hasPrefix("#"), let v = n.dropFirst().first == "x" || n.dropFirst().first == "X" ? UInt32(n.dropFirst(2), radix: 16) : UInt32(n.dropFirst()) {
                    // Numbers 128–159 are really Windows characters in old books.
                    r = (128...159).contains(v) ? String(data: Data([UInt8(v)]), encoding: .windowsCP1252) : Unicode.Scalar(v).map { String(Character($0)) } }
                if let r { o += r; i = s.index(after: e); continue }
            }
            o.append(s[i]); i = s.index(after: i)
        }
        return o
    }
}
