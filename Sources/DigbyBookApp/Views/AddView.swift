import SwiftUI
import DigbyDesign
import DigbyBookCore

struct AddView: View {
    @Environment(AppModel.self) private var model
    var dropping: Bool
    var body: some View {
        ScrollView {
            VStack(spacing: Metrics.sectionGap + 4) {
                DropPanel(small: !model.jobs.isEmpty, lift: dropping ? 1 : 0)
                if !model.jobs.isEmpty {
                    HStack(spacing: 10) {
                        let n = model.jobs.filter(\.isReady).count
                        Text("\(model.jobs.count) file\(model.jobs.count == 1 ? "" : "s")").font(TypeStyle.headline); Spacer()
                        if model.jobs.contains(where: { if case .done = $0.state { return true }; return false }) { Button("Clear Finished") { model.clearFinished() }.buttonStyle(QuietButtonStyle(tint: .secondary)) }
                        if model.workLeft > 0 { Button("Stop All") { model.stopAll() }.buttonStyle(QuietButtonStyle()) }
                        if n > 0 { Button(n == 1 ? "Convert" : "Convert \(n) Books") { model.convertAll() }.buttonStyle(ProminentButtonStyle()) } }
                    LazyVStack(spacing: 10) { ForEach(model.jobs) { JobCard(job: $0) } }
                } else { Promises() }
                LibraryPlace()
            }
            .frame(maxWidth: Metrics.contentMaxWidth).padding(30).frame(maxWidth: .infinity)
        }
    }
}

struct DropPanel: View {
    @Environment(AppModel.self) private var model
    var small: Bool, lift: Double
    var body: some View {
        ZStack {
            Brand.roomGradient; LampBook(lift: lift, center: small ? UnitPoint(x: 0.12, y: 0.74) : UnitPoint(x: 0.5, y: 0.45), width: small ? 124 : 372)
            if small {
                HStack(spacing: 18) { Color.clear.frame(width: 140, height: 92)
                    VStack(alignment: .leading, spacing: 3) { Text("Drop more books here").font(TypeStyle.title).foregroundStyle(.white); Text("EPUB, Word, Kindle, PDF, web pages, text").font(TypeStyle.body).foregroundStyle(.white.opacity(0.72)) }
                    Spacer(); Button("Choose Files…") { model.openPanel() }.buttonStyle(QuietButtonStyle(tint: .white)) }.padding(.horizontal, 24)
            } else {
                VStack(spacing: 10) {
                    Color.clear.frame(height: 176)
                    Text("Drop your books here").font(TypeStyle.display).foregroundStyle(.white)
                    Text("Digby turns them into a tidy folder that you and any AI tool\ncan search and quote from, with your highlights and notes.").font(TypeStyle.body).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.78))
                    Button("Choose Files…") { model.openPanel() }.buttonStyle(ProminentButtonStyle()).padding(.top, 8)
                }.padding(.bottom, 28).padding(.top, 8) }
        }
        .frame(height: small ? 116 : 372).clipShape(RoundedRectangle(cornerRadius: Metrics.panelRadius, style: .continuous))
        .animation(.easeOut(duration: 0.3), value: lift)
    }
}

/// What to expect, before anything is added.
struct Promises: View {
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            item("book.pages", "Books and documents", "EPUB, Word, MOBI, AZW3, PDF, scans, web pages, RTF and text.")
            item("highlighter", "Your marks too", "Highlights, underlines and handwriting from a marked-up PDF.")
            item("text.quote", "Quotes you can trust", "Check a draft against your books, word for word, before you publish.")
        }
    }
    func item(_ s: String, _ t: String, _ d: String) -> some View {
        Card(padding: 16) { VStack(alignment: .leading, spacing: 6) { Image(systemName: s).font(.system(size: 20, weight: .light)).foregroundStyle(Brand.accent).frame(height: 24); Text(t).font(TypeStyle.headline); Text(d).font(TypeStyle.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }.frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading) }
    }
}

