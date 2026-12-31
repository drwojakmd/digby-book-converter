import SwiftUI
import DigbyDesign
import DigbyBookCore

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @FocusState private var finding: Bool
    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .bottom) {
                    Heading(title: "Library", detail: model.books.isEmpty ? "Every book you convert appears here." : summary)
                    Spacer()
                    if !model.books.isEmpty { Button("Copy AI Prompt") { model.copy(model.prompt(for: nil), "Prompt copied") }.buttonStyle(QuietButtonStyle()).help("Copies instructions that tell an AI tool where your library is and how to quote from it") }
                }
                if model.books.isEmpty { empty } else {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search every book and note", text: $model.query).textFieldStyle(.plain).font(TypeStyle.field).focused($finding).onChange(of: model.query) { model.search() }
                        if model.searching { ProgressView().controlSize(.small) } else if !model.query.isEmpty { RoundIconButton("xmark", help: "Clear the search") { model.query = "" } }
                    }.padding(.horizontal, 14).frame(height: 44).background(RoundedRectangle(cornerRadius: Metrics.fieldRadius, style: .continuous).fill(Color(nsColor: .textBackgroundColor))).overlay(RoundedRectangle(cornerRadius: Metrics.fieldRadius, style: .continuous).strokeBorder(finding ? Brand.accent : Color(nsColor: .separatorColor), lineWidth: finding ? 1.5 : 0.5))
                    if model.query.trimmingCharacters(in: .whitespaces).count > 1 { results } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 172, maximum: 230), spacing: 18, alignment: .top)], alignment: .leading, spacing: 22) { ForEach(model.books) { BookTile(book: $0) } } }
                }
            }.padding(30).frame(maxWidth: 1080, alignment: .leading).frame(maxWidth: .infinity)
        }
        .onReceive(NotificationCenter.default.publisher(for: .findBooks)) { _ in finding = true }
    }
    var summary: String { let w = model.books.reduce(0) { $0 + $1.report.words }; let n = "\(model.books.count) book\(model.books.count == 1 ? "" : "s")"; return w < 10_000 ? n + "." : "\(n), \(w.formatted()) words." }
    var empty: some View {
        Card { VStack(spacing: 12) { Image(systemName: "books.vertical").font(.system(size: 40, weight: .light)).foregroundStyle(Brand.accent); Text("No books yet").font(TypeStyle.title); Text("Add a book and Digby will put a tidy, searchable copy here. Your original stays where it is.").font(TypeStyle.body).foregroundStyle(.secondary).multilineTextAlignment(.center); Button("Add Books") { model.screen = .add }.buttonStyle(ProminentButtonStyle()) }.frame(maxWidth: .infinity).padding(.vertical, 36) }
    }
    @ViewBuilder var results: some View {
        if model.hits.isEmpty && !model.searching { InfoRow("Nothing in your library matches “\(model.query)”. Try fewer words or another spelling.", systemImage: "magnifyingglass") }
        LazyVStack(alignment: .leading, spacing: 10) { ForEach(model.hits) { h in
            Button { model.open(h.place) } label: {
                Card(padding: 14) { VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) { Text(h.place.book).font(TypeStyle.headline).lineLimit(1); if h.fromMarks { Chip("Your marks", systemImage: "highlighter", tint: Brand.accent) }; Spacer(); Text(where_(h.place)).font(TypeStyle.caption).foregroundStyle(.secondary).lineLimit(1) }
                    Text(lit(h.place.passage)).font(TypeStyle.reading).lineSpacing(3).lineLimit(4).multilineTextAlignment(.leading) } } }.buttonStyle(.plain) } }
    }
    func lit(_ s: String) -> AttributedString {
        var a = AttributedString(s); let q = model.query.trimmingCharacters(in: CharacterSet(charactersIn: " \"“”"))
        for w in a.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil ? [q] : q.split(separator: " ").map(String.init) { var from = a.startIndex
            while from < a.endIndex, let r = a[from...].range(of: w, options: [.caseInsensitive, .diacriticInsensitive]) { a[r].backgroundColor = Brand.highlighter("yellow"); from = r.upperBound } }
        return a }
}
func where_(_ p: QuoteResult.Place) -> String { p.page.map { "p. \($0)" } ?? p.chapter }

