import SwiftUI
import UniformTypeIdentifiers
import DigbyDesign
import DigbyBookCore

enum MarkFilter: Hashable { case all, color(String), lines, notes, look
    func keeps(_ m: Mark) -> Bool { switch self { case .all: return true; case .look: return false; case .color(let c): return m.kind == .highlight && (m.color ?? "yellow") == c
        case .lines: return [.underline, .circle, .side, .struck].contains(m.kind); case .notes: return [.note, .symbol, .comment].contains(m.kind) } } }

struct MarksView: View {
    @Environment(AppModel.self) private var model
    let book: ShelfBook
    @State private var marks: ShelfMarks?
    @State private var loaded = false
    @State private var filter = MarkFilter.all
    @State private var chosen: Int?
    @State private var meanings: [String: String] = [:]
    @State private var sheet: Editing?
    var body: some View {
        Group {
            if let m = marks { HSplitView { list(m).frame(minWidth: 380, idealWidth: 560, maxWidth: .infinity); side(m).frame(minWidth: 280, idealWidth: 420, maxWidth: 640) } }
            else if loaded { none } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }.task(id: book) { let l = model.library, b = book; (marks, meanings) = await Task.detached { (l.marks(of: b), l.colors()) }.value; loaded = true; chosen = chosen ?? marks?.items.first?.id }
        .sheet(item: $sheet) { e in MarkEditor(start: e) { m in model.attempt { try model.library.edit(e.item, to: m, in: book) }; load(); chosen = marks?.items.first { $0.mark.text == m.text && $0.mark.sheet == m.sheet }?.id ?? chosen } }
    }
    func load() { marks = model.library.marks(of: book); model.reload() }
    var none: some View { VStack(spacing: 12) { Image(systemName: "highlighter").font(.system(size: 38, weight: .light)).foregroundStyle(Brand.accent); Text(book.hasMarks ? "Collect these marks again to see them here" : "No marks collected for this book").font(TypeStyle.title)
        Text(book.hasMarks ? "They were collected by an earlier version. They're still in my-marks.md in the book's folder." : "If you've highlighted or written on a PDF of this book, add that PDF and Digby will collect your marks.").font(TypeStyle.body).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420); Button("Add a Marked PDF") { model.openPanel() }.buttonStyle(ProminentButtonStyle()) }.frame(maxWidth: .infinity, maxHeight: .infinity) }

    func list(_ m: ShelfMarks) -> some View {
        let shown = m.items.filter { filter.keeps($0.mark) }.sorted { ($0.mark.sheet, $0.id) < ($1.mark.sheet, $1.id) }, pages = Dictionary(grouping: shown, by: \.mark.sheet), colors = Dictionary(grouping: m.items.filter { $0.mark.kind == .highlight }, by: { $0.mark.color ?? "yellow" }).mapValues(\.count).sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        return VStack(spacing: 0) {
            HStack(alignment: .top) {
                FlowLayout(spacing: 6) {
                    pill("All", m.items.count, .all); ForEach(colors, id: \.key) { c in pill(meanings[c.key].flatMap { $0.isEmpty ? nil : $0 } ?? american(c.key).capitalized, c.value, .color(c.key), dot: Brand.dot(c.key)) }
                    let l = m.items.filter { MarkFilter.lines.keeps($0.mark) }.count, n = m.items.filter { MarkFilter.notes.keeps($0.mark) }.count
                    if l > 0 { pill("Underlined and circled", l, .lines) }; if n > 0 { pill("Handwriting and notes", n, .notes) }; if !m.look.isEmpty { pill("Pages to look at", m.look.count, .look) } }
                Menu("Export") { Button("Copy as Markdown") { model.copy(markdown(shown), "Marks copied") }; Button("Save as a Spreadsheet (CSV)…") { save(shown) }; Divider(); if m.items.contains(where: { $0.edit != nil }) { Button("Undo All My Changes to Marks") { model.attempt { try model.library.undoEdits(in: book) }; load() } }; Button("Show my-marks.md in Finder") { model.show(model.library.folder(of: book).appendingPathComponent("my-marks.md")) } }.menuStyle(.button).buttonStyle(QuietButtonStyle()).fixedSize().help("Exports the marks shown below")
            }.padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            ScrollViewReader { scroll in ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if filter == .look { ForEach(m.look, id: \.self) { l in Card(padding: 14) { VStack(alignment: .leading, spacing: 3) { Text(pageName(l.page)).font(TypeStyle.headline); Text(l.why).font(TypeStyle.body).foregroundStyle(.secondary) } } } }
                    ForEach(pages.keys.sorted(), id: \.self) { s in
                        Text(pageName(pages[s]![0].mark.page)).font(TypeStyle.sectionLabel).foregroundStyle(.secondary).padding(.top, 10).accessibilityAddTraits(.isHeader)
                        ForEach(pages[s]!) { i in MarkCard(book: book, item: i, corrected: i.mark.picture.flatMap { m.corrected[$0] }, chosen: chosen == i.id, choose: { chosen = i.id }, correct: { t in model.attempt { try model.library.correct(i.mark.picture ?? "", to: t, in: book) }; load() }, change: { sheet = Editing(item: i, mark: i.mark) }, remove: { model.attempt { try model.library.edit(i, to: nil, in: book) }; load(); model.say("Mark removed. Export > Undo All brings it back.") }, undo: { if let e = i.edit { model.attempt { try model.library.undoEdits(in: book, e) }; load() } }).id("mark \(i.id)") } }
                }.padding(20)
            }.onChange(of: chosen) { if let c = chosen { withAnimation { scroll.scrollTo("mark \(c)") } } } }
        }
    }
    @ViewBuilder func side(_ m: ShelfMarks) -> some View {
        if let i = m.items.first(where: { $0.id == chosen }), !m.file.isEmpty, i.mark.sheet > 0 { VStack(spacing: 0) { OriginalPage(file: m.file, sheet: i.mark.sheet, label: pageName(i.mark.page), spot: i.spot); Divider()
            HStack { Text("Did Digby miss one on this page?").font(TypeStyle.caption).foregroundStyle(.secondary); Spacer(); Button("Add a Mark…") { var n = Mark(of: .highlight); n.color = "yellow"; n.page = i.mark.page; n.sheet = i.mark.sheet; sheet = Editing(item: nil, mark: n) }.buttonStyle(QuietButtonStyle()) }.padding(12) } }
        else { Text(m.file.isEmpty || m.items.contains { $0.id == chosen && $0.mark.sheet == 0 } ? "There's no page picture for this mark." : "Choose a mark to see its page.").font(TypeStyle.body).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(30).frame(maxWidth: .infinity, maxHeight: .infinity) }
    }
    func pill(_ t: String, _ n: Int, _ f: MarkFilter, dot: Color? = nil) -> some View { MarkPill(t, n, on: filter == f, dot: dot) { filter = f } }
    func words(_ i: ShelfMarks.Item) -> String { i.mark.text.isEmpty ? (i.mark.picture.flatMap { marks?.corrected[$0] } ?? i.mark.reading ?? "") : i.mark.text }
    func markdown(_ x: [ShelfMarks.Item]) -> String { "# \(book.title)\n\n" + x.map { "- " + ($0.mark.text.isEmpty ? "\(name($0.mark)): \(words($0))" : "“\(words($0))”") + " (\(pageName($0.mark.page).lowercased()))" }.joined(separator: "\n") + "\n" }
    func save(_ x: [ShelfMarks.Item]) {
        let p = NSSavePanel(); p.allowedContentTypes = [.commaSeparatedText]; p.nameFieldStringValue = "\(book.folder) marks.csv"; guard p.runModal() == .OK, let u = p.url else { return }
        func q(_ s: String) -> String { let t = s.first.map { "=+-@".contains($0) } == true ? "'" + s : s; return "\"" + t.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let rows = ["Highlight,Title,Author,Note,Location,Type,Color"] + x.map { i in let own = i.mark.text.isEmpty; return [own ? i.mark.beside : i.mark.text, book.title, book.report.author, own ? words(i) : (i.mark.reading ?? ""), i.mark.page, name(i.mark), i.mark.color.map(american) ?? ""].map(q).joined(separator: ",") }
        model.attempt { try Data(("\u{FEFF}" + rows.joined(separator: "\r\n") + "\r\n").utf8).write(to: u); model.say("Saved \(x.count) marks") }
    }
}
func american(_ c: String) -> String { c == "grey" ? "gray" : c }
func pageName(_ p: String) -> String { p == "unknown" ? "Page unknown" : p.hasPrefix("file page") || p.hasPrefix("PDF") || p.hasPrefix("location") ? p.prefix(1).uppercased() + p.dropFirst() : "Page \(p)" }
func name(_ m: Mark) -> String { switch m.kind { case .highlight: return "Highlight"; case .underline: return "Underlined"; case .struck: return "Crossed out"; case .circle: return "Circled"; case .side: return "Line beside"; case .note: return "Handwritten note"; case .symbol: return "Symbol"; case .comment: return "Typed note" } }

