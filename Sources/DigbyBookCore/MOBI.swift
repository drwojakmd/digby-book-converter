import Foundation

/// MOBI and AZW3. Written from the published format descriptions; protected books are refused, never unlocked.
enum MOBIReader {
    static func read(_ url: URL) throws -> Draft {
        let f = try Data(contentsOf: url)
        let bad = BookError("Digby couldn't read this Kindle book.", "It may be damaged, or a newer Kindle format. An EPUB of the same book will work better.")
        if f.starts(with: Array("CONT".utf8)) { throw BookError("This is a Kindle KFX book, which Digby can't open.", "Use an EPUB, a PDF or your own manuscript instead.") }
        guard f.count > 100, ["BOOKMOBI", "TEXtREAd"].contains(String(decoding: f.sub(60, 8), as: UTF8.self)) else { throw bad }
        let n = f.u16(76); let off = (0..<n).map { f.u32(78 + 8 * $0) } + [f.count]
        func rec(_ i: Int) -> Data? { i >= 0 && i < n && off[i] <= off[i + 1] && off[i + 1] <= f.count ? f.sub(off[i], off[i + 1] - off[i]) : nil }
        guard let h = rec(0), h.count >= 16 else { throw bad }
        if h.u16(12) != 0 { throw BookError("This book is copy-protected.", "Digby doesn't open protected books. Use a copy from the publisher without protection, or your own manuscript.") }
        let mobi = h.count > 24 && h.sub(16, 4) == Data("MOBI".utf8), hl = mobi ? h.u32(20) : 0, version = mobi ? h.u32(36) : 1
        let enc: String.Encoding = mobi && h.u32(28) == 65001 ? .utf8 : .windowsCP1252
        let flags = mobi && hl >= 0xE4 ? h.u16(0xF2) : 0
        let expand: (Data) throws -> Data
        switch h.u16(0) {
        case 1: expand = { $0 }
        case 2: expand = palmDoc
        case 17480: let huff = try Huff(rec, h.u32(0x70), h.u32(0x74), bad); expand = { try huff.unpack($0) }
        default: throw bad }
        var raw = Data()
        for i in 1...max(1, h.u16(8)) {
            guard var r = rec(i) else { throw bad }
            for b in stride(from: 15, through: 1, by: -1) where flags >> b & 1 == 1 {   // extra data hung on the end of each record
                var v = 0, s = 0, k = r.count - 1
                while k >= 0 { let c = r.at(k); v |= (c & 0x7F) << s; s += 7; k -= 1; if c & 0x80 != 0 || s >= 28 { break } }
                r = r.sub(0, max(0, r.count - v)) }
            if flags & 1 == 1, r.count > 0 { r = r.sub(0, max(0, r.count - (r.at(r.count - 1) & 3) - 1)) }
            raw += try expand(r)
        }
        let length = h.u32(4); if length > 0, raw.count > length { raw = raw.sub(0, length) }

        var d = Draft(); d.format = version >= 8 ? "AZW3" : "MOBI"
        func str(_ x: Data) -> String { String(data: x, encoding: enc) ?? String(decoding: x, as: UTF8.self) }
        if mobi {
            let a = h.u32(84), l = h.u32(88); if a > 0, a + l <= h.count { d.title = Entities.decode(str(h.sub(a, l))) }
            if h.u32(128) & 0x40 != 0 { let e = 16 + hl
                if e + 12 <= h.count, h.sub(e, 4) == Data("EXTH".utf8) { var p = e + 12
                    for _ in 0..<h.u32(e + 8) { let t = h.u32(p), l = h.u32(p + 4); guard l >= 8, p + l <= h.count else { break }
                        let v = Entities.decode(str(h.sub(p + 8, l - 8))).trimmed
                        if t == 100 { d.authors.append(v) } else if t == 503 { d.title = v } else if t == 106 { d.year = v.groups("\\d{4}").first?[0] ?? "" } else if t == 524 { d.language = v }
                        p += l } } }
        }
        let first = mobi ? h.u32(0x6C) : n; var names: [Int: String] = [:]
        func image(_ i: Int) -> String? {
            if let x = names[i] { return x }
            guard i > 0, let x = rec(first + i - 1), let e = Images.ext(x), e != "svg" else { return nil }
            let nm = String(format: "image-%03d.%@", i, e); names[i] = nm; d.images[nm] = x; return nm }
        let r = HTMLReader(); var lost = 0
        r.image = { s in
            func found(_ i: Int?) -> String? { let n = i.flatMap(image); if n == nil { lost += 1 }; return n }
            if s.hasPrefix("recindex:") { return found(Int(s.dropFirst(9))) }
            if let m = s.groups("^kindle:embed:([0-9A-Va-v]+)").first { return found(Int(m[1], radix: 32)) }
            return nil }
        r.link = { $0.hasPrefix("#") ? "b" + $0 : $0 }
        if version >= 8 {
            // The text is followed by style sheets and drawings; the FDST record says where each part starts.
            var parts = [raw]
            if h.u32(0xC0) != 0xFFFF_FFFF, let s = rec(h.u32(0xC0)), s.starts(with: Array("FDST".utf8)) {
                let c = s.u32(8); parts = (0..<c).compactMap { let a = s.u32(12 + 8 * $0), b = s.u32(16 + 8 * $0); return a <= b && b <= raw.count ? raw.sub(a, b - a) : nil } }
            for p in parts.dropFirst() { let t = str(p); if !t.contains("<svg") { r.css.merge(HTMLReader.parseCSS(t)) { a, _ in a } } }
            r.read(str(parts.first ?? raw), file: "b")
            d.nodes = r.nodes
        } else {
            // Links are byte positions: plant an anchor at each one before decoding.
            let latin = String(data: raw, encoding: .isoLatin1) ?? ""
            let spots = Set(latin.groups("filepos\\s*=\\s*[\"']?0*(\\d+)").compactMap { Int($0[1]) }).filter { $0 > 0 && $0 < raw.count }.sorted()
            var html = Data(), at = 0
            for s0 in spots { var s = s0
                if s < at { continue }
                // never split a tag or a multi-byte letter
                if let lt = raw[at..<s].lastIndex(of: 60), !raw[lt..<s].contains(62) { s = lt }
                while s > at, raw[s] & 0xC0 == 0x80, enc == .utf8 { s -= 1 }
                html += raw[at..<s]; html += Data("<a id=\"fp\(s0)\"></a>".utf8); at = s }
            html += raw[at...]
            let text = str(html); r.read(text, file: "b"); d.nodes = r.nodes
            var where_: [String: Int] = [:]; for (i, x) in d.nodes.enumerated() { for a in x.anchors where where_[a] == nil { where_[a] = i } }
            // The book's contents page: the guide says where it is; otherwise, look for a run of links.
            func listing(_ k: Int) { d.toc = []
                var gap = 0
                for x in d.nodes[k...] {
                    let l = x.block.text.groups("^\\W*" + Assemble.linkRx)
                    if l.isEmpty { gap += 1; if gap > 3 { break }; continue }; gap = 0
                    let t = MD.plain(l[0][2]).trimmed; if let j = where_[l[0][1]], !t.isEmpty { var lv = 0; if case .item(_, let dp, _) = x.block { lv = dp }; d.toc.append(TocEntry(title: t, node: j, level: lv)) }
                }
                let e = d.toc.map(\.node); if e != e.sorted() { d.toc.sort { $0.node < $1.node } }
            }
            if let g = text.groups("<reference[^>]*type=\"toc\"[^>]*filepos=\"?0*(\\d+)").first ?? text.groups("<reference[^>]*filepos=\"?0*(\\d+)\"?[^>]*type=\"toc\"").first, let k = where_["b#fp\(g[1])"] { listing(k) }
            if d.toc.count < 2 { d.toc = []
                let starts = d.nodes.indices.filter { d.nodes[$0].block.text.matches("^\\W*" + Assemble.linkRx) }
                for (p, k) in starts.enumerated() where p + 3 < starts.count && starts[p + 3] - k < 8 { listing(k); break }
                // Forward links to plain numbers are notes, not chapters.
                if d.toc.count < 3 || d.toc.filter({ $0.title.matches("^\\W*\\d+\\W*$") }).count * 2 > d.toc.count { d.toc = [] } }
        }
        Images.report(lost, &d); Assemble.resolveLinks(&d)
        if d.nodes.isEmpty { throw bad }
        return d
    }

