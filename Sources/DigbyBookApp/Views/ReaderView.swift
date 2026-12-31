import SwiftUI
import DigbyDesign
import DigbyBookCore

/// A chapter file split into pieces the reader can draw.
struct Piece: Identifiable { enum Kind { case heading(Int), text, quote, item, image(URL), page(String, Bool), table, note, code }; let id: Int, kind: Kind, text: String, page: String?
    static func read(_ u: URL) -> [Piece] {
        guard var t = try? String(contentsOf: u, encoding: .utf8) else { return [] }
        if t.hasPrefix("---\n"), let e = t.range(of: "\n---\n") { t = String(t[e.upperBound...]) }
        var out: [Piece] = [], page: String?, code = false
        func add(_ k: Kind, _ s: String) { out.append(Piece(id: out.count, kind: k, text: s, page: page)) }
        for raw in t.components(separatedBy: "\n\n") { let b = raw.trimmingCharacters(in: .newlines); if b.isEmpty { continue }
            if code || b.hasPrefix("```") { add(.code, b.replacingOccurrences(of: "```", with: "")); if b.components(separatedBy: "```").count % 2 == 0 { code.toggle() }; continue }
            if let m = b.wholeMatch(of: /<!-- p\. ([^,>]+?)(, machine-read)? -->/) { page = String(m.1); add(.page(page!, m.2 != nil), ""); continue }
            if let m = b.wholeMatch(of: /(#{1,6}) (.*)/.dotMatchesNewlines()) { add(.heading(m.1.count), String(m.2)); continue }
            if let m = b.wholeMatch(of: /!\[(.*?)\]\((.*?)\)/.dotMatchesNewlines()) { add(.image(u.deletingLastPathComponent().appendingPathComponent(String(m.2).removingPercentEncoding ?? String(m.2))), String(m.1)); continue }
            let last = b.matches(of: /<!-- p\. ([^,>]+?)(?:,[^>]*)? -->/).last.map { String($0.1) }, s = b.replacing(/<!-- p\. ([^,>]+?)(?:,[^>]*)? -->/) { " ⟦\($0.1)⟧ " }
            if s == "---" { continue }
            if s.hasPrefix("> ") { add(.quote, s.replacing(/(?m)^> ?/, with: "")) } else if s.hasPrefix("|") { add(.table, s) } else if s.hasPrefix("[^") { add(.note, s.replacing(#/^\[\^([^\]]+)\]: /#) { "\($0.1). " }) }
            else if s.firstMatch(of: #/^ *(-|\d+\.) /#) != nil { for l in s.split(separator: "\n") { add(.item, String(l).replacing(#/^( *)- /#) { "\($0.1)• " }) } } else { add(.text, s) }
            if let last { page = last } }
        return out }
}
func inline(_ s: String) -> AttributedString {
    let t = s.replacing(/\[\^([^\]]+)\]/) { "⁽\($0.1)⁾" }
    var a = (try? AttributedString(markdown: t, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(t)
    while let r = a.range(of: "⟦"), let e = a[r.upperBound...].range(of: "⟧") { let p = String(a[r.upperBound..<e.lowerBound].characters); var x = AttributedString("p. \(p)"); x.font = TypeStyle.caption; x.foregroundColor = .secondary; a.replaceSubrange(r.lowerBound..<e.upperBound, with: x) }
    return a
}
func bare(_ s: String) -> String { String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) }

struct ReaderView: View {
    @Environment(AppModel.self) private var model
    let book: ShelfBook
    @State private var chapters: [(file: String, title: String, pages: String?)] = []
    @State private var file: String?
    @State private var pieces: [Piece] = []
    @State private var found: Int?
    @State private var page: String?
    @State private var beside = false
    var pdf: Bool { book.source.pathExtension.lowercased() == "pdf" && !book.pageLabels.isEmpty }
    var body: some View {
        HSplitView {
            List(chapters, id: \.file, selection: $file) { c in VStack(alignment: .leading, spacing: 1) { Text(c.title).lineLimit(2); if let p = c.pages { Text("\(p.contains("-") ? "pp." : "p.") \(p)").font(TypeStyle.caption).foregroundStyle(.secondary) } }.padding(.vertical, 2).tag(c.file) }.frame(minWidth: 170, idealWidth: 220, maxWidth: 260)
            VStack(spacing: 0) {
                if pdf { HStack { Spacer(); Toggle("Show the original page beside the text", isOn: $beside).toggleStyle(.checkbox).font(TypeStyle.caption) }.padding(.horizontal, 20).padding(.vertical, 8); Divider() }
                ScrollViewReader { sc in ScrollView {
                    LazyVStack(alignment: .leading, spacing: 13) { ForEach(pieces) { p in view(p).id(p.id).onAppear { if let g = p.page { page = g } } } }.padding(.horizontal, 34).padding(.vertical, 26).frame(maxWidth: 720).frame(maxWidth: .infinity)
                }.onChange(of: found) { _, f in if let f { sc.scrollTo(f, anchor: .center) } }.onChange(of: file) { if found == nil { sc.scrollTo(0, anchor: .top) } } }
            }.frame(minWidth: 360, maxWidth: .infinity)
            if beside, let p = page ?? pieces.first(where: { $0.page != nil })?.page, let i = book.pageLabels.firstIndex(of: p) { OriginalPage(file: book.source.path, sheet: i + 1, label: "Original, \(pageName(p).prefix(1).lowercased() + pageName(p).dropFirst())").frame(minWidth: 280, idealWidth: 400, maxWidth: 640) }
        }
        .task(id: book) { let l = model.library, b = book; chapters = await Task.detached { l.chapters(of: b) }.value; jump(); if file == nil { file = chapters.first?.file } }
        .onChange(of: model.spot) { jump() }
        .task(id: file) { guard let f = file else { return }; let u = model.library.folder(of: book).appendingPathComponent(f), s = model.spot; pieces = await Task.detached { Piece.read(u) }.value; page = nil; found = nil
            if let s, s.file == f { let key = bare(s.passage ?? ""); var i: Int?
                if key.count > 3 { i = pieces.first { let t = bare($0.text); return t.contains(key) || (t.count > 24 && key.contains(t)) }?.id ?? pieces.first { bare($0.text).contains(String(key.prefix(40))) }?.id }
                if i == nil, let p = s.page { i = pieces.first { $0.page == p }?.id }
                try? await Task.sleep(for: .milliseconds(120)); found = i; if let i { page = pieces[i].page }; model.spot = nil } }
    }
    func jump() { if let s = model.spot, chapters.contains(where: { $0.file == s.file }) { if file == s.file { file = nil; Task { file = s.file } } else { file = s.file } } }
    @ViewBuilder func view(_ p: Piece) -> some View {
        switch p.kind {
        case .heading(let l): Text(inline(p.text)).font(.system(size: l == 1 ? 26 : l == 2 ? 20 : 17, weight: .semibold, design: .serif)).padding(.top, l == 1 ? 0 : 10).textSelection(.enabled).accessibilityAddTraits(.isHeader)
        case .page(let n, let m): HStack(spacing: 8) { Rectangle().fill(.secondary.opacity(0.2)).frame(height: 1); Text((n.hasPrefix("PDF") || n.hasPrefix("file") ? n : "p. \(n)") + (m ? ", machine-read" : "")).font(TypeStyle.caption).foregroundStyle(m ? AnyShapeStyle(Brand.warn) : AnyShapeStyle(.secondary)).fixedSize(); Rectangle().fill(.secondary.opacity(0.2)).frame(height: 1) }
        case .quote: Text(inline(p.text)).font(TypeStyle.reading).lineSpacing(5).textSelection(.enabled).padding(.leading, 16).overlay(alignment: .leading) { Rectangle().fill(Brand.accent.opacity(0.5)).frame(width: 2.5) }
        case .image(let u): if let i = NSImage(contentsOf: u) { VStack(alignment: .leading, spacing: 4) { Image(nsImage: i).resizable().scaledToFit().frame(maxWidth: min(620, max(120, i.size.width)), maxHeight: 460, alignment: .leading); if !p.text.isEmpty, p.text != "Picture" { Text(p.text).font(TypeStyle.caption).foregroundStyle(.secondary) } } }
        case .table, .code: ScrollView(.horizontal) { Text(p.text).font(.system(size: 12, design: .monospaced)).textSelection(.enabled) }
        case .note: Text(inline(p.text)).font(TypeStyle.caption).foregroundStyle(.secondary).textSelection(.enabled)
        case .text, .item: Text(inline(p.text)).font(TypeStyle.reading).lineSpacing(5).textSelection(.enabled).padding(.vertical, found == p.id ? 6 : 0).padding(.horizontal, found == p.id ? 10 : 0).background(RoundedRectangle(cornerRadius: 8).fill(found == p.id ? Brand.highlighter("yellow").opacity(0.55) : .clear)) }
    }
}
