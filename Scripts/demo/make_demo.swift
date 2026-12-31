// Makes the demo library's source files for screenshots: public-domain excerpts, and one PDF with invented marks on it.
// Usage: make_demo <output folder>. Then Scripts/demo/render.sh converts them with the real tool.
import AppKit
import CoreText

let out = URL(fileURLWithPath: CommandLine.arguments[1]); try! FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let walden: [(String, [String])] = [
    ("Where I Lived, and What I Lived For", [
        "I went to the woods because I wished to live deliberately, to front only the essential facts of life, and see if I could not learn what it had to teach, and not, when I came to die, discover that I had not lived. I did not wish to live what was not life, living is so dear; nor did I wish to practise resignation, unless it was quite necessary.",
        "I wanted to live deep and suck out all the marrow of life, to live so sturdily and Spartan-like as to put to rout all that was not life, to cut a broad swath and shave close, to drive life into a corner, and reduce it to its lowest terms.",
        "Still we live meanly, like ants. Our life is frittered away by detail. An honest man has hardly need to count more than his ten fingers, or in extreme cases he may add his ten toes, and lump the rest. Simplicity, simplicity, simplicity! I say, let your affairs be as two or three, and not a hundred or a thousand.",
        "Time is but the stream I go a-fishing in. I drink at it; but while I drink I see the sandy bottom and detect how shallow it is. Its thin current slides away, but eternity remains."]),
    ("Economy", [
        "The mass of men lead lives of quiet desperation. What is called resignation is confirmed desperation. From the desperate city you go into the desperate country, and have to console yourself with the bravery of minks and muskrats.",
        "Most of the luxuries, and many of the so-called comforts of life, are not only not indispensable, but positive hindrances to the elevation of mankind.",
        "The cost of a thing is the amount of what I will call life which is required to be exchanged for it, immediately or in the long run.",
        "Our inventions are wont to be pretty toys, which distract our attention from serious things. They are but improved means to an unimproved end."]),
    ("Conclusion", [
        "I learned this, at least, by my experiment: that if one advances confidently in the direction of his dreams, and endeavors to live the life which he has imagined, he will meet with a success unexpected in common hours.",
        "If you have built castles in the air, your work need not be lost; that is where they should be. Now put the foundations under them.",
        "However mean your life is, meet it and live it; do not shun it and call it hard names. It is not so bad as you are. It looks poorest when you are richest.",
        "Rather than love, than money, than fame, give me truth."])]
let page = CGRect(x: 0, y: 0, width: 432, height: 648), body = CGRect(x: 58, y: 70, width: 300, height: 500)
struct M { var words: String, kind: String, color: NSColor }
let yellow = NSColor(srgbRed: 1, green: 0.90, blue: 0.20, alpha: 1), red = NSColor(srgbRed: 1, green: 0.45, blue: 0.43, alpha: 1), green = NSColor(srgbRed: 0.55, green: 0.93, blue: 0.50, alpha: 1), pen = NSColor(srgbRed: 0.10, green: 0.16, blue: 0.38, alpha: 1)
let marks: [Int: [M]] = [0: [M(words: "I wished to live deliberately, to front only the essential facts of life", kind: "hl", color: yellow), M(words: "Our life is frittered away by detail.", kind: "hl", color: red), M(words: "Simplicity, simplicity, simplicity!", kind: "ul", color: pen), M(words: "Its thin current slides away, but eternity remains.", kind: "wave", color: pen)],
    1: [M(words: "The mass of men lead lives of quiet desperation.", kind: "hl", color: yellow), M(words: "The cost of a thing is the amount of what I will call life", kind: "hl", color: green), M(words: "improved means to an unimproved end", kind: "ring", color: pen)],
    2: [M(words: "if one advances confidently in the direction of his dreams", kind: "hl", color: yellow), M(words: "Now put the foundations under them.", kind: "ul", color: pen), M(words: "give me truth", kind: "hl", color: red)]]