/// A book drawn as a cloth cover, its colour chosen from its title so it's always the same.
struct Cover: View {
    var title: String, author: String, marks: Bool
    static let cloth: [(Color, Color)] = [(0x2E, 0x5F, 0x64), (0x6E, 0x4A, 0x46), (0x4B, 0x5D, 0x7A), (0x55, 0x6B, 0x55), (0x7A, 0x64, 0x3C), (0x5D, 0x52, 0x75), (0x3D, 0x4A, 0x52)].map { r, g, b in let c = Color(red: r / 255, green: g / 255, blue: b / 255); return (c, c.opacity(0.86)) }
    var body: some View {
        let c = Self.cloth[Int((title.unicodeScalars.reduce(UInt32(2166136261)) { ($0 ^ $1.value) &* 16777619 } >> 11) % UInt32(Self.cloth.count))]
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(LinearGradient(colors: [c.1, c.0], startPoint: .topLeading, endPoint: .bottomTrailing)).background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white))
            Rectangle().fill(.black.opacity(0.14)).frame(width: 9); Rectangle().fill(.white.opacity(0.14)).frame(width: 1).offset(x: 10)
            VStack(alignment: .leading, spacing: 8) { Text(title).font(.system(size: 15, weight: .semibold, design: .serif)).lineLimit(6).minimumScaleFactor(0.8).foregroundStyle(Brand.cream); Rectangle().fill(Brand.lampFixed.opacity(0.8)).frame(width: 26, height: 1.5); Spacer(minLength: 0); Text(author).font(.system(size: 11, design: .serif)).lineLimit(2).foregroundStyle(Brand.cream.opacity(0.78)) }.padding(.leading, 22).padding([.trailing, .vertical], 14)
            if marks { Image(systemName: "bookmark.fill").font(.system(size: 20)).foregroundStyle(Color(red: 0.96, green: 0.83, blue: 0.36)).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 12).offset(y: -4).accessibilityHidden(true) }
        }.clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous)).aspectRatio(0.74, contentMode: .fit).shadow(color: .black.opacity(0.22), radius: 7, x: 1, y: 4)
    }
}
struct BookTile: View {
    @Environment(AppModel.self) private var model
    let book: ShelfBook
    @State private var hover = false
    var body: some View {
        Button { model.open(book.folder) } label: {
            VStack(alignment: .leading, spacing: 9) { Cover(title: book.title, author: book.report.author, marks: book.hasMarks).offset(y: hover ? -3 : 0)
                Text("\(book.report.format) · \(book.report.chapters) chapter\(book.report.chapters == 1 ? "" : "s")" + (book.hasMarks ? " · marks" : "")).font(TypeStyle.caption).foregroundStyle(.secondary) }.contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 && !DebugRender.on }.animation(.easeOut(duration: 0.15), value: hover).contextMenu { BookActions(book: book) }.accessibilityLabel("\(book.title), \(book.report.author)").help(book.title)
    }
}

struct BookView: View {
    @Environment(AppModel.self) private var model
    let book: ShelfBook
    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) { Text(book.title).font(TypeStyle.title).lineLimit(2).textSelection(.enabled); if !book.report.author.isEmpty { Text(book.report.author).font(TypeStyle.body).foregroundStyle(.secondary) } }
                Spacer()
                Picker("Show", selection: $model.tab) { ForEach(BookTab.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().frame(width: 230)
                Menu { BookActions(book: book) } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More actions for this book")
            }.padding(.horizontal, 26).padding(.vertical, 14)
            Divider()
            switch model.tab { case .about: AboutBook(book: book); case .marks: MarksView(book: book); case .read: ReaderView(book: book) }
        }
    }
}

