import Foundation
import DigbyBookCore

let help = """
digby-book: turn books and documents into a folder any AI tool can read.

  digby-book convert <files or folders…> --library <folder> [--skip-picture-text] [--json]

  digby-book marks <marked.pdf> --library <folder> [--clean <original.pdf>] [--json]
      Collects your highlights, underlines and handwriting. Give the clean copy when the marks
      are baked into the page pictures.

  digby-book check <draft> --library <folder> [--json]
      Compares every quote of four words or more in a draft with the books in the library.
      The draft can be Word, Markdown, text, RTF or a web page. Exit code: 0 every quote is exact,
      1 something needs a look, 2 the command couldn't run.

  digby-book search <words> --library <folder> [--json]
      Finds words across every book and your marks. Use '"two words"' for an exact phrase.

Originals are never changed. Converting a book again never touches your notes.md, and keeps any file you edited.
"""
var args = Array(CommandLine.arguments.dropFirst())
func flag(_ f: String) -> Bool { if let i = args.firstIndex(of: f) { args.remove(at: i); return true }; return false }
func option(_ f: String) -> String? { guard let i = args.firstIndex(of: f), i + 1 < args.count else { return nil }; let v = args[i + 1]; args.removeSubrange(i...(i + 1)); return v }
// macOS's PDF code logs debugging lines to standard error. Keep our own messages; send the rest nowhere.
let console = FileHandle(fileDescriptor: dup(2)); dup2(open("/dev/null", O_WRONLY), 2)
func err(_ s: String) { console.write(Data((s + "\n").utf8)) }