let notes: [Int: [(String, CGPoint, Double)]] = [0: [("Open the essay with this", CGPoint(x: 96, y: 612), 0.02), ("so true!", CGPoint(x: 366, y: 330), 0.35)], 1: [("compare with\nEmerson on\nself-reliance", CGPoint(x: 120, y: 200), 0.03)], 2: [("Great last line for the piece", CGPoint(x: 90, y: 180), 0.02)]]

func write(_ name: String, _ marked: Bool) {
    var box = page; let c = CGContext(out.appendingPathComponent(name) as CFURL, mediaBox: &box, [kCGPDFContextTitle: "Walden", kCGPDFContextAuthor: "Henry David Thoreau"] as CFDictionary)!
    for (n, ch) in walden.enumerated() {
        c.beginPDFPage(nil); c.setFillColor(NSColor.white.cgColor); c.fill(page)
        let p = NSMutableParagraphStyle(); p.paragraphSpacing = 9; p.lineSpacing = 5.5; p.alignment = .left; let h = NSMutableParagraphStyle(); h.paragraphSpacing = 20; h.alignment = .left
        let t = NSMutableAttributedString(string: ch.0 + "\n", attributes: [.font: NSFont(name: "Baskerville-SemiBold", size: 21)!, .paragraphStyle: h]); t.append(NSAttributedString(string: ch.1.joined(separator: "\n"), attributes: [.font: NSFont(name: "Baskerville", size: 13)!, .paragraphStyle: p]))
        let f = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(t), CFRange(), CGPath(rect: body, transform: nil), nil), lines = CTFrameGetLines(f) as! [CTLine]; var o = [CGPoint](repeating: .zero, count: lines.count); CTFrameGetLineOrigins(f, CFRange(), &o)
        func spans(_ w: String) -> [CGRect] { let r = (t.string as NSString).range(of: w); precondition(r.location != NSNotFound, w)
            return lines.enumerated().compactMap { i, l in let lr = CTLineGetStringRange(l), a = max(r.location, lr.location), b = min(r.location + r.length, lr.location + lr.length); if a >= b { return nil }
                let x0 = CTLineGetOffsetForStringIndex(l, a, nil), x1 = CTLineGetOffsetForStringIndex(l, b, nil), tw = CTLineGetTrailingWhitespaceWidth(l), full = CTLineGetTypographicBounds(l, nil, nil, nil); return CGRect(x: body.minX + o[i].x + x0, y: body.minY + o[i].y - 3.4, width: min(x1, full - tw) - x0, height: 15) } }
        if marked { for m in marks[n]! where m.kind == "hl" { c.setFillColor(m.color.cgColor); for s in spans(m.words) { c.addPath(CGPath(roundedRect: s.insetBy(dx: -2, dy: -0.5), cornerWidth: 3, cornerHeight: 3, transform: nil)); c.fillPath() } } }
        CTFrameDraw(f, c); let foot = CTLineCreateWithAttributedString(NSAttributedString(string: "\(n * 38 + 47)", attributes: [.font: NSFont(name: "Baskerville", size: 11)!])); c.textPosition = CGPoint(x: 210, y: 36); CTLineDraw(foot, c)
        if marked {
            c.setLineCap(.round); c.setLineJoin(.round); for m in marks[n]! where m.kind != "hl" { c.setStrokeColor(m.color.cgColor); c.setLineWidth(1.1); let s = spans(m.words)
                if m.kind == "ring" { let r = s.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -7, dy: -3); if s.count == 1 { c.strokeEllipse(in: r) } else { for q in s { c.strokeEllipse(in: q.insetBy(dx: -6, dy: -2)) } } }
                else { for q in s { c.move(to: CGPoint(x: q.minX, y: q.minY + 0.4)); for x in stride(from: q.minX, through: q.maxX, by: 1.5) { c.addLine(to: CGPoint(x: x, y: q.minY + 0.4 + (m.kind == "wave" ? 1.2 * sin((x - q.minX) * 0.9) : 0.5 * sin((x - q.minX) * 0.05)))) }; c.strokePath() } } }
            for (w, at, turn) in notes[n]! { c.saveGState(); c.translateBy(x: at.x, y: at.y); c.rotate(by: turn); for (k, l) in w.split(separator: "\n").enumerated() { c.textPosition = CGPoint(x: 0, y: -Double(k) * 21); CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: String(l), attributes: [.font: NSFont(name: "BradleyHandITCTT-Bold", size: w.count < 10 ? 13 : 18)!, .foregroundColor: pen])), c) }; c.restoreGState() } }
        c.endPDFPage() }
    c.closePDF()
}
write("Walden.pdf", false); write("Walden (my copy).pdf", true)

