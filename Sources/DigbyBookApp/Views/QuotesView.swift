import SwiftUI
import DigbyDesign
import DigbyBookCore

extension QuoteResult.Verdict {
    var name: String { switch self { case .exact: return "Exact"; case .exactMachineRead: return "Exact, but machine-read"; case .different: return "Different"; case .notFound: return "Not found" } }
    var symbol: String { switch self { case .exact: return "checkmark.circle.fill"; case .exactMachineRead: return "eye.circle.fill"; case .different: return "exclamationmark.triangle.fill"; case .notFound: return "questionmark.circle.fill" } }
    var tint: Color { switch self { case .exact: return Brand.good; case .exactMachineRead: return Brand.accent; case .different: return Brand.warn; case .notFound: return .secondary } }
    var meaning: String { switch self {
        case .exact: return "Matches the book word for word."
        case .exactMachineRead: return "Matches, but the book's words were read from a picture. Compare them with the page before publishing."
        case .different: return "Close, but not the same. The differences are marked."
        case .notFound: return "Not in your library. It may still be real, from a source you haven't added." } }
}

struct QuotesView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        HSplitView {
            VStack(alignment: .leading, spacing: 14) {
                Heading(title: "Quote Check", detail: "Paste a draft or open one. Digby compares every quote of four words or more with the books in your library.")
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $model.draft).font(TypeStyle.reading).lineSpacing(4).scrollContentBackground(.hidden).padding(10).accessibilityLabel("Your draft")
                    if model.draft.isEmpty { Text("Paste your article here, or drop a Word, Markdown or text file.").font(TypeStyle.reading).foregroundStyle(.tertiary).padding(.horizontal, 15).padding(.vertical, 10).allowsHitTesting(false) }
                }.background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: Metrics.fieldRadius, style: .continuous)).overlay(RoundedRectangle(cornerRadius: Metrics.fieldRadius, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
                HStack { Button("Open a Draft…") { model.draftPanel() }.buttonStyle(QuietButtonStyle()); if !model.draft.isEmpty { Button("Clear") { model.draft = ""; model.draftName = nil; model.results = nil }.buttonStyle(QuietButtonStyle(tint: .secondary)) }; if let n = model.draftName { ViewThatFits(in: .horizontal) { Text(n).font(TypeStyle.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize(); Color.clear.frame(width: 0, height: 1) }.frame(height: 18) }
                    Spacer(); if model.checking { ProgressView().controlSize(.small) }
                    Button("Check Quotes") { model.check() }.buttonStyle(ProminentButtonStyle()).disabled(model.draft.isEmpty || model.books.isEmpty || model.checking).keyboardShortcut(.return, modifiers: .command) }
                if model.books.isEmpty { InfoRow("Your library is empty, so there's nothing to compare with yet. Convert a book first.", systemImage: "info.circle", tint: Brand.warn) }
            }.padding(26).frame(minWidth: 400, idealWidth: 470, maxWidth: .infinity)
            Group { if let r = model.results { results(r) } else { guide } }.frame(minWidth: 350, idealWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    var guide: some View {
        ScrollView { VStack(alignment: .leading, spacing: 18) { SectionLabel("What the results mean")
            ForEach(QuoteResult.Verdict.allCases, id: \.self) { v in HStack(alignment: .top, spacing: 12) { Image(systemName: v.symbol).font(.system(size: 20)).foregroundStyle(v.tint).frame(width: 26); VStack(alignment: .leading, spacing: 2) { Text(v.name).font(TypeStyle.headline); Text(v.meaning).font(TypeStyle.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } } }
            limits }.padding(30).padding(.top, 14).frame(maxWidth: 520, alignment: .leading) }
    }
    var limits: some View { InfoRow("Digby checks the words, not whether the claim is true. Your draft stays on this Mac.", systemImage: "lock.fill") }
    func results(_ all: [QuoteResult]) -> some View {
        let shown = all.filter { model.quoteFilter == nil || $0.verdict == model.quoteFilter }, look = all.filter { $0.verdict != .exact }.count
        return ScrollView { VStack(alignment: .leading, spacing: 12) {
            if all.isEmpty { Text("No quotes to check").font(TypeStyle.title); Text("Digby looks for words inside quotation marks and block quotes, four words or longer.").font(TypeStyle.body).foregroundStyle(.secondary) } else {
                Text(look == 0 ? "All \(all.count) quote\(all.count == 1 ? " is" : "s are") exact" : "\(look) of \(all.count) quote\(all.count == 1 ? "" : "s") need\(look == 1 ? "s" : "") a look").font(TypeStyle.title)
                FlowLayout(spacing: 6) { PillButton("All \(all.count)", selected: model.quoteFilter == nil) { model.quoteFilter = nil }; ForEach(QuoteResult.Verdict.allCases, id: \.self) { v in let n = all.filter { $0.verdict == v }.count; if n > 0 { PillButton("\(v.name) \(n)", selected: model.quoteFilter == v) { model.quoteFilter = v } } } }
                LazyVStack(spacing: 10) { ForEach(shown) { QuoteCard(result: $0) } }; limits.padding(.top, 6) }
        }.padding(26) }
    }
}

struct QuoteCard: View {
    @Environment(AppModel.self) private var model
    let result: QuoteResult
    var body: some View {
        Card(padding: 16) { VStack(alignment: .leading, spacing: 9) {
            Label(result.verdict.name, systemImage: result.verdict.symbol).font(TypeStyle.headline).foregroundStyle(result.verdict.tint)
            Text(marked).font(TypeStyle.reading).lineSpacing(4).textSelection(.enabled)
            if result.verdict == .different { HStack(spacing: 12) { Text("Only in your draft").strikethrough().foregroundStyle(Brand.bad); Text("Only in the book").foregroundStyle(Brand.good) }.font(TypeStyle.caption) }
            if result.verdict == .notFound || result.verdict == .exactMachineRead { Text(result.verdict.meaning).font(TypeStyle.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if let n = result.note { InfoRow(n, systemImage: "info.circle", tint: Brand.warn) }
            if let p = result.best { Divider(); VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 1) { Text(p.book).font(TypeStyle.body.weight(.medium)).lineLimit(1); Text([p.author, p.chapter].filter { !$0.isEmpty }.joined(separator: " · ")).font(TypeStyle.caption).foregroundStyle(.secondary).lineLimit(1); if let n = p.page { Text("Page \(n)").font(TypeStyle.caption.weight(.semibold)).lineLimit(1) } }
                FlowLayout(spacing: 8) { Button("Show in Book") { model.open(p) }.buttonStyle(QuietButtonStyle()); Button("Copy Source") { model.copy([p.author, p.book, p.page.map { "p. \($0)" } ?? p.chapter].filter { !$0.isEmpty }.joined(separator: ", "), "Source copied") }.buttonStyle(QuietButtonStyle(tint: .secondary)); if result.verdict == .different { Button("Copy Book's Wording") { model.copy(p.passage, "Book's wording copied") }.buttonStyle(QuietButtonStyle(tint: .secondary)) } } } }
            if !result.others.isEmpty { Text("Also in " + result.others.prefix(4).map { "\($0.book)\($0.page.map { ", p. \($0)" } ?? "")" }.joined(separator: "; ") + (result.others.count > 4 ? " and \(result.others.count - 4) more" : "")).font(TypeStyle.caption).foregroundStyle(.secondary) }
        } }.accessibilityElement(children: .contain)
    }
    var marked: AttributedString {
        guard !result.pieces.isEmpty, result.verdict != .notFound else { return AttributedString(result.quote) }
        return result.pieces.reduce(into: AttributedString()) { out, p in
            var a = AttributedString(p.text); switch p.kind { case .same: break
            case .draftOnly: a.foregroundColor = Brand.bad; a.strikethroughStyle = .single
            case .bookOnly: a.foregroundColor = Brand.good; a.inlinePresentationIntent = .stronglyEmphasized
            case .allowed: a.foregroundColor = .secondary }
            if !out.characters.isEmpty, let l = out.characters.last, !l.isWhitespace, let f = p.text.first, !f.isWhitespace { out += AttributedString(" ") }; out += a }
    }
}