struct LibraryPlace: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "folder").foregroundStyle(Brand.accent)
            VStack(alignment: .leading, spacing: 1) { Text("Your library lives in").font(TypeStyle.caption).foregroundStyle(.secondary); Text((model.settings.library.path as NSString).abbreviatingWithTildeInPath).font(TypeStyle.body).lineLimit(1).truncationMode(.middle) }
            Spacer()
            Button("Change…") { chooseLibrary(model) }.buttonStyle(QuietButtonStyle()).disabled(model.workLeft > 0).help(model.workLeft > 0 ? "Wait until Digby has finished converting." : "Choose another folder. Books already converted stay where they are.")
        }.padding(.horizontal, 6)
    }
}
@MainActor func chooseLibrary(_ m: AppModel) {
    let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true; p.prompt = "Use This Folder"; p.message = "Choose or make a folder for your library. Books already converted stay where they are."
    if p.runModal() == .OK, let u = p.url { m.settings.library = u; m.reload(); m.results = nil }
}

struct JobCard: View {
    @Environment(AppModel.self) private var model
    @Bindable var job: Job
    var body: some View {
        Card(padding: 16) {
            HStack(alignment: .top, spacing: 14) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: job.url.path)).resizable().frame(width: 40, height: 40).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 1) { Text(job.title).font(TypeStyle.headline).lineLimit(2); if let a = job.peek?.author, !a.isEmpty { Text(a).font(TypeStyle.caption).foregroundStyle(.secondary).lineLimit(1) }; if twin != nil { Text(job.url.lastPathComponent).font(TypeStyle.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) } }
                        Spacer(minLength: 12); if let p = job.peek { Text("\(p.kind) · \(p.length)").font(TypeStyle.caption).foregroundStyle(.secondary).fixedSize().help(job.url.path) }
                        if !job.isBusy { RoundIconButton("xmark", help: "Remove from this list") { model.remove(job) } } }
                    status
                }
            }
        }
    }
    /// Another PDF in the list that looks like the same book: probably the marked and the clean copy.
    var twin: Job? { guard let p = job.peek, p.isPDF else { return nil }; return model.jobs.first { $0.id != job.id && ($0.peek.map { $0.isPDF && $0.length == p.length && $0.title.lowercased() == p.title.lowercased() } ?? false) } }
    @ViewBuilder var status: some View {
        switch job.state {
        case .ready:
            if let p = job.peek {
                InfoRow(p.note, systemImage: p.quality == .no ? "nosign" : p.quality == .check ? "eye" : "checkmark.circle", tint: p.quality == .no || p.quality == .check ? Brand.warn : Brand.good)
                if p.isPDF && p.quality != .no { marksOptions(p) }
            } else { ProgressView().controlSize(.small) }
        case .waiting: Label("Waiting", systemImage: "clock").font(TypeStyle.caption).foregroundStyle(.secondary)
        case .working(let s):
            HStack(spacing: 10) {
                if let f = fraction(s) { ProgressView(value: f).frame(width: 170).tint(Brand.accent) } else { ProgressView().controlSize(.small) }
                Text(s + "…").font(TypeStyle.caption).foregroundStyle(.secondary).monospacedDigit(); Spacer(); Button("Stop") { model.stop(job) }.buttonStyle(QuietButtonStyle(tint: .secondary)) }
        case .failed(let t, let a):
            VStack(alignment: .leading, spacing: 6) { Label(t, systemImage: "exclamationmark.triangle.fill").font(TypeStyle.headline).foregroundStyle(Brand.warn); Text(a).font(TypeStyle.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Try Again") { model.convert(job) }.buttonStyle(QuietButtonStyle()) }
        case .done(let r): if let rep = r.report { DoneRow(report: rep, marks: r.marks) }
        }
    }
    /// "page 25 of 171" as a fraction.
    func fraction(_ s: String) -> Double? { let n = s.split { !$0.isNumber }.compactMap { Double($0) }; guard s.contains(" of "), n.count >= 2, n[n.count - 1] > 0 else { return nil }; return min(1, n[n.count - 2] / n[n.count - 1]) }

    @ViewBuilder func marksOptions(_ p: Peek) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("This PDF has my highlights or handwriting in it", isOn: $job.marked).font(TypeStyle.body).onChange(of: job.marked) { _, on in if on, !p.marked, job.clean == nil, let t = twin, !t.marked { job.clean = t.url } }
            if !job.marked, let t = twin, !t.marked { Text("You've added two copies of this book. If one has your marks, tick it and Digby will use the other as the clean copy.").font(TypeStyle.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if p.marked { Text("Digby can see marks saved in this file, so it doesn't need anything else.").font(TypeStyle.caption).foregroundStyle(.secondary) }
            else if job.marked {
                if let c = job.clean { HStack(spacing: 8) { Chip(c.lastPathComponent, systemImage: "doc", tint: Brand.accent).layoutPriority(1); Button("Remove") { job.clean = nil }.buttonStyle(QuietButtonStyle(tint: .secondary)) }
                    Text("Quotes will come from the clean copy's real text.").font(TypeStyle.caption).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 8) {
                        Menu("Add a Clean Copy…") {
                            ForEach(model.jobs.filter { $0.id != job.id && ($0.peek?.isPDF ?? false) }) { o in Button(o.url.lastPathComponent) { job.clean = o.url } }
                            ForEach(model.books.filter { $0.source.pathExtension.lowercased() == "pdf" && $0.source.path != job.url.path && FileManager.default.fileExists(atPath: $0.source.path) }) { b in Button("From your library: \(b.title)") { job.clean = b.source } }
                            Divider(); Button("Choose a File…") { model.chooseClean(for: job) } }.fixedSize()
                        Text("recommended").font(TypeStyle.caption).foregroundStyle(.secondary) }
                    Text("The marks are part of the page picture. With an unmarked PDF of the same book, Digby finds more of them and quotes the book's real text. Without one it still works, but the words are read by machine and it takes longer.").font(TypeStyle.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } }
        }.padding(.top, 2)
    }
}

/// A label whose picture is coloured and whose words are not.
struct TintedIcon: LabelStyle { var tint: Color; var width: CGFloat?; func makeBody(configuration c: Configuration) -> some View { HStack(spacing: 7) { c.icon.foregroundStyle(tint).frame(width: width); c.title } } }

/// The report for a finished book, in plain words.
struct DoneRow: View {
    @Environment(AppModel.self) private var model
    let report: Report, marks: MarkReport?
    @State private var open = false
    var body: some View {
        let check = report.warnings + (marks?.warnings ?? []) + (marks?.look ?? [])
        VStack(alignment: .leading, spacing: 8) {
            Label(report.headline.replacingOccurrences(of: " Nothing to check.", with: "").replacingOccurrences(of: " \\d+ things? to check\\.", with: "", options: .regularExpression), systemImage: "checkmark.circle.fill").font(TypeStyle.body).labelStyle(TintedIcon(tint: Brand.lamp))
            if let m = marks { Label(m.headline, systemImage: "highlighter").font(TypeStyle.body).foregroundStyle(.secondary) }
            if !check.isEmpty { DisclosureGroup(isExpanded: $open) { VStack(alignment: .leading, spacing: 6) { ForEach(check, id: \.self) { InfoRow($0, systemImage: "eye", tint: Brand.warn) } }.padding(.top, 6) } label: { Text("\(check.count) thing\(check.count == 1 ? "" : "s") to check before quoting").font(TypeStyle.body.weight(.medium)).foregroundStyle(Brand.warn) } }
            HStack(spacing: 8) {
                Button("Open") { model.open(report.folder, tab: marks == nil ? .about : .marks) }.buttonStyle(QuietButtonStyle())
                Button("Show in Finder") { model.show(model.settings.library.appendingPathComponent(report.folder)) }.buttonStyle(QuietButtonStyle(tint: .secondary))
                if let b = model.book(report.folder) { Button("Copy AI Prompt") { model.copy(model.prompt(for: b), "Prompt copied") }.buttonStyle(QuietButtonStyle(tint: .secondary)).help("Copies instructions that tell an AI tool where this book is and how to quote it") } }
        }
    }
}
