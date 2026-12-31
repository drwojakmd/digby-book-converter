import Foundation

/// Links → notes, then nodes → chapters. Shared by every format.
enum Assemble {
    static let linkRx = "\(Token.linkOpen)([^\(Token.linkMid)]*)\(Token.linkMid)([^\(Token.linkClose)]*)\(Token.linkClose)"

    /// Turns the links in HTML-based books into footnotes, web links or plain words.
    static func resolveLinks(_ d: inout Draft) {
        var where_: [String: Int] = [:]
        for (i, n) in d.nodes.enumerated() { for a in n.anchors where where_[a] == nil { where_[a] = i } }
        func label(_ s: String) -> String { MD.plain(s).trimmingCharacters(in: CharacterSet(charactersIn: "[](){}.:^ \u{A0}")) }
        func isLabel(_ s: String) -> Bool { s.matches("^(\\d{1,4}|[*†‡§¶#]{1,4}|[a-z]|[ivxlc]{1,6})$") }
        var targets: [Int: String] = [:], refs: [Int: [Int]] = [:]
        // Pass 1: a reference sits inside a sentence and points at a block that starts with the same label.
        for (i, n) in d.nodes.enumerated() where n.block.text.contains(Token.linkOpen) {
            let t = n.block.text
            for m in t.groups("(?s)^(.*?)" + linkRx) + (t.groups(linkRx).dropFirst().map { ["", "x", $0[1], $0[2]] }) {
                let l = label(m[3]); guard isLabel(l), !MD.plain(m[1]).trimmed.isEmpty, let k = where_[m[2]], k != i, !d.nodes[k].block.isHeading else { continue }
                let start = MD.plain(d.nodes[k].block.text).trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "[](){}.:^ \u{A0}"))
                let numbered: Bool = { if case .item(_, _, let n?) = d.nodes[k].block { return String(n) == l }; return false }()
                guard numbered || start.hasPrefix(l) && !(start.dropFirst(l.count).first?.isNumber ?? false) && (l.first!.isLetter ? !(start.dropFirst(l.count).first?.isLetter ?? false) : true) else { continue }
                targets[k] = l; refs[i, default: []].append(k)
            }
        }
        // Pass 2: gather each note, including paragraphs that run on to the next one.
        let keys = targets.keys.sorted(); var used = Set<Int>()
        for (p, k) in keys.enumerated() {
            var parts = [d.nodes[k].block.text]; used.insert(k)
            if p + 1 < keys.count, keys[p + 1] - k <= 4 {
                for j in (k + 1)..<keys[p + 1] { if case .para(let t) = d.nodes[j].block { parts.append(t); used.insert(j) } else { break } } }
            var t = parts.joined(separator: " ")
            t = t.replacing(linkRx, "\(Token.linkOpen)$1\(Token.linkMid)$2\(Token.linkClose)")
            // Remove the label and any link back to the text.
            let l = NSRegularExpression.escapedPattern(for: targets[k]!)
            t = t.replacing("^\\s*((?:\(Token.linkOpen)[^\(Token.linkMid)]*\(Token.linkMid))?)\\s*<sup>\\s*(.*?)\\s*</sup>", "$1$2")
            t = t.replacing("^\\s*(?:<sup>)?[*]{0,3}(?:\(Token.linkOpen)[^\(Token.linkMid)]*\(Token.linkMid))?\\W{0,4}?\(l)\\W{0,3}?(?:\(Token.linkClose))?(?:</sup>)?[*]{0,3}[\\]).:]*\\s*(?:\(Token.linkClose))?\\s*", "")
            d.notes[k] = Note(label: targets[k]!, text: links(t, where_: [:], targets: [:], from: -1).replacing("\\s*[↩↑↵⏎]\u{FE0E}?\\s*$", "").trimmed)
        }
        let nodes = d.nodes
        for i in d.nodes.indices where d.nodes[i].block.text.contains(Token.linkOpen) {
            let mine = Set(refs[i] ?? [])
            d.nodes[i].block = nodes[i].block.mapText { links($0, where_: where_, targets: targets.filter { mine.contains($0.key) }, from: i) }
        }
        // The notes now live with their chapters, so take them out of the running text (keeping positions).
        for k in used { d.nodes[k].block = .para(""); }
    }

    private static func links(_ s: String, where_: [String: Int], targets: [Int: String], from: Int) -> String {
        guard s.contains(Token.linkOpen) else { return s }
        let ns = s as NSString; var o = "", at = 0
        for m in Rx.get(linkRx).matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            o += ns.substring(with: NSRange(location: at, length: m.range.location - at)); at = NSMaxRange(m.range)
            let h = ns.substring(with: m.range(at: 1)), t = ns.substring(with: m.range(at: 2))
            if let k = where_[h], targets[k] != nil { while o.last == " " { o.removeLast() }; o += Token.note(k) }
            else if h.matches("^(https?|mailto):"), !t.trimmed.isEmpty { o += "[\(t.trimmed)](\(h.replacingOccurrences(of: " ", with: "%20").replacingOccurrences(of: ")", with: "%29")))" }
            else { o += t }
        }
        o += ns.substring(from: at)
        return o.replacingOccurrences(of: Token.linkOpen, with: "").replacingOccurrences(of: Token.linkMid, with: "").replacingOccurrences(of: Token.linkClose, with: "")
    }

    /// Chooses chapter starts: the book's own contents list first, then its headings.
    static func chapters(_ d: inout Draft) -> [Chapter] {
        var cuts: [(Int, String)] = []
        let toc = d.toc.filter { $0.node >= 0 && $0.node < d.nodes.count && !$0.title.trimmed.isEmpty }
        if !toc.isEmpty {
            let top = toc.map(\.level).min()!
            let tops = toc.filter { $0.level == top }
            func words(_ a: Int, _ b: Int) -> Int { a < b ? d.nodes[a..<b].reduce(0) { $0 + $1.block.text.wordCount } : 0 }
            for (i, t) in tops.enumerated() {
                let end = i + 1 < tops.count ? tops[i + 1].node : d.nodes.count
                cuts.append((t.node, t.title))
                // A "Part" or a single book-wide entry holding many chapters is split at the next level down.
                let kids = toc.filter { $0.level == top + 1 && $0.node >= t.node && $0.node < end }
                if kids.count > 1, words(t.node, end) > 9000 || tops.count < 3 { for k in kids { cuts.append((k.node, k.title)) } }
            }
            cuts.sort { $0.0 < $1.0 }
        }
        if cuts.count < 2 {
            var by: [Int: [(Int, String)]] = [:]
            for (i, n) in d.nodes.enumerated() { if case .heading(let l, let t) = n.block { by[l, default: []].append((i, MD.plain(t))) } }
            if let l = by.keys.sorted().first(where: { by[$0]!.count >= 2 }) ?? by.keys.min() {
                cuts = by[l]!
                // Headings above that level (such as "Part One") start a chapter of their own.
                for k in by.keys where k < l { cuts += by[k]! }
                cuts.sort { $0.0 < $1.0 }
                // Two headings with nothing between them are one chapter opening.
                var m: [(Int, String)] = []
                for c in cuts {
                    if let p = m.last, d.nodes[p.0..<c.0].allSatisfy({ $0.block.isHeading || $0.block.text.trimmed.isEmpty }) { m[m.count - 1].1 = p.1 + ": " + c.1 } else { m.append(c) }
                }
                cuts = m
            }
        }
        var seen = Set<Int>(); cuts = cuts.filter { seen.insert($0.0).inserted }
        // Anything before the first chapter is front matter, unless it's only a page mark or a picture.
        if let f = cuts.first, f.0 > 0 {
            if d.nodes[..<f.0].contains(where: { if case .image = $0.block { return false }; if case .page = $0.block { return false }; return !$0.block.text.trimmed.isEmpty }) { cuts.insert((0, "Front matter"), at: 0) }
            else { cuts[0].0 = 0 }
        }
        if cuts.isEmpty { cuts = [(0, d.title.isEmpty ? "Text" : d.title)] }
        cuts = divide(cuts, d)
        var out: [Chapter] = [], carried: [Int: Block] = [:]; var lastPage: String?
        for (i, c) in cuts.enumerated() {
            let end = i + 1 < cuts.count ? cuts[i + 1].0 : d.nodes.count
            var b = d.nodes[c.0..<end].map(\.block)
            // A page mark just before a chapter belongs to that chapter.
            if case .page(let p, let mr)? = b.last, i + 1 < cuts.count { b.removeLast(); carried[i + 1] = .page(p, machineRead: mr) }
            if let k = carried.removeValue(forKey: i) { b.insert(k, at: 0) }
            let title = c.1.replacing("\\s+", " ").trimmed
            b = b.filter { if case .para(let t) = $0 { return !t.trimmed.isEmpty }; return true }
            // The title becomes the file's heading, so drop the copy in the text.
            var k = 0, rest = title.skeleton
            while k < b.count, !rest.isEmpty {
                if case .page = b[k] { k += 1; continue }; if case .image = b[k] { k += 1; continue }
                let s = MD.plain(b[k].text).skeleton
                if case .heading = b[k], !s.isEmpty, rest.hasPrefix(s) || rest.hasSuffix(s) && s.count > 3 { b.remove(at: k); rest = rest.hasPrefix(s) ? String(rest.dropFirst(s.count)) : ""; continue }
                if case .para = b[k], !s.isEmpty, s == rest { b.remove(at: k); rest = "" ; continue }
                break
            }
            // Headings inside a chapter start at level 2.
            let low = b.compactMap { if case .heading(let l, _) = $0 { return l }; return nil }.min() ?? 2
            b = b.map { if case .heading(let l, let t) = $0 { return .heading(min(6, l - low + 2), t) }; return $0 }
            var ch = Chapter(title: title, blocks: b)
            let pages = b.flatMap { x -> [String] in if case .page(let p, _) = x { return [p] }; return x.text.groups("<!-- p\\. ([^,>]+?)(?:,[^>]*)? -->").map { $0[1] } }
            let startsWithPage: Bool = { if case .page? = b.first(where: { if case .image = $0 { return false }; return true }) { return true }; return false }()
            if let f = startsWithPage ? pages.first : (lastPage ?? pages.first) { ch.pages = (f, pages.last ?? f) }
            lastPage = pages.last ?? lastPage
            number(&ch, d.notes)
            if ch.blocks.contains(where: { if case .page = $0 { return false }; if case .rule = $0 { return false }; return !$0.isHeading }) || !ch.notes.isEmpty { out.append(ch) }
            else if b.contains(where: { $0.isHeading }) || !(b.isEmpty) , title != "Front matter", !d.notes.isEmpty, title.lowercased().matches("notes|references") { d.facts.append("The notes from “\(title)” are now with the chapters that use them.") }
            else if !title.isEmpty { out.append(ch) }
        }
        return out
    }

    /// Splits any chapter too long for an AI tool to read comfortably in one go: at its own headings if it has them, otherwise by length.
    private static func divide(_ cuts: [(Int, String)], _ d: Draft) -> [(Int, String)] {
        let long = 15_000, piece = 8_000
        let w = d.nodes.map { $0.block.text.wordCount }
        func split(_ a: Int, _ z: Int, _ t: String, _ whole: Bool, _ root: String) -> [(Int, String)] {
            guard w[a..<z].reduce(0, +) > long else { return [(a, t)] }
            func isLabel(_ b: Block) -> Bool { guard case .para(let s) = b, !d.noisy else { return false }; let p = MD.plain(s).trimmed
                return p.count < 80 && p.matches("^(?i)(chapter|part|book|canto|section|lecture|letter|act)\\s+([0-9]+|[ivxlcd]+|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty)\\b[^,;]*$") }
            var by: [Int: [Int]] = [:]
            for i in (a + 1)..<max(a + 1, z) { if case .heading(let l, _) = d.nodes[i].block { if !d.noisy { by[l, default: []].append(i) } } else if isLabel(d.nodes[i].block) { by[0, default: []].append(i) } }
            for l in by.keys.sorted() where by[l]!.count >= (whole ? 2 : 3) {
                // Neighbouring labels with nothing between them are a list, such as a contents page.
                let at = by[l]!.enumerated().filter { k, i in w[i..<(k + 1 < by[l]!.count ? by[l]![k + 1] : z)].reduce(0, +) > 60 }.map(\.element)
                guard at.count >= 2 else { continue }
                let e = [a] + at + [z]
                return zip(e, e.dropFirst()).enumerated().flatMap { k, r -> [(Int, String)] in
                    let h = MD.plain(d.nodes[r.0].block.text).replacing("\\s+", " ").trimmed
                    return split(r.0, r.1, k == 0 ? t : (whole ? h : "\(root): \(h)"), false, whole ? h : root) } }
            var starts = [a], n = 0, inTable = false
            for i in a..<z { if case .para = d.nodes[i].block { inTable = false } else { inTable = true }
                if n >= piece, !inTable, w[i..<z].reduce(0, +) > piece / 3 { starts.append(i); n = 0 }; n += w[i] }
            return starts.count == 1 ? [(a, t)] : starts.enumerated().map { ($1, "\(t) (part \($0 + 1) of \(starts.count))") }
        }
        return cuts.enumerated().flatMap { k, c in split(c.0, k + 1 < cuts.count ? cuts[k + 1].0 : d.nodes.count, c.1, cuts.count == 1, c.1) }
    }

    /// Gives each note in a chapter a label that is unique in that chapter, keeping the book's own number where possible.
    private static func number(_ ch: inout Chapter, _ notes: [Int: Note]) {
        var names: [Int: String] = [:], taken = Set<String>(), order: [Int] = []
        ch.blocks = ch.blocks.map { $0.mapText { s in
            guard s.contains(Token.noteOpen) else { return s }
            var o = s
            for m in s.groups("\(Token.noteOpen)(\\d+)\(Token.noteClose)") {
                let k = Int(m[1])!
                guard let n = notes[k] else { o = o.replacingOccurrences(of: m[0], with: ""); continue }
                if names[k] == nil {
                    let base = n.label.matches("^[A-Za-z0-9]+$") ? n.label : "note\(order.count + 1)"
                    var l = base, c = 2; while !taken.insert(l).inserted { l = "\(base)-\(c)"; c += 1 }
                    names[k] = l; order.append(k)
                }
                o = o.replacingOccurrences(of: m[0], with: "[^\(names[k]!)]")
            }
            return o
        } }
        ch.notes = order.map { (names[$0]!, notes[$0]!.text) }
    }
}
