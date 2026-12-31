import PDFKit
import Vision

/// Something the reader did to the page.
public struct Mark: Codable {
    public enum Kind: String, Codable { case highlight, underline, struck, circle, side, note, symbol, comment }
    public var kind: Kind, page = "", sheet = 0        // printed page, and position in the marked file (from 1)
    public var color: String? = nil, text = ""         // the book's words; empty for handwriting on its own
    public var beside = "", picture: String? = nil, reading: String? = nil
    public var machineRead = false
    public var spot = CGRect.zero   // where on the page, 0…1, measured from the bottom left corner
    var top = 0.0
    enum CodingKeys: String, CodingKey { case kind, page, sheet, color, text, beside, picture, reading, machineRead, spot }
}
public struct MarkSet { public var marks: [Mark] = [], pictures: [String: Data] = [:], look: [(page: String, why: String)] = [], warnings: [String] = [], facts: [String] = [], sheets = 0, book: Book, source = ""; init(book: Book) { self.book = book } }

struct Word { var text: String, box: CGRect, line = 0 }

/// Works out what each stroke on a page means, given where the page's words are.
struct PageMarks {
    var words: [Word], lines: [CGRect] = [], feet: [Double] = [], h = 11.0, pitch = 15.0, reach = 0.08      // h: typical line height
    init(_ w: [Word]) {
        words = w
        // Words belong to one line while they stay level and move right.
        for i in words.indices { let b = words[i].box
            if i > 0, let l = lines.last, abs(l.midY - b.midY) < max(l.height, b.height) * 0.45, b.minX > words[i - 1].box.minX - 2 { lines[lines.count - 1] = l.union(b) } else { lines.append(b) }
            words[i].line = lines.count - 1 }
        let hs = lines.map { Double($0.height) }.sorted(); if !hs.isEmpty { h = max(5, hs[hs.count / 2]) }
        feet = lines.map { Double($0.minY + $0.height * 0.2) }; pitch = h * 1.35
        let gaps = zip(feet, feet.dropFirst()).map { $0 - $1 }.filter { $0 > h * 0.8 && $0 < h * 2.5 }.sorted(); if gaps.count > 2 { pitch = gaps[gaps.count / 2] }
    }

    static func color(_ c: (Double, Double, Double)) -> String {
        let mx = max(c.0, c.1, c.2), mn = min(c.0, c.1, c.2), d = mx - mn; if d < 0.13 || d / max(mx, 0.01) < 0.15 { return mx < 0.35 ? "black" : "grey" }
        var hue = mx == c.0 ? (c.1 - c.2) / d : mx == c.1 ? 2 + (c.2 - c.0) / d : 4 + (c.0 - c.1) / d; hue *= 60; if hue < 0 { hue += 360 }
        switch hue { case ..<17: return "red"; case ..<46: return "orange"; case ..<72: return "yellow"; case ..<165: return "green"; case ..<255: return "blue"; case ..<312: return "purple"; case ..<343: return "pink"; default: return "red" } }
    static func isHighlighter(_ s: Stroke, _ h: Double) -> Bool { !s.patch && (s.alpha < 0.95 && s.width > h * 0.25 || s.width > h * 0.6 && color(s.color) != "black") }

