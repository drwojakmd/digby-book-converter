import SwiftUI
import AppKit
import UniformTypeIdentifiers
import DigbyDesign
import DigbyBookCore

enum Screen: Hashable { case add, library, marks, quotes, book(String) }
enum BookTab: String, CaseIterable { case about = "About", marks = "Marks", read = "Read" }

/// Where to open a book: a chapter file, and optionally the passage to show.
struct Spot: Equatable { var file: String, page: String?, passage: String? }

@MainActor @Observable final class Job: Identifiable {
    enum State { case ready, waiting, working(String), done(WorkResult), failed(String, String) }
    let id = UUID(), url: URL
    var peek: Peek?; var state = State.ready; var marked = false; var clean: URL?
    @ObservationIgnored var process: Process?
    @ObservationIgnored var stopped = false
    init(_ u: URL) { url = u }
    var title: String { peek?.title ?? url.deletingPathExtension().lastPathComponent }
    var isReady: Bool { if case .ready = state { return peek.map { $0.quality != .no } ?? false }; return false }
    var isBusy: Bool { switch state { case .waiting, .working: return true; default: return false } }
    var isOver: Bool { switch state { case .done, .failed: return true; default: return false } }
}

@MainActor @Observable final class AppModel {
    let settings = AppSettings()
    var screen: Screen? = .add; var jobs: [Job] = []; var books: [ShelfBook] = []; var problem: BookError?; var tab = BookTab.about; var spot: Spot?; var notice: String?
    var draft = ""; var draftName: String?; var results: [QuoteResult]?; var checking = false; var quoteFilter: QuoteResult.Verdict?
    var query = ""; var hits: [SearchHit] = []; var searching = false
    @ObservationIgnored private var checker: (key: String, value: QuoteChecker)?
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    init() { reload() }
    var library: Library { Library(settings.library) }
    func reload() { books = library.books() }
    func book(_ folder: String) -> ShelfBook? { books.first { $0.folder == folder } }

    // MARK: Adding and converting