struct MarkCard: View {
    @Environment(AppModel.self) private var model
    let book: ShelfBook, item: ShelfMarks.Item, corrected: String?, chosen: Bool, choose: () -> Void, correct: (String) -> Void
    var change: (() -> Void)?, remove: (() -> Void)?, undo: (() -> Void)?
    @State private var editing = false
    @State private var text = ""
    var body: some View {
        let m = item.mark
        VStack(alignment: .leading, spacing: 8) {
            if m.text.isEmpty { hand(m) } else {
                Text(m.kind == .highlight ? { var a = AttributedString(m.text); a.backgroundColor = Brand.highlighter(m.color); return a }() : m.kind == .underline ? { var a = AttributedString(m.text); a.underlineStyle = .single; return a }() : m.kind == .struck ? { var a = AttributedString(m.text); a.strikethroughStyle = .single; return a }() : AttributedString(m.text)).font(TypeStyle.reading).lineSpacing(4).textSelection(.enabled)
                if let r = m.reading, !r.isEmpty { InfoRow(r, systemImage: "text.bubble") } }
            HStack(spacing: 8) {
                Text(name(m) + (m.color.map { m.kind == .highlight ? ", \(american($0))" : "" } ?? "")).font(TypeStyle.caption).foregroundStyle(.secondary); if m.machineRead { Chip("Machine-read", systemImage: "eye", tint: Brand.warn).help("These words were read from a picture. Compare them with the page before quoting.") }
                if item.edit != nil { Chip(item.id >= 1_000_000 ? "Added" : "Your change", systemImage: "pencil", tint: Brand.accent) }
                Spacer()
                if change != nil { Menu { if !m.text.isEmpty { Button("Change Words or Color…") { change?() } }; if item.edit != nil { Button("Undo My Change") { undo?() } }; Button("Remove This Mark", role: .destructive) { remove?() } } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Fix or remove this mark") }
                if !m.text.isEmpty { RoundIconButton("doc.on.doc", help: "Copy with its source") { model.copy("“\(m.text)” (" + ([book.report.author, book.title, m.page.hasPrefix("PDF") || m.page.hasPrefix("file") ? m.page : "p. \(m.page)"].filter { !$0.isEmpty }.joined(separator: ", ")) + ")", "Quote copied with its source") } } }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.7), in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).strokeBorder(chosen ? Brand.accent : Color(nsColor: .separatorColor).opacity(0.6), lineWidth: chosen ? 1.5 : 0.5))
        .contentShape(Rectangle()).onTapGesture(perform: choose).accessibilityAction(named: "Show its page", choose)
    }
    @ViewBuilder func hand(_ m: Mark) -> some View {
        if m.kind == .comment { Text(m.reading ?? "").font(TypeStyle.reading).textSelection(.enabled) }
        if let p = m.picture, let i = NSImage(contentsOf: model.library.folder(of: book).appendingPathComponent("handwriting/" + p)) {
            Image(nsImage: i).resizable().interpolation(.high).scaledToFit().frame(maxWidth: min(430, i.size.width), maxHeight: 96, alignment: .leading).padding(8).background(.white, in: RoundedRectangle(cornerRadius: 8)).accessibilityLabel(corrected ?? m.reading ?? "Handwriting") }
        if m.kind == .note {
            if editing { HStack { TextField("What does it say?", text: $text, axis: .vertical).textFieldStyle(.roundedBorder).onSubmit(done); Button("Save", action: done).buttonStyle(QuietButtonStyle()); Button("Cancel") { editing = false }.buttonStyle(QuietButtonStyle(tint: .secondary)) } }
            else if let c = corrected { HStack(alignment: .firstTextBaseline) { Text(c).font(TypeStyle.body).textSelection(.enabled); Button("Edit") { text = c; editing = true }.buttonStyle(.plain).foregroundStyle(Brand.accent).font(TypeStyle.caption) } }
            else { HStack(alignment: .firstTextBaseline) { Text("Rough reading: \(m.reading ?? "none")").font(TypeStyle.body).foregroundStyle(.secondary).textSelection(.enabled); Button("Correct") { text = m.reading ?? ""; editing = true }.buttonStyle(.plain).foregroundStyle(Brand.accent).font(TypeStyle.caption).help("Type what it really says. Digby keeps your version.") } } }
        if !m.beside.isEmpty { Text("Beside “\(m.beside)”").font(TypeStyle.caption).foregroundStyle(.secondary).lineLimit(2) }
    }
    func done() { editing = false; correct(text) }
}