    /// Which words a highlighter stroke passes over: at least half of the word's middle must be under the ink.
    func covered(_ s: Stroke) -> [Int] {
        let r = max(s.width / 2, 1), near = s.box.insetBy(dx: -r, dy: -r)
        let on = words.indices.filter { i in let b = words[i].box; guard near.intersects(b) else { return false }
            let n = max(5, Int(b.width / 2)); var hit = 0
            for k in 0..<n { let p = CGPoint(x: b.minX + b.width * (CGFloat(k) + 0.5) / CGFloat(n), y: b.minY + b.height * 0.5); if Self.distance(p, s.pts) <= r { hit += 1 } }
            return Double(hit) >= Double(n) * 0.5 }
        // One level sweep that spills onto the line above or below was meant for the line it covers best.
        let by = Dictionary(grouping: on, by: { words[$0].line }); guard by.count > 1, Double(s.box.height) < pitch * 0.7 else { return on }
        func depth(_ i: [Int]) -> Double { var hit = 0; for k in i { let b = words[k].box; for f in [0.2, 0.35, 0.5, 0.65, 0.8] { if Self.distance(CGPoint(x: b.midX, y: b.minY + b.height * f), s.pts) <= r { hit += 1 } } }; return Double(hit) / Double(i.count * 5) }
        let d = by.mapValues(depth), top = d.values.max()!; return on.filter { d[words[$0].line]! >= top * 0.75 } }
    static func distance(_ p: CGPoint, _ q: [CGPoint]) -> Double {
        if q.count == 1 { return hypot(p.x - q[0].x, p.y - q[0].y) }; var best = Double.infinity
        for (a, b) in zip(q, q.dropFirst()) { let dx = b.x - a.x, dy = b.y - a.y, l = dx * dx + dy * dy, t = l == 0 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / l)); best = min(best, hypot(p.x - a.x - t * dx, p.y - a.y - t * dy)) }
        return best }

    /// How far down the next line of print is.
    func below(_ l: Int) -> Double { let b = lines[l]; return lines.indices.filter { feet[$0] < feet[l] - h * 0.6 && lines[$0].minX < b.maxX && lines[$0].maxX > b.minX }.map { feet[l] - feet[$0] }.min().map { min($0, pitch * 2) } ?? pitch * 1.5 }

    /// Stretches of a stroke that run along just under lines of text. Nil when the stroke isn't an underline.
    func underlines(_ s: Stroke) -> [(line: Int, from: Double, to: Double)]? {
        let b = s.box; guard b.width > max(h * 0.8, 7), s.pts.count > 1 else { return nil }
        // Joined-up writing doubles back on itself far more than a line does.
        if b.height > h * 0.4, b.height < h * 1.5, s.length > Double(b.width) * 1.6, !(b.width > h * 1.8 && Double(b.height) < h * 0.9 && flat(s)) { return nil }
        let near = lines.indices.filter { lines[$0].insetBy(dx: -h * 1.5, dy: -h * 0.7).intersects(b) }; guard !near.isEmpty else { return nil }
        // A long flat stroke is judged as a whole: it often starts under one line and drifts into the next.
        if b.width > max(h * 1.5, b.height * 2.2), b.height < h * 1.5 { let d = dense(s); var best: (Double, Int, Double, Double)?
            for l in near { let q = d.filter { $0.x > lines[l].minX - 2 && $0.x < lines[l].maxX + 2 }; guard q.count > d.count * 3 / 5 || Double(q.count) * 1.5 > Double(lines[l].width) * 0.8 else { continue }
                let f = (feet[l] - q.reduce(0) { $0 + $1.y } / Double(q.count)) / pitch; if f > -0.14, f < 0.76 * below(l) / pitch, best == nil || abs(f - 0.2) < best!.0 { best = (abs(f - 0.2), l, q.map { Double($0.x) }.min()!, q.map { Double($0.x) }.max()!) } }
            if let r = best { return [(r.1, r.2, r.3)] } }
        var by: [Int: [CGPoint]] = [:], total = 0
        for p in dense(s) { total += 1
            // distance below the letters' feet; a line's box reaches a little lower, to the tails of g and y
            let c = near.filter { p.x > lines[$0].minX - h * 1.2 && p.x < lines[$0].maxX + h * 1.2 }.map { ($0, feet[$0] - Double(p.y)) }.filter { $0.1 > -h * 0.14 && $0.1 < h * 0.62 }.min { abs($0.1 - 0.12 * h) < abs($1.1 - 0.12 * h) }
            if let c { by[c.0, default: []].append(p) } }
        var out: [(line: Int, from: Double, to: Double)] = [], good = 0
        for (l, q) in by { let x0 = q.map(\.x).min()!, x1 = q.map(\.x).max()!, y0 = q.map(\.y).min()!, y1 = q.map(\.y).max()!
            guard x1 - x0 > max(h * 0.8, 7), x1 - x0 > (y1 - y0) * 2.4, Double(q.count) > Double(total) * 0.12 else { continue }; good += q.count; out.append((l, x0, x1)) }
        return Double(good) > Double(total) * 0.75 ? out : nil }
    /// A line gone over more than once keeps running along; writing keeps turning up and down.
    private func flat(_ s: Stroke) -> Bool { guard !s.patch else { return false }; var up = 0.0, along = 0.0; for (a, b) in zip(s.pts, s.pts.dropFirst()) { up += abs(Double(a.y - b.y)); along += abs(Double(a.x - b.x)) }; return up < along * 0.3 }
    private func dense(_ s: Stroke) -> [CGPoint] { if s.patch { return s.pts }; var o = [s.pts[0]]; for p in s.pts.dropFirst() { let a = o.last!, d = hypot(p.x - a.x, p.y - a.y); if d < 1.5 { if d > 0.7 { o.append(p) }; continue }; let n = Int(d / 1.5); for k in 1...n { o.append(CGPoint(x: a.x + (p.x - a.x) * CGFloat(k) / CGFloat(n), y: a.y + (p.y - a.y) * CGFloat(k) / CGFloat(n))) } }; return o }

    /// Words with ink on all four sides: a circle or box drawn round them.
    func enclosed(_ s: Stroke) -> [Int] {
        let q = s.full.isEmpty ? dense(s) : s.full; let b = q.reduce(CGRect.null) { $0.union(CGRect(x: $1.x, y: $1.y, width: 0.01, height: 0.01)) }; guard b.width > h * 0.9, b.height > h * (s.patch ? 1.1 : 0.75) else { return [] }
        return words.indices.filter { i in let w = words[i].box, c = CGPoint(x: w.midX, y: w.midY); guard b.contains(c) else { return false }
            var l = false, r = false, u = false, d = false
            for p in q where !s.patch || !w.insetBy(dx: -0.5, dy: w.height * 0.24).contains(p) { if abs(p.y - c.y) < 2.5 { if p.x < c.x { l = true } else { r = true } }; if abs(p.x - c.x) < 2.5 { if p.y < c.y { d = true } else { u = true } } }
            return l && r && u && d } }

    /// Everything inside a loop, once most of what's inside has been seen to be enclosed.
    func round(_ s: Stroke) -> [Int] { let e = enclosed(s); guard !e.isEmpty else { return e }
        let q = (s.full.isEmpty ? s.pts : s.full), x0 = q.map(\.x).min()!, x1 = q.map(\.x).max()!, y0 = q.map(\.y).min()!, y1 = q.map(\.y).max()!, within = words.indices.filter { let b = words[$0].box; return b.midY > y0 && b.midY < y1 && min(b.maxX, x1) - max(b.minX, x0) > b.width * 0.65 }
        return e.count * 2 >= within.count ? within : e }

    /// Neighbouring marked words become one passage. A short slip in the middle doesn't break it.
    func passages(_ on: [Int: String], slip: Int = 1) -> [(String, [Int])] {
        var out: [(String, [Int])] = []; let k = on.keys.sorted()
        for i in k { if let l = out.last, l.0 == on[i]!, i - l.1.last! <= slip + 1 { out[out.count - 1].1 += Array((l.1.last! + 1)...i) } else { out.append((on[i]!, [i])) } }
        return out }
    func area(_ i: [Int]) -> CGRect { i.reduce(CGRect.null) { $0.union(words[$1].box) } }
    /// A small raised number after a word points to a footnote. It isn't part of the sentence.
    private func footnote(_ k: Int) -> Bool { let w = words[k]; guard w.text.matches("^\\d{1,3}[.,;]?$"), k > 0, words[k - 1].line == w.line else { return false }; let l = lines[w.line]; return w.box.height < l.height * 0.8 && w.box.midY > l.midY + l.height * 0.06 }
    func text(_ i: [Int]) -> String { let all = i, i = all.filter { !footnote($0) }; if i.isEmpty { return all.map { words[$0].text }.joined(separator: " ") }; var o = ""; for (n, k) in i.enumerated() { let w = words[k].text
            if n > 0, words[k].line != words[i[n - 1]].line, o.matches("\\p{L}-$"), w.first?.isLowercase ?? false { let a = o.groups("(\\p{L}+)-$").first?[1] ?? "", b = w.groups("^\\p{L}+").first?[0] ?? ""; o = (PDFReader.isWord(a + b) || !PDFReader.isWord(a) || !PDFReader.isWord(b) ? String(o.dropLast()) : o) + w }
            else if o.hasSuffix("\u{AD}") { o = o.dropLast() + w } else { o += (o.isEmpty ? "" : " ") + w } }
        return o.replacingOccurrences(of: "\u{AD}", with: "") }

    /// Underlines found in a picture come in pieces, joined to whatever they touch. This looks along the strip under
    /// each line for ink that runs on and stays thin, whichever shapes it belongs to, and takes it out of them.
    private func pooled(_ all: [Stroke]) -> ([Int: [(Double, Double)]], [Stroke]) {
        guard all.contains(where: \.patch) else { return ([:], all) }
        let loop = all.map { s -> CGRect? in guard s.patch, !enclosed(s).isEmpty else { return nil }; return (s.full.isEmpty ? s.pts : s.full).reduce(CGRect.null) { $0.union(CGRect(x: $1.x, y: $1.y, width: 0.01, height: 0.01)) } }
        var out: [Int: [(Double, Double)]] = [:], used = [Set<Int>](repeating: [], count: all.count); let bin = 1.5
        for l in lines.indices { var cols: [Int: [(Int, Int, Double)]] = [:]; let limit = feet[l] - min(h * 1.15, below(l) * 0.62)
            for (k, s) in all.enumerated() where s.patch && s.box.insetBy(dx: -h, dy: -h * 0.7).intersects(lines[l]) { for (j, p) in s.pts.enumerated() where Double(p.y) < feet[l] + h * reach && Double(p.y) > limit - h * 0.3 && p.x > lines[l].minX - h && p.x < lines[l].maxX + h { cols[Int(Double(p.x) / bin), default: []].append((k, j, Double(p.y))) } }
            // Ink that carries on downwards is writing, not underlining. Another shape further down doesn't matter.
            cols = cols.compactMapValues { v in let deep = Set(v.filter { $0.2 < limit }.map(\.0)), keep = v.filter { !deep.contains($0.0) }; return keep.isEmpty ? nil : keep }
            let x = cols.keys.sorted(); var runs: [[Int]] = []; for c in x { if let e = runs.last?.last, Double(c - e) * bin < h * (reach > 0.1 ? 0.8 : 0.45) { runs[runs.count - 1].append(c) } else { runs.append([c]) } }
            for r in runs { let width = Double(r.last! - r[0] + 1) * bin; guard width > h * 1.1, Double(r.count) * bin > width * (reach > 0.1 ? 0.45 : 0.7) else { continue }
                // An underline's lower edge hardly moves from one letter to the next, and the line is thin. Handwriting is neither.
                let low = r.map { cols[$0]!.map(\.2).min()! }, thin = r.map { cols[$0]!.map(\.2).max()! - cols[$0]!.map(\.2).min()! }.sorted(), w = max(2, Int(h * 0.5 / bin)); var drift: [Double] = []
                for a in stride(from: 0, to: r.count, by: w) { let y = low[a..<min(r.count, a + w)]; drift.append(y.max()! - y.min()!) }
                let wiggle = zip(r, r.dropFirst()).reduce(0.0) { $0 + abs(cols[$1.0]!.map(\.2).min()! - cols[$1.1]!.map(\.2).min()!) } / width
                drift.sort(); guard drift[drift.count / 2] < h * 0.13, wiggle < 0.45, thin[thin.count / 2] < h * 0.2 else { continue }
                // the top and bottom of a box drawn round a passage aren't underlines
                let from = Set(r.flatMap { cols[$0]!.map(\.0) }); if from.count == 1, let q = loop[from.first!], Double(q.height) <= h * 2.2, width < Double(q.width) * 0.97, low.reduce(0, +) / Double(low.count) < Double(q.minY) + h * 0.4 { continue }   // the lower edge of a ring
                if from.count == 1, let q = loop[from.first!], Double(q.height) > h * 2.2, width > Double(q.width) * 0.6 { let m = low.reduce(0, +) / Double(low.count), up = m < Double(q.minY) + h * 0.7, down = m > Double(q.maxY) - h * 0.7, s = all[from.first!]
                    // a real box also has sides, rising or falling from both ends
                    func side(_ x: Double) -> Bool { let y = (s.full.isEmpty ? s.pts : s.full).filter { abs(Double($0.x) - x) < h * 0.7 }.map { Double($0.y) }; return up ? (y.max() ?? m) > m + pitch * 1.4 : (y.min() ?? m) < m - pitch * 1.4 }
                    if up || down, side(Double(r[0]) * bin), side(Double(r.last!) * bin) { continue } }
                out[l, default: []].append((Double(r[0]) * bin, Double(r.last! + 1) * bin)); for c in r { for (k, j, _) in cols[c]! { used[k].insert(j) } } } }
        var rest: [Stroke] = []
        for (k, s) in all.enumerated() { guard !used[k].isEmpty else { rest.append(s); continue }; var t = s; t.pts = s.pts.indices.filter { !used[k].contains($0) }.map { s.pts[$0] }
            if loop[k] != nil { rest.append(s) } else if Double(t.pts.filter { p in !out.keys.contains { abs(Double(p.y) - feet[$0] + h * 0.3) < h * 0.75 && p.x > lines[$0].minX - h && p.x < lines[$0].maxX + h } }.count) > Double(s.pts.count) * 0.15, max(t.box.width, t.box.height) > h * 0.6 { t.full = []; rest.append(t) } }
        return (out, rest) }

    /// Five to eight points reaching out evenly from a middle: a star or an asterisk, however roughly it's drawn.
    func starry(_ g: [Stroke], strict: Bool = false) -> Bool {
        let b = g.reduce(CGRect.null) { $0.union($1.box) }, l = Double(max(b.width, b.height)), s = Double(min(b.width, b.height)); guard l > h * 0.7, l < h * 5.5, l < s * 1.75 else { return false }
        let patch = g[0].patch || strict; if patch, l > s * 1.4 || l < h { return false }
        let q = g.flatMap { $0.patch ? ($0.full.isEmpty ? $0.pts : $0.full) : dense($0) }; guard q.count > 12 else { return false }
        let cx = q.reduce(0) { $0 + Double($1.x) } / Double(q.count), cy = q.reduce(0) { $0 + Double($1.y) } / Double(q.count), n = 40; var r = [Double](repeating: 0, count: n)
        for p in q { let dx = Double(p.x) - cx, dy = Double(p.y) - cy, a = atan2(dy, dx) / (2 * .pi); let k = min(n - 1, Int((a < 0 ? a + 1 : a) * Double(n))); r[k] = max(r[k], hypot(dx, dy)) }
        let top = r.max()!; guard top > 0 else { return false }
        var held = 0; for cut in [0.5, 0.56, 0.62, 0.68, 0.74] { let on = r.map { $0 > top * cut }; guard let gap = on.firstIndex(of: false) else { continue }; var arms: [Double] = [], from = -1
            for k in 1...n { let i = (gap + k) % n; if on[i], from < 0 { from = k }; if !on[i], from >= 0 { arms.append(Double(from + k - 1) / 2); from = -1 } }
            guard (5...(g[0].patch ? 6 : 8)).contains(arms.count) else { continue }; let gaps = arms.indices.map { ($0 + 1 < arms.count ? arms[$0 + 1] : arms[0] + Double(n)) - arms[$0] }
            if gaps.max()! <= Double(n) * (patch ? 0.27 : 0.31), gaps.min()! >= Double(n) * (g[0].patch ? 0.12 : patch ? 0.1 : 0.07) { held += 1; if held == (patch ? 2 : 1) { return true } } }
        return false }
    /// Straight strokes that cross in the middle. A single stroke has to cross itself, which letters hardly do.
    private func crossings(_ g: [Stroke]) -> Int {
        var seg: [(CGPoint, CGPoint)] = []; let l = Double(g.reduce(CGRect.null) { $0.union($1.box) }.width + g.reduce(CGRect.null) { $0.union($1.box) }.height) / 2
        func thin(_ p: ArraySlice<CGPoint>) { guard p.count > 1, let a = p.first, let z = p.last else { return }; var far = (0.0, p.startIndex); for i in p.indices { let d = Self.distance(p[i], [a, z]); if d > far.0 { far = (d, i) } }
            if far.0 > l * 0.16, far.1 > p.startIndex, far.1 < p.endIndex - 1 { thin(p[p.startIndex...far.1]); thin(p[far.1...]) } else if hypot(a.x - z.x, a.y - z.y) > l * 0.42 { seg.append((a, z)) } }
        for s in g { thin(s.pts[...]) }; guard seg.count < 60 else { return 99 }
        func side(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> Double { Double((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) }
        var n = 0; for i in seg.indices { for j in 0..<i { let (a, b) = seg[i], (c, d) = seg[j]; if side(a, b, c) * side(a, b, d) < 0, side(c, d, a) * side(c, d, b) < 0 { n += 1 } } }; return n }

    private func dash(_ s: Stroke) -> Bool { let b = s.box, l = Double(max(b.width, b.height)); guard l < h * 2.6 else { return false }
        if s.patch { return Double(min(b.width, b.height)) < h * 0.3 && s.full.isEmpty || Double(min(b.width, b.height)) < h * 0.2 }
        let a = s.pts[0], z = s.pts.last!; return b.width > b.height && s.length < 1.12 * hypot(a.x - z.x, a.y - z.y) }
    /// A long stroke that turns sharply back near one end.
    private func arrow(_ s: Stroke) -> Bool {
        guard !s.patch, s.length > h * 3 else { return false }; let q = dense(s), n = q.count, k = max(2, Int(h * 0.35 / 1.5)); guard n > k * 6 else { return false }
        return (k..<(n - k)).contains { i in guard i < n / 4 || i > n * 3 / 4 else { return false }; let a = (Double(q[i].x - q[i - k].x), Double(q[i].y - q[i - k].y)), b = (Double(q[i + k].x - q[i].x), Double(q[i + k].y - q[i].y)), l = hypot(a.0, a.1) * hypot(b.0, b.1); return l > 0 && (a.0 * b.0 + a.1 * b.1) / l < -0.5 } }

    /// An asterisk: every stroke passes through the middle.
    private func spokes(_ g: [Stroke]) -> Bool { let b = g.reduce(CGRect.null) { $0.union($1.box) }, l = Double(max(b.width, b.height)), long = g.filter { Double(max($0.box.width, $0.box.height)) > l * 0.4 }
        return long.count >= 3 && crossings(long) >= 3 && long.allSatisfy { Self.distance(CGPoint(x: b.midX, y: b.midY), $0.pts) < l * 0.2 && $0.length < 1.5 * Double(hypot($0.pts.last!.x - $0.pts[0].x, $0.pts.last!.y - $0.pts[0].y)) } }

    /// A star drawn over a ring disappears into it. What sticks out from the ring's own line, in one lump, is something else.
    func lump(_ s: Stroke) -> [CGPoint] {
        let q = s.full.isEmpty ? s.pts : s.full, b = q.reduce(CGRect.null) { $0.union(CGRect(x: $1.x, y: $1.y, width: 0.01, height: 0.01)) }; guard s.patch, b.height < h * 6, q.count > 60 else { return [] }
        let a = Double(b.width) / 2, c = Double(b.height) / 2, n = 48; var bins = [[Double]](repeating: [], count: n)
        func polar(_ p: CGPoint) -> (Int, Double) { let x = Double(p.x - b.midX) / a, y = Double(p.y - b.midY) / c, t = atan2(y, x) / (2 * .pi); return (min(n - 1, Int((t < 0 ? t + 1 : t) * Double(n))), hypot(x, y)) }
        for p in q { let (k, r) = polar(p); bins[k].append(r) }
        let mid = bins.map { $0.isEmpty ? 1 : $0.sorted()[$0.count / 2] }, line = mid.indices.map { i in (-4...4).map { mid[(i + $0 + n) % n] }.sorted()[4] }
        let off = q.filter { p in let (k, r) = polar(p); return abs(r - line[k]) * hypot(Double(p.x - b.midX), Double(p.y - b.midY)) / max(r, 0.1) > h * 0.22 }
        // the biggest connected part of it
        let cell = h * 0.3; var at: [Int: [CGPoint]] = [:]; for p in off { at[Int(Double(p.x) / cell) * 10000 + Int(Double(p.y) / cell), default: []].append(p) }
        var left = Set(at.keys), best: [CGPoint] = []; while let f = left.popFirst() { var stack = [f], got: [CGPoint] = []; while let k = stack.popLast() { got += at[k]!; for d in [1, -1, 10000, -10000, 10001, 9999, -9999, -10001] where left.remove(k + d) != nil { stack.append(k + d) } }; if got.count > best.count { best = got } }
        let r = best.reduce(CGRect.null) { $0.union(CGRect(x: $1.x, y: $1.y, width: 0.01, height: 0.01)) }
        return best.count > 25 && Double(min(r.width, r.height)) > h * 0.6 && Double(max(r.width, r.height)) < h * 3.5 && r.width < r.height * 2.5 && r.height < r.width * 2.5 ? best : [] }

    struct Result { var marks: [Mark] = [], groups: [(Mark, [Stroke])] = [], stray = 0, look: String? = nil }

    func read(_ all: [Stroke], lit lit0: [Int: String] = [:]) -> Result {
        var R = Result(), lit = lit0, under: [Int: [(Double, Double)]] = [:], hand: [Stroke] = [], sides: [Stroke] = [], loops: [(Stroke, [Int])] = [], direct = Set<Int>(), filled: [Int: String] = [:]
        let (spans, all) = pooled(all); under = spans
        for s in all {
            if s.patch { let e = round(s); if e.isEmpty { hand.append(s) } else { loops.append((s, e)) }; continue }
            if Self.isHighlighter(s, h) { let on = covered(s); if on.isEmpty, s.length > h * 3 { R.look = "highlighter that isn't over any words" }; for i in on { lit[i] = Self.color(s.color) }
                // One unbroken sweep over several lines means everything between its ends.
                direct.formUnion(on); if let a = on.first, let z = on.last, words[a].line != words[z].line, on.count * 3 > z - a { for i in a...z where s.box.insetBy(dx: -2, dy: -2).contains(CGPoint(x: words[i].box.midX, y: words[i].box.midY)) { filled[i] = Self.color(s.color) } }; continue }
            // A stroke that comes back over itself may be a flat loop round a few words.
            if s.length > Double(s.box.width) * 1.9 { let e = enclosed(s); if !e.isEmpty { loops.append((s, e)); continue } }
            if let u = underlines(s) { for x in u { under[x.line, default: []].append((x.from, x.to)) }; continue }
            let e = round(s); if !e.isEmpty { loops.append((s, e)); continue }
            hand.append(s) }
        for (i, c) in filled where !direct.contains(i) { lit[i] = c }
        for (s, _) in loops { let q = lump(s); if !q.isEmpty { var t = s; t.pts = q; t.full = []; if starry([t]) { hand.append(t) } else if q.count * 5 > s.pts.count { R.look = "ink tangled with a ring or box, so a small mark may be missing" } } }
        // A ring round handwriting belongs with the handwriting.
        loops.removeAll { l in guard l.0.box.height < h * 3, hand.contains(where: { l.0.box.contains($0.box) && $0.length > h }) else { return false }; hand.append(l.0); return true }
        // Join strokes into notes: near each other on the page, or drawn one after another close by.
        var id = Array(hand.indices); func root(_ i: Int) -> Int { var i = i; while id[i] != i { id[i] = id[id[i]]; i = id[i] }; return i }
        let boxes = hand.map(\.box), thin = hand.map { s -> [CGPoint] in stride(from: 0, to: s.pts.count, by: max(1, s.pts.count / 40)).map { s.pts[$0] } + [s.pts.last!] }
        let reach = max(h * 1.05, 9), ink = hand.map { Self.color($0.color) }
        // Stars and asterisks are marks of their own, even right beside a note.
        var stars = Set<Int>(), piece = Array(hand.indices); do { var near = Array(hand.indices); func top(_ i: Int) -> Int { var i = i; while near[i] != i { i = near[i] }; return i }
            for i in hand.indices where !hand[i].patch { for j in 0..<i where !hand[j].patch && top(i) != top(j) && boxes[i].insetBy(dx: -max(1, hand[i].width), dy: -max(1, hand[i].width)).intersects(boxes[j]) && ink[i] == ink[j] {
                let touch = max(1, h * 0.1, (hand[i].width + hand[j].width) / 2)   // a brush pen is saved in many short thick pieces
                if thin[i].contains(where: { Self.distance($0, hand[j].pts) < touch }) || thin[j].contains(where: { Self.distance($0, hand[i].pts) < touch }) { near[top(i)] = top(j) } } }
            for k in Dictionary(grouping: hand.indices, by: top).values where k.count <= 60 { let g = k.map { hand[$0] }, b = g.reduce(CGRect.null) { $0.union($1.box) }, l = Double(max(b.width, b.height)); if !g[0].patch && k.count <= 14 && l > h * 0.9 && l < h * 5 && l < Double(min(b.width, b.height)) * 1.7 && crossings(g) >= 8 || starry(g), g[0].patch || crossings(g) >= 8 || g.contains(where: { crossings([$0]) >= 4 }) || g.count > 1 && (spokes(g) || crossings(g) >= 4 && starry(g, strict: true)) { stars.formUnion(k); for i in k { id[i] = k[0] } } }
            for i in hand.indices { piece[i] = top(i) } }
        for i in hand.indices { for j in 0..<i where root(i) != root(j) && !stars.contains(i) && !stars.contains(j) && !apart(ink[i], ink[j]) {
            let limit = !hand[i].patch && hand[i].order - hand[j].order <= 2 ? reach * 2.2 : reach
            let long = !hand[i].patch && max(boxes[i].width, boxes[i].height, boxes[j].width, boxes[j].height) > h * 14   // arrows and long lines mustn't glue notes together
            let far = long ? h * 0.3 : max(limit, min(h * 3, 0.55 * min(max(boxes[i].width, boxes[i].height), max(boxes[j].width, boxes[j].height)))); guard boxes[i].insetBy(dx: -far, dy: -far).intersects(boxes[j]) else { continue }
            var ok = false; out: for a in thin[i] { for b in thin[j] where hypot(a.x - b.x, a.y - b.y) < far { ok = true; break out } }
            if ok { id[root(i)] = root(j) } } }
        let sets = Array(Dictionary(grouping: hand.indices, by: root).values), locked = sets.map { stars.contains($0[0]) }; var groups = sets.map { $0.map { hand[$0] } }
        // Words of one note can stand well apart: judge the gap by the size of the writing. Stars stay on their own.
        let whole = Dictionary(grouping: hand.indices, by: { piece[$0] }).mapValues { k in k.reduce(CGRect.null) { $0.union(boxes[$1]) } }, at = Dictionary(hand.indices.map { (hand[$0].order, piece[$0]) }, uniquingKeysWith: { a, _ in a })
        func size(_ g: [Stroke]) -> Double { let b = g.reduce(CGRect.null) { $0.union($1.box) }, d = Set(g.compactMap { at[$0.order] }).map { Double(max(whole[$0]!.width, whole[$0]!.height)) }.sorted(); return min(d[d.count / 2], Double(min(b.width, b.height))) }
        func star(_ g: [Stroke]) -> Bool { let b = g.reduce(CGRect.null) { $0.union($1.box) }, l = Double(max(b.width, b.height)), s = Double(min(b.width, b.height)); return l < h * 5 && l < s * 1.7 && l > h * 0.7 && (g.count == 1 || !g[0].patch && g.count <= 6 && g.reduce(0) { $0 + $1.length } > l * 3.2 && g.allSatisfy { Double(max($0.box.width, $0.box.height)) > l * 0.45 }) }
        var info = groups.indices.map { k in let g = groups[k]; return (g, g.reduce(CGRect.null) { $0.union($1.box) }, size(g), locked[k] || star(g)) }, again = true
        while again { again = false; search: for i in info.indices { for j in 0..<i where !info[i].3 && !info[j].3 { if apart(Self.color(info[i].0[0].color), Self.color(info[j].0[0].color)) { continue }; let a = info[i].1, b = info[j].1, dx = Double(max(0, max(a.minX, b.minX) - min(a.maxX, b.maxX))), dy = Double(max(0, max(a.minY, b.minY) - min(a.maxY, b.maxY)))
            // A long arrow mustn't glue notes together, but a ring drawn round a note goes with it.
            let far = [info[i], info[j]].contains { $0.0.contains { !$0.patch && max($0.box.width, $0.box.height) > h * 14 } } ? 0.8 : 1.6
            let ringed = !info[i].0[0].patch && (info[i].0.count <= 3 && a.contains(b) || info[j].0.count <= 3 && b.contains(a)) && max(a.width, a.height, b.width, b.height) < h * 14
            guard ringed || hypot(dx, dy) < min(h * 4, max(h * far, 1.5 * min(info[i].2, info[j].2))), min(info[i].2, info[j].2) > h * 0.45, !words.contains(where: { let m = CGPoint(x: $0.box.midX, y: $0.box.midY); return Self.between(a, b).contains(m) && !a.contains(m) && !b.contains(m) }) else { continue }
            let g = info[i].0 + info[j].0; info[j] = (g, a.union(b), max(info[i].2, info[j].2), false); info.remove(at: i); again = true; break search } } }
        groups = info.map(\.0)
        groups.sort { $0[0].box.maxY > $1[0].box.maxY }
        let block = lines.reduce(CGRect.null) { $0.union($1) }
        for g in groups {
            let b = g.reduce(CGRect.null) { $0.union($1.box) }, len = g.reduce(0) { $0 + $1.length }
            if len < h * 0.6 && !g[0].patch || g[0].patch && b.width < h * 0.45 && b.height < h * 0.45 { R.stray += 1; continue }
            // A short straight dash, or a sliver of a printed line, says nothing
            if g.count == 1, dash(g[0]) { R.stray += 1; continue }
            // Printed letters that slipped past the comparison
            if g[0].patch, b.height < h * 1.4, words.contains(where: { $0.box.insetBy(dx: -h * 0.3, dy: -h * 0.15).contains(b) }) { R.stray += 1; continue }
            // One tall thin stroke beside the text is a line or bracket next to a passage.
            if g.count <= 2, !g.contains(where: arrow), b.height > h * 1.7, b.width < b.height * 0.36, b.maxX < block.minX + h * 0.8 || b.minX > block.maxX - h * 0.8 || !words.contains(where: { $0.box.insetBy(dx: 1, dy: 2).intersects(b) }) { let on = lines.indices.filter { lines[$0].midY > b.minY - 1 && lines[$0].midY < b.maxY + 1 && abs(lines[$0].midX - b.midX) < lines[$0].width * 0.5 + h * 6 }
                if on.count >= 2 { sides.append(contentsOf: g); var m = Mark(kind: .side); m.text = text(words.indices.filter { on.contains(words[$0].line) }); m.top = b.maxY; m.spot = b; R.marks.append(m); continue } }
            var m = Mark(kind: b.width < h * 3.2 && b.height < h * 3.2 && g.count <= 7 ? .symbol : .note); m.top = b.maxY; m.color = Self.color(g[0].color); if m.color == "black" { m.color = nil }
            R.groups.append((m, g)) }
        for (c, i) in passages(lit) { var m = Mark(kind: .highlight); m.color = c; m.text = text(i); m.top = words[i[0]].box.maxY; m.spot = area(i); R.marks.append(m) }
        var u: [Int: String] = [:]
        for (l, spans) in under { for i in words.indices where words[i].line == l { let b = words[i].box; var hit = 0; let n = max(6, Int(b.width / 2)); for k in 0..<n { let x = Double(b.minX) + Double(b.width) * (Double(k) + 0.5) / Double(n); if spans.contains(where: { $0.0 - 1 <= x && x <= $0.1 + 1 }) { hit += 1 } }; if Double(hit) >= Double(n) * 0.5 { u[i] = "u" } } }
        for (_, i) in passages(u) { var m = Mark(kind: .underline); m.text = text(i); m.top = words[i[0]].box.maxY; m.spot = area(i); if m.text.count > 1 { R.marks.append(m) } }
        for (s, i) in loops { var m = Mark(kind: .circle); m.text = passages(Dictionary(uniqueKeysWithValues: i.map { ($0, "o") })).map { text($0.1) }.joined(separator: " … "); m.top = s.box.maxY; m.spot = s.box; R.marks.append(m) }
        for k in R.groups.indices { R.groups[k].0.spot = R.groups[k].1.reduce(CGRect.null) { $0.union($1.box) }; R.groups[k].0.beside = beside(R.groups[k].1.reduce(CGRect.null) { $0.union($1.box) }) }
        return R }

    /// The gap between two boxes.
    static func between(_ a: CGRect, _ b: CGRect) -> CGRect {
        func gap(_ p: (CGFloat, CGFloat), _ q: (CGFloat, CGFloat)) -> (CGFloat, CGFloat) { let lo = max(p.0, q.0), hi = min(p.1, q.1); return (min(lo, hi), max(lo, hi)) }
        let x = gap((a.minX, a.maxX), (b.minX, b.maxX)), y = gap((a.minY, a.maxY), (b.minY, b.maxY)); return CGRect(x: x.0, y: y.0, width: x.1 - x.0, height: y.1 - y.0) }
    /// Two pens of clearly different colours: two notes.
    func apart(_ a: String, _ b: String) -> Bool { let plain: Set = ["black", "grey"]; return a != b && !(plain.contains(a) && plain.contains(b)) && !(["red", "orange", "pink"].contains(a) && ["red", "orange", "pink"].contains(b)) && !(["blue", "purple"].contains(a) && ["blue", "purple"].contains(b)) && !(["yellow", "green"].contains(a) && ["yellow", "green"].contains(b)) }

    /// The line of print a note sits next to, or nearest to.
    func beside(_ b: CGRect) -> String {
        guard !lines.isEmpty else { return "" }
        let level = lines.indices.filter { lines[$0].midY < b.maxY && lines[$0].midY > b.minY }
        let pick = level.isEmpty ? [lines.indices.min { abs(lines[$0].midY - b.midY) < abs(lines[$1].midY - b.midY) }!] : Array(level.sorted { lines[$0].midY > lines[$1].midY }.prefix(3))
        let w = words.indices.filter { pick.contains(words[$0].line) }; let t = text(w).split(separator: " "); return t.prefix(22).joined(separator: " ") + (t.count > 22 || level.count > 3 ? " …" : "") }
}
