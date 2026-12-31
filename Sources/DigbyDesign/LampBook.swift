import SwiftUI

/// The app's motif: an open book drawn in fine lines, a few of them highlighted, lit by a lamp from below.
public struct LampBook: View {
    var lift: Double     // 0…1: how strongly the lamp glows (it rises when files are dragged over)
    var center: UnitPoint, width: Double     // where the book's foot sits, and how wide the open book is
    public init(lift: Double = 0, center: UnitPoint = UnitPoint(x: 0.5, y: 0.8), width: Double = 400) { self.lift = lift; self.center = center; self.width = width }
    public var body: some View {
        Canvas { g, size in
            let w = min(size.width * 0.9, width), h = w * 0.34, cx = size.width * center.x, base = size.height * center.y, fine = w < 200
            func side(_ s: Double) -> (Double, Double) -> CGPoint {       // u: 0 at the spine to 1 at the edge; v: 0 at the bottom to 1 at the top
                { u, v in let bow = sin(u * .pi * 0.92) * h * 0.20; return CGPoint(x: cx + s * (4 + u * w / 2 * (0.94 + 0.06 * (1 - v))), y: base - v * h - bow + u * h * 0.10) } }
            let glow = Path(ellipseIn: CGRect(x: cx - w * 0.72, y: base - h * 1.5, width: w * 1.44, height: h * 2.3))
            g.drawLayer { l in l.addFilter(.blur(radius: w * 0.11)); l.fill(glow, with: .color(Brand.lampFixed.opacity(0.30 + 0.22 * lift))) }
            for s in [-1.0, 1.0] { let p = side(s)
                var page = Path(); page.move(to: p(0, 0)); for i in 0...24 { page.addLine(to: p(Double(i) / 24, 0)) }; for i in (0...24).reversed() { page.addLine(to: p(Double(i) / 24, 1)) }; page.closeSubpath()
                g.fill(page, with: .linearGradient(Gradient(colors: [Brand.lampFixed.opacity(0.30 + 0.12 * lift), Brand.cream.opacity(0.07)]), startPoint: CGPoint(x: cx, y: base), endPoint: CGPoint(x: cx, y: base - h * 1.3)))
                g.stroke(page, with: .color(Brand.cream.opacity(0.55)), lineWidth: 1)
                for k in 1...2 { var under = Path(); for i in 0...24 { let q = p(Double(i) / 24, 0); let r = CGPoint(x: q.x, y: q.y + Double(k) * (fine ? 1.6 : 4)); i == 0 ? under.move(to: r) : under.addLine(to: r) }; g.stroke(under, with: .color(Brand.cream.opacity(0.30 / Double(k))), lineWidth: 1) }
                for row in 0..<7 { let v = 0.86 - Double(row) * 0.12, end = row == 6 ? 0.52 : 0.88; let marked = (s < 0 && (row == 1 || row == 2)) || (s > 0 && row == 4)
                    var line = Path(); for i in 0...20 { let q = p(0.10 + (end - 0.10) * Double(i) / 20, v); i == 0 ? line.move(to: q) : line.addLine(to: q) }
                    if marked { g.stroke(line, with: .color(Color(red: 0.98, green: 0.86, blue: 0.40).opacity(0.62)), style: StrokeStyle(lineWidth: fine ? 3.4 : 8, lineCap: .round)) }
                    g.stroke(line, with: .color(Brand.cream.opacity(marked ? 0.95 : 0.42)), style: StrokeStyle(lineWidth: fine ? 0.8 : 1.4, lineCap: .round)) } }
            var spine = Path(); spine.move(to: CGPoint(x: cx, y: base + (fine ? 2 : 6))); spine.addLine(to: CGPoint(x: cx, y: base - h * 0.98)); g.stroke(spine, with: .color(Brand.cream.opacity(0.4)), lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}
