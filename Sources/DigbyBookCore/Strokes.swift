import PDFKit

/// One line drawn by the reader: a pen or highlighter stroke, or a patch of ink found in a page picture.
struct Stroke {
    var pts: [CGPoint], width: Double, color: (Double, Double, Double), alpha: Double
    var patch = false            // found in a picture, so the points are in no particular order
    var order = 0, full: [CGPoint] = []   // full: the whole shape, including parts that lie over printing
    var box: CGRect { var r = CGRect.null; for p in pts { r = r.union(CGRect(x: p.x, y: p.y, width: 0.01, height: 0.01)) }; return r }
    var length: Double { patch ? Double(pts.count) : zip(pts, pts.dropFirst()).reduce(0) { $0 + hypot($1.0.x - $1.1.x, $1.0.y - $1.1.y) } }
}

/// Marks that an app saved as separate objects on the page. Their exact shape, colour and width are in the file.
enum Strokes {
    struct Found { var strokes: [Stroke] = [], quads: [(kind: String, color: (Double, Double, Double), boxes: [CGRect], note: String)] = [], comments: [(CGRect, String)] = [] }

    static func isMark(_ a: PDFAnnotation) -> Bool { ["Ink", "Stamp", "Highlight", "Underline", "StrikeOut", "Squiggly", "FreeText", "Text", "Line", "Circle", "Square", "Polygon", "PolyLine"].contains(a.type ?? "") }