struct Editing: Identifiable {
    let id = UUID()
    var item: ShelfMarks.Item?
    var mark: Mark
}

/// Changes a mark's words, kind or color, or adds one Digby missed.
struct MarkEditor: View {
    @Environment(\.dismiss) private var dismiss
    let start: Editing, save: (Mark) -> Void
    @State private var m: Mark
    init(start: Editing, save: @escaping (Mark) -> Void) { self.start = start; self.save = save; _m = State(initialValue: start.mark) }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(start.item == nil ? "Add a mark on \(pageName(m.page).lowercased())" : "Change this mark").font(TypeStyle.title)
            HStack(spacing: 6) { ForEach([Mark.Kind.highlight, .underline, .circle, .side], id: \.self) { k in PillButton(name(Mark(of: k)), selected: m.kind == k) { m.kind = k; m.color = k == .highlight ? (m.color ?? "yellow") : nil } } }
            if m.kind == .highlight { HStack(spacing: 10) { ForEach(["yellow", "red", "orange", "green", "blue", "purple", "grey"], id: \.self) { c in Button { m.color = c } label: { Circle().fill(Brand.dot(c)).frame(width: 22, height: 22).overlay(Circle().strokeBorder(.primary, lineWidth: m.color == c ? 2 : 0).padding(-3)) }.buttonStyle(.plain).accessibilityLabel(american(c)).accessibilityAddTraits(m.color == c ? .isSelected : []) } } }
            VStack(alignment: .leading, spacing: 5) { Text("The book's words").font(TypeStyle.headline); TextEditor(text: $m.text).font(TypeStyle.reading).scrollContentBackground(.hidden).padding(8).frame(height: 120).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor))); Text("Copy them from the Read tab to be sure they're exact. Digby keeps your version if you collect the marks again.").font(TypeStyle.caption).foregroundStyle(.secondary) }
            HStack { Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(QuietButtonStyle(tint: .secondary)); Button("Save") { m.text = m.text.split(whereSeparator: \.isWhitespace).joined(separator: " "); save(m); dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(ProminentButtonStyle()).disabled(m.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
        }.padding(24).frame(width: 520)
    }
}

