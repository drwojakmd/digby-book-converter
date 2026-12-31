import Foundation
import PDFKit
@testable import DigbyBookCore

/// Marks drawn on a made-up page of six lines: which strokes become one picture, and which stay apart.
func handwritingTests() {
    var w: [Word] = []; let say = "alpha bravo carol delta early foxes giant hotel india joker".split(separator: " ").map(String.init)
    for l in 0..<6 { for (k, t) in say.enumerated() { w.append(Word(text: t, box: CGRect(x: 100 + k * 32, y: 700 - l * 15, width: 28, height: 11))) } }
    let page = PageMarks(w); var n = 0
    func pen(_ p: [(Double, Double)], _ c: (Double, Double, Double) = (0, 0, 0), width: Double = 1, alpha: Double = 1) -> Stroke { var s = Stroke(pts: p.map { CGPoint(x: $0.0, y: $0.1) }, width: width, color: c, alpha: alpha); s.order = n; n += 1; return s }
    func star(_ x: Double, _ y: Double, _ r: Double) -> Stroke { pen((0...10).map { let a = Double($0) * 4 * .pi / 5 + .pi / 2; return (x + r * cos(a), y + r * sin(a)) }) }
    func note(_ x: Double, _ y: Double, _ c: (Double, Double, Double) = (0, 0, 0)) -> [Stroke] { (0..<6).map { k in pen([(0, 0), (2, 9), (4, 0), (6, 8), (7, 1)].map { (x + Double(k) * 11 + $0.0, y + $0.1) }, c) } }
    func kinds(_ s: [Stroke]) -> [String] { page.read(s).groups.map { $0.0.kind.rawValue }.sorted() }

    ok(kinds(note(120, 500)) == ["note"], "handwriting: one note is one picture")
    ok(kinds([star(108, 505, 9)] + note(122, 500)) == ["note", "symbol"], "handwriting: a star beside a note is its own symbol", "\(kinds([star(108, 505, 9)] + note(122, 500)))")
    ok(kinds(note(120, 500) + note(120, 486)) == ["note"], "handwriting: two rows of one note stay together")
    ok(kinds(note(120, 500) + note(120, 486, (0.9, 0.1, 0.1))) == ["note", "note"], "handwriting: two pen colours are two notes")
    let dash = page.read([pen([(120, 500), (134, 501)])]); ok(dash.groups.isEmpty && dash.stray == 1, "handwriting: a stray dash is counted, not saved")
    let arrow = page.read([pen([(60, 700), (62, 600), (58, 607)])]); ok(arrow.groups.count == 1 && arrow.marks.isEmpty, "handwriting: a long arrow isn't a line beside the text")
    ok(page.read([pen([(60, 710), (60, 640)])]).marks.map(\.kind) == [.side], "handwriting: a plain tall line still is")
    let glow = (1.0, 0.95, 0.2), spill = page.read([pen([(100, 708), (420, 708)], glow, width: 13, alpha: 0.4)]); ok(spill.marks.count == 1 && spill.marks[0].text == say.joined(separator: " "), "handwriting: highlighter covers its own line", "\(spill.marks.map(\.text))")
    ok(page.read([pen([(100, 400), (300, 400)], glow, width: 12, alpha: 0.4)]).look != nil, "handwriting: highlighter over no words asks the reader to look")
    var f = Array(w.prefix(3)); f.append(Word(text: "22", box: CGRect(x: 195, y: 705, width: 6, height: 6))); let foot = PageMarks(f)
    ok(foot.text(Array(f.indices)) == "alpha bravo carol", "handwriting: a raised footnote number is left out", foot.text(Array(f.indices)))
}