    static func read(_ page: PDFPage) -> Found {
        var f = Found(); guard let pr = page.pageRef, let pd = pr.dictionary else { return f }
        let base = CGPDFContentStreamCreateWithPage(pr); defer { CGPDFContentStreamRelease(base) }
        var arr: CGPDFArrayRef?; guard CGPDFDictionaryGetArray(pd, "Annots", &arr), let arr else { return f }
        for i in 0..<CGPDFArrayGetCount(arr) {
            var dr: CGPDFDictionaryRef?; guard CGPDFArrayGetDictionary(arr, i, &dr), let a = dr else { continue }
            let kind = name(a, "Subtype") ?? "", rect = numbers(a, "Rect"), c = color(numbers(a, "C")); var ca: CGPDFReal = 1; CGPDFDictionaryGetNumber(a, "CA", &ca)
            var flags: CGPDFInteger = 0; CGPDFDictionaryGetInteger(a, "F", &flags); if flags & 2 != 0 { continue }   // hidden
            let note = string(a, "Contents")?.trimmed ?? "", r = rect.count == 4 ? CGRect(x: min(rect[0], rect[2]), y: min(rect[1], rect[3]), width: abs(rect[2] - rect[0]), height: abs(rect[3] - rect[1])) : .null
            switch kind {
            case "Highlight", "Underline", "StrikeOut", "Squiggly":
                let q = numbers(a, "QuadPoints"); var b: [CGRect] = []
                for k in stride(from: 0, to: q.count - 7, by: 8) { let xs = [q[k], q[k + 2], q[k + 4], q[k + 6]], ys = [q[k + 1], q[k + 3], q[k + 5], q[k + 7]]; b.append(CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)) }
                f.quads.append((kind, c, b.isEmpty ? [r] : b, note))
            case "FreeText", "Text": if !note.isEmpty { f.comments.append((r, note)) }
            case "Ink", "Stamp", "Line", "Circle", "Square", "Polygon", "PolyLine":
                var s = appearance(a, r, Double(ca), c, base)
                if s.isEmpty, kind == "Ink" { var bs: CGPDFDictionaryRef?, w: CGPDFReal = 1; if CGPDFDictionaryGetDictionary(a, "BS", &bs), let bs { CGPDFDictionaryGetNumber(bs, "W", &w) }
                    var il: CGPDFArrayRef?; if CGPDFDictionaryGetArray(a, "InkList", &il), let il { for k in 0..<CGPDFArrayGetCount(il) { var one: CGPDFArrayRef?; if CGPDFArrayGetArray(il, k, &one), let one { let v = numbers(one); s.append(Stroke(pts: stride(from: 0, to: v.count - 1, by: 2).map { CGPoint(x: v[$0], y: v[$0 + 1]) }, width: w, color: c, alpha: ca)) } } } }
                if !note.isEmpty, kind != "Stamp" { f.comments.append((r, note)) }
                for var x in s where !x.pts.isEmpty { x.order = f.strokes.count; f.strokes.append(x) }
            default: break }
        }
        return f
    }

    // MARK: Reading the drawing instructions of one mark

    private final class Pen { var m = [CGAffineTransform.identity], cur: [CGPoint] = [], subs: [[CGPoint]] = [], w = [1.0], col: [(Double, Double, Double)] = [(0, 0, 0)], fill: [(Double, Double, Double)] = [(0, 0, 0)], out: [Stroke] = [], alpha = 1.0
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y).applying(m.last!) }
        func paint(_ stroked: Bool) { if cur.count > 0 { subs.append(cur) }; cur = []; let k = m.last!, s = sqrt(abs(k.a * k.d - k.b * k.c)), w0 = w.last! * s, c = stroked ? col.last! : fill.last!
            for q in subs { // pens that react to pressure are saved as many tiny pieces: join them up again
                if stroked, var l = out.last, let e = l.pts.last, let b = q.first, hypot(e.x - b.x, e.y - b.y) < 0.05, l.color == c, l.width / max(w0, 0.01) < 4, w0 / max(l.width, 0.01) < 4 { l.pts += q.dropFirst(); l.width = max(l.width, w0); out[out.count - 1] = l }
                else { out.append(Stroke(pts: q, width: stroked ? w0 : 0.8, color: c, alpha: alpha)) } }
            subs = [] } }
    private static func pen(_ i: UnsafeMutableRawPointer?) -> Pen { Unmanaged<Pen>.fromOpaque(i!).takeUnretainedValue() }
    private static func pop(_ s: CGPDFScannerRef, _ n: Int) -> [Double]? { var v = [Double](repeating: 0, count: n); for k in (0..<n).reversed() { var x: CGPDFReal = 0; guard CGPDFScannerPopNumber(s, &x) else { return nil }; v[k] = x }; return v }
    private static func popAll(_ s: CGPDFScannerRef) -> [Double] { var v: [Double] = []; var x: CGPDFReal = 0; while v.count < 4, CGPDFScannerPopNumber(s, &x) { v.insert(x, at: 0) }; return v }

    private static let table: CGPDFOperatorTableRef = {
        let t = CGPDFOperatorTableCreate()!
        CGPDFOperatorTableSetCallback(t, "q") { _, i in let p = pen(i); p.m.append(p.m.last!); p.w.append(p.w.last!); p.col.append(p.col.last!); p.fill.append(p.fill.last!) }
        CGPDFOperatorTableSetCallback(t, "Q") { _, i in let p = pen(i); if p.m.count > 1 { p.m.removeLast(); p.w.removeLast(); p.col.removeLast(); p.fill.removeLast() } }
        CGPDFOperatorTableSetCallback(t, "cm") { s, i in if let v = pop(s, 6) { let p = pen(i); p.m[p.m.count - 1] = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]).concatenating(p.m.last!) } }
        CGPDFOperatorTableSetCallback(t, "w") { s, i in if let v = pop(s, 1) { let p = pen(i); p.w[p.w.count - 1] = v[0] } }
        for op in ["RG", "SC", "SCN", "G", "K"] { CGPDFOperatorTableSetCallback(t, op) { s, i in let p = pen(i); p.col[p.col.count - 1] = color(popAll(s)) } }
        for op in ["rg", "sc", "scn", "g", "k"] { CGPDFOperatorTableSetCallback(t, op) { s, i in let p = pen(i); p.fill[p.fill.count - 1] = color(popAll(s)) } }
        CGPDFOperatorTableSetCallback(t, "m") { s, i in if let v = pop(s, 2) { let p = pen(i); if p.cur.count > 0 { p.subs.append(p.cur) }; p.cur = [p.at(v[0], v[1])] } }
        CGPDFOperatorTableSetCallback(t, "l") { s, i in if let v = pop(s, 2) { let p = pen(i); p.cur.append(p.at(v[0], v[1])) } }
        CGPDFOperatorTableSetCallback(t, "c") { s, i in if let v = pop(s, 6) { let p = pen(i); curve(p, p.at(v[0], v[1]), p.at(v[2], v[3]), p.at(v[4], v[5])) } }
        CGPDFOperatorTableSetCallback(t, "v") { s, i in if let v = pop(s, 4) { let p = pen(i); curve(p, p.cur.last ?? p.at(v[0], v[1]), p.at(v[0], v[1]), p.at(v[2], v[3])) } }
        CGPDFOperatorTableSetCallback(t, "y") { s, i in if let v = pop(s, 4) { let p = pen(i); curve(p, p.at(v[0], v[1]), p.at(v[2], v[3]), p.at(v[2], v[3])) } }
        CGPDFOperatorTableSetCallback(t, "h") { _, i in let p = pen(i); if let f = p.cur.first { p.cur.append(f) } }
        CGPDFOperatorTableSetCallback(t, "re") { s, i in if let v = pop(s, 4) { let p = pen(i); if p.cur.count > 0 { p.subs.append(p.cur) }; p.cur = []; p.subs.append([p.at(v[0], v[1]), p.at(v[0] + v[2], v[1]), p.at(v[0] + v[2], v[1] + v[3]), p.at(v[0], v[1] + v[3]), p.at(v[0], v[1])]) } }
        for op in ["S", "s", "B", "B*", "b", "b*"] { CGPDFOperatorTableSetCallback(t, op) { _, i in pen(i).paint(true) } }
        for op in ["f", "F", "f*"] { CGPDFOperatorTableSetCallback(t, op) { _, i in pen(i).paint(false) } }
        CGPDFOperatorTableSetCallback(t, "n") { _, i in let p = pen(i); p.cur = []; p.subs = [] }
        CGPDFOperatorTableSetCallback(t, "Do") { s, i in   // a form inside the form, as some apps save it
            let p = pen(i); var n: UnsafePointer<CChar>?; guard CGPDFScannerPopName(s, &n), let n, p.m.count < 8, let o = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(s), "XObject", n) else { return }
            var st: CGPDFStreamRef?; guard CGPDFObjectGetValue(o, .stream, &st), let st, let d = CGPDFStreamGetDictionary(st), name(d, "Subtype") == "Form" else { return }
            let mx = numbers(d, "Matrix"); p.m.append((mx.count == 6 ? CGAffineTransform(a: mx[0], b: mx[1], c: mx[2], d: mx[3], tx: mx[4], ty: mx[5]) : .identity).concatenating(p.m.last!)); p.w.append(p.w.last!); p.col.append(p.col.last!); p.fill.append(p.fill.last!)
            var res: CGPDFDictionaryRef?; CGPDFDictionaryGetDictionary(d, "Resources", &res); let depth = p.m.count
            let cs = CGPDFContentStreamCreateWithStream(st, res ?? d, CGPDFScannerGetContentStream(s)), k = CGPDFScannerCreate(cs, table, i); CGPDFScannerScan(k); CGPDFScannerRelease(k); CGPDFContentStreamRelease(cs)
            while p.m.count >= depth { p.m.removeLast(); p.w.removeLast(); p.col.removeLast(); p.fill.removeLast() } }
        return t }()
    private static func curve(_ p: Pen, _ a: CGPoint, _ b: CGPoint, _ c: CGPoint) { let s = p.cur.last ?? a; for k in 1...6 { let t = Double(k) / 6, u = 1 - t; p.cur.append(CGPoint(x: u * u * u * s.x + 3 * u * u * t * a.x + 3 * u * t * t * b.x + t * t * t * c.x, y: u * u * u * s.y + 3 * u * u * t * a.y + 3 * u * t * t * b.y + t * t * t * c.y)) } }

    private static func appearance(_ a: CGPDFDictionaryRef, _ rect: CGRect, _ alpha: Double, _ c: (Double, Double, Double), _ base: CGPDFContentStreamRef) -> [Stroke] {
        var ap: CGPDFDictionaryRef?, st: CGPDFStreamRef?; guard CGPDFDictionaryGetDictionary(a, "AP", &ap), let ap, CGPDFDictionaryGetStream(ap, "N", &st), let st, let d = CGPDFStreamGetDictionary(st) else { return [] }
        let p = Pen(); p.alpha = alpha; p.col = [c]
        // Opacity may be stored with the drawing rather than the mark.
        var res: CGPDFDictionaryRef?, gs: CGPDFDictionaryRef?; CGPDFDictionaryGetDictionary(d, "Resources", &res)
        if let res, CGPDFDictionaryGetDictionary(res, "ExtGState", &gs), let gs { CGPDFDictionaryApplyBlock(gs, { _, o, i in var g: CGPDFDictionaryRef?, x: CGPDFReal = 1; if CGPDFObjectGetValue(o, .dictionary, &g), let g { if CGPDFDictionaryGetNumber(g, "CA", &x) { pen(i).alpha = min(pen(i).alpha, x) }; if name(g, "BM") == "Multiply" { pen(i).alpha = min(pen(i).alpha, 0.5) } }; return true }, Unmanaged.passUnretained(p).toOpaque()) }
        // The drawing's own box is fitted onto the mark's place on the page.
        let bb = numbers(d, "BBox"), mx = numbers(d, "Matrix"); var m = mx.count == 6 ? CGAffineTransform(a: mx[0], b: mx[1], c: mx[2], d: mx[3], tx: mx[4], ty: mx[5]) : .identity
        if bb.count == 4, !rect.isNull { let t = CGRect(x: min(bb[0], bb[2]), y: min(bb[1], bb[3]), width: abs(bb[2] - bb[0]), height: abs(bb[3] - bb[1])).applying(m)
            if t.width > 0.01, t.height > 0.01 { let sx = rect.width / t.width, sy = rect.height / t.height; m = m.concatenating(CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: rect.minX - t.minX * sx, ty: rect.minY - t.minY * sy)) } }
        p.m = [m]
        let cs = CGPDFContentStreamCreateWithStream(st, res ?? d, base), k = CGPDFScannerCreate(cs, table, Unmanaged.passUnretained(p).toOpaque()); CGPDFScannerScan(k); CGPDFScannerRelease(k); CGPDFContentStreamRelease(cs)
        return p.out
    }
    private static func color(_ v: [Double]) -> (Double, Double, Double) { switch v.count { case 1: return (v[0], v[0], v[0]); case 3: return (v[0], v[1], v[2]); case 4: return ((1 - v[0]) * (1 - v[3]), (1 - v[1]) * (1 - v[3]), (1 - v[2]) * (1 - v[3])); default: return (0, 0, 0) } }
    private static func name(_ d: CGPDFDictionaryRef, _ k: String) -> String? { var n: UnsafePointer<CChar>?; return CGPDFDictionaryGetName(d, k, &n) ? n.map { String(cString: $0) } : nil }
    private static func string(_ d: CGPDFDictionaryRef, _ k: String) -> String? { var s: CGPDFStringRef?; return CGPDFDictionaryGetString(d, k, &s) ? s.flatMap { CGPDFStringCopyTextString($0) as String? } : nil }
    private static func numbers(_ d: CGPDFDictionaryRef, _ k: String) -> [Double] { var a: CGPDFArrayRef?; return CGPDFDictionaryGetArray(d, k, &a) ? a.map(numbers) ?? [] : [] }
    private static func numbers(_ a: CGPDFArrayRef) -> [Double] { (0..<CGPDFArrayGetCount(a)).compactMap { var x: CGPDFReal = 0; return CGPDFArrayGetNumber(a, $0, &x) ? x : nil } }
}