struct AboutBook: View {
    @Environment(AppModel.self) private var model
    let book: ShelfBook
    @State private var chapters: [(file: String, title: String, pages: String?)] = []
    @State private var marks: ShelfMarks?
    var body: some View {
        let r = book.report
        ScrollView {
            HStack(alignment: .top, spacing: 28) {
                VStack(spacing: 14) { Cover(title: book.title, author: r.author, marks: book.hasMarks).frame(width: 190)
                    Button("Copy AI Prompt") { model.copy(model.prompt(for: book), "Prompt copied") }.buttonStyle(ProminentButtonStyle()).help("Copies instructions that tell an AI tool where this book is and how to quote it")
                    Button("Show in Finder") { model.show(model.library.folder(of: book)) }.buttonStyle(QuietButtonStyle()) }
                VStack(alignment: .leading, spacing: 14) {
                    FlowLayout { stat(r.chapters, "chapter"); stat(r.words, "word"); if let p = r.pages { stat(p, "page") }; if r.pictures > 0 { stat(r.pictures, "picture") }; if r.notes > 0 { stat(r.notes, "note") } }
                    Card {
                        SectionLabel(r.warnings.isEmpty ? "Nothing to check" : "Check before quoting", systemImage: r.warnings.isEmpty ? "checkmark.circle" : "eye")
                        if r.warnings.isEmpty { Text("Digby found no problems with this conversion.").font(TypeStyle.body).foregroundStyle(.secondary) }
                        ForEach(r.warnings, id: \.self) { InfoRow($0, systemImage: "eye", tint: Brand.warn) }
                        if r.picturesWithText > 0 { InfoRow("\(r.picturesWithText) picture\(r.picturesWithText == 1 ? " has" : "s have") words in \(r.picturesWithText == 1 ? "it" : "them"). They were read by machine and are labeled that way.", systemImage: "photo") }
                        ForEach(r.facts, id: \.self) { InfoRow($0, systemImage: "info.circle") }
                        InfoRow(r.pages != nil ? "Quotes can be cited by page." : "This file has no page numbers, so cite the chapter.", systemImage: "number") }
                    if let m = marks { Card { SectionLabel("Your marks", systemImage: "highlighter"); Text(m.report.headline).font(TypeStyle.body); ForEach(m.report.warnings + m.report.look, id: \.self) { InfoRow($0, systemImage: "eye", tint: Brand.warn) }; Button("See Your Marks") { model.tab = .marks }.buttonStyle(QuietButtonStyle()) } }
                    Card { SectionLabel("Chapters", systemImage: "list.bullet")
                        VStack(alignment: .leading, spacing: 0) { ForEach(chapters, id: \.file) { c in
                            Button { model.spot = Spot(file: c.file, page: nil, passage: nil); model.tab = .read } label: { HStack { Text(c.title).lineLimit(1); Spacer(); if let p = c.pages { Text(p).foregroundStyle(.secondary).monospacedDigit() } }.font(TypeStyle.body).padding(.vertical, 6).contentShape(Rectangle()) }.buttonStyle(.plain)
                            if c.file != chapters.last?.file { Divider() } } } }
                    Text("Converted from \(r.source)").font(TypeStyle.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(30).frame(maxWidth: 980)
        }.task(id: book) { let l = model.library, b = book; (chapters, marks) = await Task.detached { (l.chapters(of: b), l.marks(of: b)) }.value }
    }
    func stat(_ n: Int, _ s: String) -> some View { VStack(alignment: .leading, spacing: 1) { Text(n.formatted()).font(.system(size: 20, weight: .light)).monospacedDigit(); Text(n == 1 ? s : s + "s").font(TypeStyle.caption).foregroundStyle(.secondary) }.padding(.trailing, 18).accessibilityElement(children: .combine) }
}