let shelf: [(String, String, String)] = [
    ("Self-Reliance", "Ralph Waldo Emerson", "# Self-Reliance\n\nTo believe your own thought, to believe that what is true for you in your private heart is true for all men,—that is genius.\n\nA foolish consistency is the hobgoblin of little minds, adored by little statesmen and philosophers and divines. With consistency a great soul has simply nothing to do.\n\nTo be great is to be misunderstood.\n\n# Society\n\nSociety everywhere is in conspiracy against the manhood of every one of its members. Whoso would be a man must be a nonconformist.\n\nNothing is at last sacred but the integrity of your own mind.\n"),
    ("Frankenstein; or, The Modern Prometheus", "Mary Wollstonecraft Shelley", "# Chapter 5\n\nIt was on a dreary night of November that I beheld the accomplishment of my toils.\n\n# Chapter 20\n\nBeware; for I am fearless, and therefore powerful.\n"),
    ("Pride and Prejudice", "Jane Austen", "# Chapter 1\n\nIt is a truth universally acknowledged, that a single man in possession of a good fortune, must be in want of a wife.\n\n# Chapter 5\n\nI could easily forgive his pride, if he had not mortified mine.\n"),
    ("On the Origin of Species", "Charles Darwin", "# Recapitulation and Conclusion\n\nThere is grandeur in this view of life, with its several powers, having been originally breathed into a few forms or into one; and that, whilst this planet has gone cycling on according to the fixed law of gravity, from so simple a beginning endless forms most beautiful and most wonderful have been, and are being, evolved.\n"),
    ("A Tale of Two Cities", "Charles Dickens", "# The Period\n\nIt was the best of times, it was the worst of times, it was the age of wisdom, it was the age of foolishness.\n\n# The Footsteps Die Out For Ever\n\nIt is a far, far better thing that I do, than I have ever done.\n"),
    ("Moby-Dick; or, The Whale", "Herman Melville", "# Loomings\n\nCall me Ishmael. Some years ago—never mind how long precisely—having little or no money in my purse, and nothing particular to interest me on shore, I thought I would sail about a little and see the watery part of the world.\n"),
    ("Narrative of the Life of Frederick Douglass", "Frederick Douglass", "# Chapter 10\n\nYou have seen how a man was made a slave; you shall see how a slave was made a man.\n")]
for (t, a, b) in shelf { try! "---\ntitle: \(t)\nauthor: \(a)\n---\n\n\(b)".write(to: out.appendingPathComponent(t.replacingOccurrences(of: "; or,", with: " or") + ".md"), atomically: true, encoding: .utf8) }
try! """
# The Case for Less

We are busier than ever, and we have less to show for it. Thoreau saw it coming. “Our life is frittered away by detail,” he wrote from his cabin at Walden Pond.

His answer was radical for its time: “I went to the woods because I wished to live deliberately, to face only the essential facts of life.”

He was blunt about what our purchases really cost: “The cost of a thing is the amount of what I will call life which is required to be exchanged for it, immediately or in the long run.”

Emerson, his friend and neighbor, put it differently. “A consistency is the hobgoblin of little minds,” he warned, and most of us have been misquoting him since.

As someone surely once said, “the simple life is the only life worth living twice.”
""".write(to: out.appendingPathComponent("The Case for Less.md"), atomically: true, encoding: .utf8)