let job = args.first ?? ""
guard ["convert", "marks", "check", "search"].contains(job) else { print(help); exit(args.isEmpty || args.first == "help" || args.first == "--help" ? 0 : 2) }
args.removeFirst()
let only = option("--pages").map { Set($0.split(separator: ",").compactMap { Int($0) }) }, clean = option("--clean").map { URL(fileURLWithPath: $0) }, json = flag("--json"), skip = flag("--skip-picture-text")
guard let lib = option("--library") else { err(job == "check" || job == "search" ? "Say where the library is with --library <folder>." : "Say where the library goes with --library <folder>."); exit(2) }
if let bad = args.first(where: { $0.hasPrefix("--") }) { err("Digby doesn't know \(bad).\n\n\(help)"); exit(2) }
func printJSON<T: Encodable>(_ x: T) { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]; print(String(decoding: try! e.encode(x), as: UTF8.self)) }
func say(_ p: QuoteResult.Place) -> String { "\(p.book)\(p.author.isEmpty ? "" : " by \(p.author)"), \(p.chapter)\(p.page.map { ", \($0.hasPrefix("file") || $0.hasPrefix("PDF") ? "" : $0.contains("-") ? "pp. " : "p. ")\($0)" } ?? "")" }
if job == "check" || job == "search" {
    guard job == "search" ? !args.isEmpty : args.count == 1 else { err(job == "check" ? "Give one draft at a time." : "Say which words to look for."); exit(2) }
    do {
        let draft = job == "check" ? try QuoteChecker.draftText(URL(fileURLWithPath: args[0])) : ""
        let q = try QuoteChecker(library: URL(fileURLWithPath: lib)); for f in q.unread { err("Digby couldn't read \(f), so nothing in it was checked.") }
        if job == "search" {
            let r = q.find(args.joined(separator: " "), limit: 200); if json { printJSON(r.hits); exit(0) }
            for h in r.hits { print("\(say(h.place))\(h.fromMarks ? " (your marks)" : "")\n    \(h.place.passage)\n    \(h.place.file)\n") }
            print(r.hits.isEmpty ? "Nothing in \(q.bookCount) book\(q.bookCount == 1 ? "" : "s") matches." : r.total > r.hits.count ? "The first \(r.hits.count) of about \(r.total) places." : "\(r.total) place\(r.total == 1 ? "" : "s").")
            exit(0) }
        let res = q.check(draft); if json { printJSON(res); exit(res.allSatisfy { $0.verdict == .exact } ? 0 : 1) }
        for r in res {
            let (sign, word): (String, String) = switch r.verdict { case .exact: ("✓", "Exact"); case .exactMachineRead: ("•", "Exact, but read from a picture"); case .different: ("≠", "Slightly different"); case .notFound: ("?", "Not found") }
            print("\(sign) \(word): “\(r.quote.count > 300 ? r.quote.prefix(300) + "…" : r.quote)”"); if let b = r.best { print("    \(say(b))\n    \(b.file)") }
            if r.verdict == .different { print("    " + r.pieces.map { switch $0.kind { case .same: $0.text; case .draftOnly: "[-\($0.text)-]"; case .bookOnly: "{+\($0.text)+}"; case .allowed: $0.text } }.joined(separator: " ")) }
            if r.verdict == .exactMachineRead { print("    Compare it with the picture before publishing.") }
            if let n = r.note { print("    \(n)") }
            for o in r.others { print("    Also in \(say(o))") }
            print("") }
        func n(_ v: QuoteResult.Verdict) -> Int { res.filter { $0.verdict == v }.count }
        let short = QuoteChecker.shortQuotes(draft).count
        if res.isEmpty { print("There are no quotes of four words or more in this draft.") }
        else { print("\(res.count) quote\(res.count == 1 ? "" : "s"): \(n(.exact)) exact, \(n(.exactMachineRead)) exact but read from a picture, \(n(.different)) slightly different, \(n(.notFound)) not found.")
            if n(.different) > 0 { print("[-…-] is only in your draft. {+…+} is only in the book.") }
            if n(.notFound) > 0 { print("“Not found” means not in this library. The quote may still be real.") } }
        if short > 0 { print("\(short) shorter quote\(short == 1 ? " wasn't" : "s weren't") checked.") }
        print("Digby checks the words, not whether the claim is true.")
        exit(res.allSatisfy { $0.verdict == .exact } ? 0 : 1)
    } catch { err("✗ \(error)"); exit(2) }
}
if job == "marks" {
    guard args.count == 1 else { err("Give one marked PDF at a time."); exit(2) }
    let m = URL(fileURLWithPath: args[0]), l = Library(URL(fileURLWithPath: lib)); do {
        let book = try Converter.read(clean ?? m, readPictures: !skip) { err("    \($0)…") }
        let set = try MarkReader.read(marked: m, clean: clean, book: book, only: only) { err("    \($0)…") }
        let r = try l.write(set, into: try l.write(book, source: (clean ?? m).standardizedFileURL), marked: m.standardizedFileURL)
        if json { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; print(String(decoding: try e.encode(set.marks), as: UTF8.self)) }
        else { print("✓ \(r.title): \(r.headline)"); for w in r.warnings + r.look { print("    • \(w)") } }
        exit(0)
    } catch { err("✗ \(m.lastPathComponent): \(error)"); exit(1) }
}
let files = Converter.gather(args.map { URL(fileURLWithPath: $0) })
guard !files.isEmpty else { err("There's nothing here Digby can convert."); exit(2) }
let library = Library(URL(fileURLWithPath: lib)); var reports: [Report] = [], failed = 0
for (i, f) in files.enumerated() {
    err("[\(i + 1)/\(files.count)] \(f.lastPathComponent)"); let t = Date()
    do {
        let r = try autoreleasepool { try Converter.convert(f, into: library, readPictures: !skip) { err("    \($0)…") } }
        reports.append(r)
        if !json { print("✓ \(r.title): \(r.headline) (\(String(format: "%.1f", Date().timeIntervalSince(t))) s)"); for w in r.warnings { print("    • \(w)") } }
    } catch { failed += 1; if json { err("✗ \(f.lastPathComponent): \(error)") } else { print("✗ \(f.lastPathComponent): \(error)") } }
}
if json { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; print(String(decoding: try! e.encode(reports), as: UTF8.self)) }
exit(failed == 0 ? 0 : 1)