    static func palmDoc(_ d: Data) throws -> Data {
        let s = [UInt8](d); var o = [UInt8](); o.reserveCapacity(4096); var i = 0
        while i < s.count { let c = Int(s[i]); i += 1
            switch c {
            case 1...8: o += s[i..<min(i + c, s.count)]; i += c
            case 0, 9...0x7F: o.append(UInt8(c))
            case 0xC0...0xFF: o.append(32); o.append(UInt8(c ^ 0x80))
            default: guard i < s.count else { return Data(o) }
                let p = (c << 8 | Int(s[i])) & 0x3FFF; i += 1; let dist = p >> 3
                guard dist > 0, dist <= o.count else { throw BookError("Part of this book is damaged.", "Try a different copy.") }
                for _ in 0..<((p & 7) + 3) { o.append(o[o.count - dist]) }
            } }
        return Data(o)
    }

    /// The "HUFF/CDIC" compression used by many Amazon-made files.
    final class Huff {
        private var quick: [(len: Int, done: Bool, max: UInt64)] = [], lo = [UInt64](repeating: 0, count: 33), hi = [UInt64](repeating: 0, count: 33)
        private var words: [(Data, Bool)] = []; private let bad: BookError; private var depth = 0
        init(_ rec: (Int) -> Data?, _ start: Int, _ count: Int, _ bad: BookError) throws {
            self.bad = bad
            guard count > 1, let h = rec(start), h.starts(with: Array("HUFF".utf8)) else { throw bad }
            let a = h.u32(8), b = h.u32(12)
            for i in 0..<256 { let v = h.u32(a + 4 * i), l = v & 31; guard l > 0 else { throw bad }
                quick.append((l, v & 0x80 != 0, (UInt64(v >> 8) + 1) << UInt64(32 - l) - 1)) }
            for l in 1...32 { lo[l] = UInt64(h.u32(b + 8 * (l - 1))) << UInt64(32 - l); hi[l] = (UInt64(h.u32(b + 8 * (l - 1) + 4)) + 1) << UInt64(32 - l) - 1 }
            for r in 1..<count { guard let c = rec(start + r), c.starts(with: Array("CDIC".utf8)) else { throw bad }
                let total = c.u32(8), bits = c.u32(12)
                for i in 0..<min(1 << bits, total - words.count) { let o = c.u16(16 + 2 * i), l = c.u16(16 + o); guard 18 + o + (l & 0x7FFF) <= c.count else { throw bad }
                    words.append((c.sub(18 + o, l & 0x7FFF), l & 0x8000 != 0)) } }
        }
        func unpack(_ d: Data) throws -> Data {
            depth += 1; defer { depth -= 1 }; guard depth < 40 else { throw bad }
            var left = d.count * 8, pos = 0, out = Data(); let b = [UInt8](d) + [UInt8](repeating: 0, count: 16)
            while true {
                let k = pos >> 3; guard k + 5 <= b.count else { break }
                var v: UInt64 = 0; for j in 0..<5 { v = v << 8 | UInt64(b[k + j]) }
                let code = v >> UInt64(8 - pos & 7) & 0xFFFF_FFFF
                var (len, done, mx) = quick[Int(code >> 24)]
                if !done { while len < 32, code < lo[len] { len += 1 }; mx = hi[len] }
                pos += len; left -= len; if left < 0 { break }
                guard mx >= code else { throw bad }
                let i = Int((mx - code) >> UInt64(32 - len)); guard i < words.count else { throw bad }
                if !words[i].1 { words[i] = (try unpack(words[i].0), true) }
                out += words[i].0
            }
            return out
        }
    }
}