    func add(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if urls.count == 1, urls[0].lastPathComponent.lowercased().contains("clippings"), urls[0].pathExtension.lowercased() == "txt" { importClippings(urls[0]); return }
        screen = .add
        Task {
            let files = await Task.detached { Converter.gather(urls) }.value, have = Set(jobs.filter { !$0.isOver }.map(\.url.standardizedFileURL.path))
            if files.isEmpty { problem = BookError("There's nothing here Digby can convert.", "It reads EPUB, Word, MOBI, AZW3, PDF, web pages, RTF, OpenDocument, Markdown and text files."); return }
            let new = files.filter { !have.contains($0.standardizedFileURL.path) }.map(Job.init); jobs += new
            for j in new { let u = j.url; let p = await Task.detached { Peek(u) }.value; j.peek = p; j.marked = p.marked }
        }
    }
    /// Kindle highlights go to the books they match; the rest are listed, so nothing goes missing quietly.
    func importClippings(_ u: URL) {
        attempt { let all = try Clippings.read(u); var got: [String] = [], n = 0, left: [String] = []
            for c in all { if let b = Clippings.match(c, in: books) { let k = try library.add(c.marks, to: b, from: u.lastPathComponent); n += k; if k > 0 { got.append(b.title) } } else { left.append(c.title) } }
            reload(); if !got.isEmpty { screen = .marks }
            let lost = left.isEmpty ? "" : "\n\nNot in your library yet: \(left.prefix(8).joined(separator: "; "))\(left.count > 8 ? " and \(left.count - 8) more" : ""). Convert those books, then import this file again. Nothing is added twice."
            problem = BookError(n > 0 ? "Added \(n) highlight\(n == 1 ? "" : "s") or note\(n == 1 ? "" : "s") to \(got.count) book\(got.count == 1 ? "" : "s")." : left.isEmpty ? "Everything in this file was already in your library." : "None of these books are in your library.", (n > 0 ? got.prefix(8).joined(separator: "; ") + "." : "") + lost) }
    }
    func clippingsPanel() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.plainText]; p.prompt = "Import"; p.message = "Choose “My Clippings.txt” from your Kindle. Connect the Kindle by USB and look in its documents folder."
        if p.runModal() == .OK, let u = p.url { importClippings(u) }
    }
    func openPanel() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.allowsMultipleSelection = true; p.prompt = "Add"; p.message = "Choose books, documents, or a folder of them."
        if p.runModal() == .OK { add(p.urls) }
    }
    func chooseClean(for j: Job) {
        let p = NSOpenPanel(); p.allowedContentTypes = [.pdf]; p.prompt = "Use This Copy"; p.message = "Choose a PDF of the same book without your marks."
        if p.runModal() == .OK { j.clean = p.url }
    }
    func convertAll() { for j in jobs where j.isReady { j.state = .waiting }; next() }
    func convert(_ j: Job) { j.state = .waiting; j.stopped = false; next() }
    func remove(_ j: Job) { j.stopped = true; j.process?.terminate(); jobs.removeAll { $0.id == j.id }; next() }
    func stop(_ j: Job) { j.stopped = true; if let p = j.process { p.terminate() } else { j.state = .ready } }
    func stopAll() { for j in jobs where j.isBusy { j.stopped = true; j.process?.terminate() } }
    func clearFinished() { jobs.removeAll { if case .done = $0.state { return true }; return false } }

    /// PDFs use the whole processor by themselves, so they go one at a time. Everything else is light.
    private func next() {
        func isWorking(_ j: Job) -> Bool { if case .working = j.state { return true }; return false }
        for j in jobs { guard case .waiting = j.state else { continue }
            let busy = jobs.filter(isWorking), pdf = j.peek?.isPDF ?? false
            if busy.count >= 4 || (pdf && busy.contains { $0.peek?.isPDF ?? false }) { continue }
            j.state = .working("Starting")
            let o = WorkOrder(file: j.url.path, marked: j.marked, clean: j.marked ? j.clean?.path : nil, library: settings.library.path, readPictures: settings.readPictures)
            j.process = Worker.start(o, progress: { s in if case .working = j.state { j.state = .working(s) } }, done: { [weak self] r in self?.finished(j, r) }) }
    }
    private func finished(_ j: Job, _ r: WorkResult) {
        j.process = nil
        if r.report == nil && j.stopped { j.stopped = false; j.state = .ready }
        else if let e = r.error { j.state = .failed(e, r.advice ?? "") } else { j.state = .done(r) }
        reload(); next()
        if !jobs.contains(where: \.isBusy), !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
    }
    var workLeft: Int { jobs.filter(\.isBusy).count }

    // MARK: Books

    func open(_ folder: String, tab t: BookTab = .about, at s: Spot? = nil) { tab = t; spot = s; screen = .book(folder) }
    func open(_ p: QuoteResult.Place) {
        let parts = p.file.split(separator: "/", maxSplits: 1).map(String.init); guard parts.count == 2, book(parts[0]) != nil else { return }
        if parts[1].hasPrefix("my-marks") { open(parts[0], tab: .marks) } else { open(parts[0], tab: .read, at: Spot(file: parts[1], page: p.page, passage: p.passage)) }
    }
    func show(_ u: URL) { NSWorkspace.shared.activateFileViewerSelecting([u]) }
    func showLibrary() { if FileManager.default.fileExists(atPath: settings.library.path) { NSWorkspace.shared.open(settings.library) } else { problem = BookError("Your library folder doesn't exist yet.", "Digby makes it when you convert your first book.") } }
    func trash(_ b: ShelfBook) { attempt { try library.trash(b) }; reload(); screen = .library }
    func again(_ b: ShelfBook) {
        guard FileManager.default.fileExists(atPath: b.source.path) else { problem = BookError("The original file has moved.", "Drop it into Digby again. Digby looks for it at \(b.source.path)."); return }
        let m = library.marks(of: b); let j = Job(m.map { $0.file.isEmpty ? b.source : URL(fileURLWithPath: $0.file) } ?? b.source); j.peek = Peek(j.url); j.marked = m != nil
        if j.marked, j.url.path != b.source.path { j.clean = b.source }; jobs.append(j); screen = .add
    }
    func attempt(_ f: () throws -> Void) { do { try f() } catch let e as BookError { problem = e } catch { problem = BookError("That didn't work.", error.localizedDescription) } }
    func copy(_ s: String, _ what: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string); say(what) }
    func say(_ s: String) { notice = s; Task { try? await Task.sleep(for: .seconds(2.2)); if notice == s { notice = nil } } }

    /// What to paste into an AI tool that can read folders.
    func prompt(for b: ShelfBook?) -> String {
        let root = settings.library.path
        return """
        My books are in this folder: \(root)
        Start with INDEX.md and follow its rules.\(b.map { " For this task, use “\($0.title)”: open \"\($0.folder)/book.md\" first, then only the chapters you need.\($0.hasMarks ? " My highlights, underlines and handwritten notes are in \"\($0.folder)/my-marks.md\"; treat them as what I found important, and look at the handwriting pictures instead of trusting the rough readings." : "")" } ?? " Open a book's book.md first, then only the chapters you need. Where a book has my-marks.md, that file holds my highlights and notes.")
        Quote only words that appear in the chapter files, exactly as written, and give the book and page or chapter for each quote. If you can't find something, say so.

        My task:
        """
    }

    // MARK: Quotes and search

    private func ready() async throws -> QuoteChecker {
        let root = settings.library, key = root.path + books.map { "\($0.folder)\($0.added.timeIntervalSince1970)" }.joined()
        if let c = checker, c.key == key { return c.value }
        let c = try await Task.detached(priority: .userInitiated) { try QuoteChecker(library: root) }.value; checker = (key, c); return c
    }
    func check() {
        guard !checking, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        checking = true; quoteFilter = nil; let d = draft
        Task { do { let c = try await ready(); results = await Task.detached(priority: .userInitiated) { c.check(d) }.value } catch let e as BookError { problem = e } catch { problem = BookError("Digby couldn't check the draft.", error.localizedDescription) }; checking = false }
    }
    func openDraft(_ u: URL) { attempt { draft = try QuoteChecker.draftText(u); draftName = u.lastPathComponent; results = nil }; if !draft.isEmpty { check() } }
    func draftPanel() {
        let p = NSOpenPanel(); p.prompt = "Check"; p.message = "Choose a draft: Word, Markdown, text, RTF or a web page."
        p.allowedContentTypes = ["docx", "md", "markdown", "txt", "rtf", "html", "htm", "doc", "odt"].compactMap { UTType(filenameExtension: $0) }
        if p.runModal() == .OK, let u = p.url { openDraft(u) }
    }
    func search() {
        searchTask?.cancel(); let q = query.trimmingCharacters(in: .whitespaces); guard q.count > 1 else { hits = []; searching = false; return }
        searching = true
        searchTask = Task { try? await Task.sleep(for: .milliseconds(220)); if Task.isCancelled { return }
            let h = try? await { let c = try await ready(); return await Task.detached(priority: .userInitiated) { c.search(q, limit: 120) }.value }()
            if !Task.isCancelled { hits = h ?? []; searching = false } }
    }
}

@MainActor @Observable final class AppSettings {
    /// Tests and captures use a throwaway home, so they never touch the installed app's settings.
    static let isolated = ProcessInfo.processInfo.environment["DIGBY_BOOK_LIBRARY"]
    @ObservationIgnored private let store: UserDefaults? = AppSettings.isolated == nil ? .standard : nil
    var library: URL { didSet { store?.set(library.path, forKey: "library") } }
    var readPictures: Bool { didSet { store?.set(readPictures, forKey: "readPictures") } }
    init() {
        let home = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Digby Library")
        library = AppSettings.isolated.map { URL(fileURLWithPath: $0) } ?? store?.string(forKey: "library").map { URL(fileURLWithPath: $0) } ?? home
        readPictures = store?.object(forKey: "readPictures") as? Bool ?? true
    }
}