/// Every book's marks together, by color, kind or word: raw material for a draft.
struct AllMarksView: View {
    @Environment(AppModel.self) private var model
    struct Row: Identifiable { var id: String, book: ShelfBook, item: ShelfMarks.Item, corrected: String? }
    @State private var rows: [Row] = []
    @State private var loaded = false
    @State private var filter = MarkFilter.all
    @State private var words = ""
    @State private var meanings: [String: String] = [:]
    var body: some View {
        let q = words.trimmingCharacters(in: .whitespaces), shown = rows.filter { r in filter.keeps(r.item.mark) && (q.isEmpty || [r.item.mark.text, r.corrected ?? r.item.mark.reading ?? "", r.item.mark.beside, r.book.title].contains { $0.localizedStandardContains(q) }) }
        let colors = Dictionary(grouping: rows.filter { $0.item.mark.kind == .highlight }, by: { $0.item.mark.color ?? "yellow" }).mapValues(\.count).sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .bottom) { Heading(title: "All Marks", detail: rows.isEmpty ? "Highlights and notes from all your books, in one place." : "\(rows.count.formatted()) mark\(rows.count == 1 ? "" : "s") from \(Set(rows.map(\.book.folder)).count) book\(Set(rows.map(\.book.folder)).count == 1 ? "" : "s")."); Spacer(); Button("Import Kindle Highlights…") { model.clippingsPanel() }.buttonStyle(QuietButtonStyle()) }
                if rows.isEmpty { if loaded { Card { VStack(spacing: 12) { Image(systemName: "highlighter").font(.system(size: 38, weight: .light)).foregroundStyle(Brand.accent); Text("No marks yet").font(TypeStyle.title); Text("Add a PDF you've highlighted or written on, or import the highlights from your Kindle.").font(TypeStyle.body).foregroundStyle(.secondary); Button("Add a Marked PDF") { model.openPanel() }.buttonStyle(ProminentButtonStyle()) }.frame(maxWidth: .infinity).padding(.vertical, 34) } } } else {
                    HStack(spacing: 10) { Image(systemName: "magnifyingglass").foregroundStyle(.secondary); TextField("Find in your marks", text: $words).textFieldStyle(.plain).font(TypeStyle.field) }.padding(.horizontal, 14).frame(height: 40).background(RoundedRectangle(cornerRadius: Metrics.fieldRadius, style: .continuous).fill(Color(nsColor: .textBackgroundColor))).overlay(RoundedRectangle(cornerRadius: Metrics.fieldRadius, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
                    FlowLayout(spacing: 6) { MarkPill("All", rows.count, on: filter == .all) { filter = .all }
                        ForEach(colors, id: \.key) { c in MarkPill(meanings[c.key].flatMap { $0.isEmpty ? nil : $0 } ?? american(c.key).capitalized, c.value, on: filter == .color(c.key), dot: Brand.dot(c.key)) { filter = .color(c.key) } }
                        MarkPill("Underlined and circled", rows.filter { MarkFilter.lines.keeps($0.item.mark) }.count, on: filter == .lines) { filter = .lines }; MarkPill("Handwriting and notes", rows.filter { MarkFilter.notes.keeps($0.item.mark) }.count, on: filter == .notes) { filter = .notes } }
                    if meanings.values.allSatisfy(\.isEmpty) { HStack(spacing: 6) { Text("Do your colors mean something?").font(TypeStyle.caption).foregroundStyle(.secondary); SettingsLink { Text("Name them in Settings").font(TypeStyle.caption) }.buttonStyle(.plain).foregroundStyle(Brand.accent) } }
                    if shown.isEmpty { InfoRow("No marks match.", systemImage: "magnifyingglass") }
                    LazyVStack(alignment: .leading, spacing: 8) { ForEach(shown) { r in VStack(alignment: .leading, spacing: 5) {
                        if r.id == shown.first?.id || shown[(shown.firstIndex { $0.id == r.id } ?? 1) - 1].book.folder != r.book.folder { Text(r.book.title).font(TypeStyle.headline).padding(.top, 10).accessibilityAddTraits(.isHeader) }
                        MarkCard(book: r.book, item: r.item, corrected: r.corrected, chosen: false, choose: { model.open(r.book.folder, tab: .marks) }, correct: { t in model.attempt { try model.library.correct(r.item.mark.picture ?? "", to: t, in: r.book) }; Task { await load() } }) } } } }
            }.padding(30).frame(maxWidth: 860, alignment: .leading).frame(maxWidth: .infinity)
        }.task(id: model.books) { await load() }
    }
    func load() async {
        let l = model.library, b = model.books.filter(\.hasMarks)
        (rows, meanings) = await Task.detached { (b.flatMap { k in (l.marks(of: k).map { m in m.items.map { i in Row(id: "\(k.folder)#\(i.id)", book: k, item: i, corrected: i.mark.picture.flatMap { m.corrected[$0] }) } }) ?? [] }, l.colors()) }.value; loaded = true }
}
struct MarkPill: View {
    var title: String, count: Int, on: Bool, dot: Color?, act: () -> Void
    init(_ t: String, _ n: Int, on: Bool, dot: Color? = nil, act: @escaping () -> Void) { title = t; count = n; self.on = on; self.dot = dot; self.act = act }
    var body: some View { Button(action: act) { HStack(spacing: 5) { if let dot { Circle().fill(dot).frame(width: 9, height: 9) }; Text(title); Text("\(count)").monospacedDigit().opacity(0.65) }.font(.system(size: 12, weight: on ? .semibold : .regular)).lineLimit(1).fixedSize().padding(.horizontal, 11).padding(.vertical, 5).foregroundStyle(on ? Color(nsColor: .windowBackgroundColor) : .primary).background(Capsule().fill(on ? AnyShapeStyle(Brand.accent) : AnyShapeStyle(Color.secondary.opacity(0.1)))) }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []) }
}
