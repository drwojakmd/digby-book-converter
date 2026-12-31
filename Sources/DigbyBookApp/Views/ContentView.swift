import SwiftUI
import UniformTypeIdentifiers
import DigbyDesign
import DigbyBookCore

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var dropping = false
    var body: some View {
        @Bindable var model = model
        NavigationSplitView { Sidebar().navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 340) } detail: {
            Group {
                switch model.screen {
                case .library: LibraryView()
                case .marks: AllMarksView()
                case .quotes: QuotesView()
                case .book(let f): if let b = model.book(f) { BookView(book: b).id(b.folder) } else { LibraryView() }
                default: AddView(dropping: dropping) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) { DigbyLockup(size: 17, color: .primary).padding(.horizontal, 6) }
            ToolbarItem { Spacer() }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.openPanel() } label: { Label("Add Books", systemImage: "plus") }.help("Choose books or documents to convert")
                Button { model.showLibrary() } label: { Label("Show Library in Finder", systemImage: "folder") }.help("Open your library folder in Finder")
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropping) { ps in Task { let u = await dropped(ps); if model.screen == .quotes, let d = u.first, u.count == 1 { model.openDraft(d) } else { model.add(u) } }; return true }
        .overlay { if dropping { RoundedRectangle(cornerRadius: Metrics.panelRadius).strokeBorder(Brand.accent, style: StrokeStyle(lineWidth: 3, dash: [8, 6])).padding(8).allowsHitTesting(false) } }
        .overlay(alignment: .bottom) { if let n = model.notice { Label(n, systemImage: "checkmark.circle.fill").font(TypeStyle.headline).padding(.horizontal, 16).padding(.vertical, 10).background(.regularMaterial, in: Capsule()).shadow(color: .black.opacity(0.15), radius: 10, y: 3).padding(.bottom, 24).transition(.opacity) } }
        .animation(.easeOut(duration: 0.18), value: model.notice)
        .alert(model.problem?.title ?? "", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) { Button("OK") {} } message: { Text(model.problem?.advice ?? "") }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.reload() }
    }
}

func dropped(_ ps: [NSItemProvider]) async -> [URL] {
    var out: [URL] = []
    for p in ps { if let d = try? await p.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? Data, let u = URL(dataRepresentation: d, relativeTo: nil) { out.append(u) } }
    return out
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        List(selection: $model.screen) {
            Label { HStack { Text("Add Books"); Spacer(); if model.workLeft > 0 { ProgressView().controlSize(.mini) } } } icon: { Image(systemName: "plus.rectangle.on.folder") }.labelStyle(TintedIcon(tint: Brand.accent, width: 20)).tag(Screen.add)
            Label("Library", systemImage: "books.vertical").labelStyle(TintedIcon(tint: Brand.accent, width: 20)).tag(Screen.library)
            Label("All Marks", systemImage: "highlighter").labelStyle(TintedIcon(tint: Brand.accent, width: 20)).tag(Screen.marks)
            Label("Quote Check", systemImage: "text.quote").labelStyle(TintedIcon(tint: Brand.accent, width: 20)).tag(Screen.quotes)
            if !model.books.isEmpty { Section("Books") { ForEach(model.books) { b in
                VStack(alignment: .leading, spacing: 2) { Text(b.title).foregroundStyle(Color(nsColor: .labelColor)).lineLimit(1).truncationMode(.tail)
                    HStack(spacing: 4) { Text(b.report.author.isEmpty ? b.report.format : b.report.author).lineLimit(1); if b.hasMarks { Image(systemName: "highlighter").imageScale(.small).accessibilityLabel("Has your marks") } }.font(TypeStyle.caption).foregroundStyle(Color(nsColor: .secondaryLabelColor)) }
                .padding(.vertical, 2).tag(Screen.book(b.folder)).help(b.title).contextMenu { BookActions(book: b) } } } }
        }
        .onChange(of: model.screen) { old, new in if case .book(let f) = new, model.spot == nil, case .book(let o) = old, f != o, model.tab == .marks, model.book(f)?.hasMarks == false { model.tab = .about } }
        .safeAreaInset(edge: .bottom) { Label("Nothing leaves your Mac", systemImage: "lock.fill").font(TypeStyle.caption.weight(.medium)).help("Digby has no account, no uploads and no tracking. It never connects to the internet.").frame(maxWidth: .infinity, alignment: .leading).padding(12) }
    }
}

struct BookActions: View {
    @Environment(AppModel.self) private var model
    let book: ShelfBook
    var body: some View {
        Button("Copy Prompt for an AI Tool") { model.copy(model.prompt(for: book), "Prompt copied") }
        Button("Show in Finder") { model.show(model.library.folder(of: book)) }
        Button("Show Original in Finder") { model.show(book.source) }.disabled(!FileManager.default.fileExists(atPath: book.source.path))
        Button("Convert Again…") { model.again(book) }
        Divider()
        Button("Move to Trash…", role: .destructive) {
            let a = NSAlert(); a.messageText = "Move “\(book.title)” to the Trash?"; a.informativeText = "This removes the converted copy, with any notes you added to its folder. Your original file isn't touched, and you can put the folder back from the Trash."
            a.addButton(withTitle: "Move to Trash"); a.addButton(withTitle: "Cancel"); if a.runModal() == .alertFirstButtonReturn { model.trash(book) } }
    }
}

/// A page heading used by every screen.
struct Heading: View {
    var title: String, detail: String
    var body: some View { VStack(alignment: .leading, spacing: 4) { Text(title).font(TypeStyle.display).accessibilityAddTraits(.isHeader); Text(detail).font(TypeStyle.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } }
}
