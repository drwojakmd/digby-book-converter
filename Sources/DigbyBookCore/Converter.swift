import Foundation

public enum Converter {
    public static let formats = ["epub", "docx", "mobi", "azw3", "azw", "prc", "pdf", "txt", "text", "md", "markdown", "html", "htm", "xhtml", "rtf", "rtfd", "doc", "odt"]

    /// Reads a file into a book. The original is only ever read.
    public static func read(_ url: URL, readPictures: Bool = true, progress: (String) -> Void = { _ in }) throws -> Book {
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw BookError("Digby can't open this file.", "Check that it's still there and that Digby is allowed to read that folder.") }
        if url.pathExtension.lowercased() != "rtfd", (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == 0 { throw BookError("This file is empty.", "It may not have finished downloading.") }
        var d: Draft
        switch url.pathExtension.lowercased() {
        case "epub": d = try EPUBReader.read(url)
        case "docx": d = try DOCXReader.read(url)
        case "mobi", "azw3", "azw", "prc": d = try MOBIReader.read(url)
        case "pdf": d = try PDFReader.read(url, progress: progress)
        case "txt", "text": d = try PlainReader.text(url, markdown: false)
        case "md", "markdown": d = try PlainReader.text(url, markdown: true)
        case "html", "htm", "xhtml": d = try PlainReader.html(url)
        case "rtf", "rtfd", "doc", "odt": d = try PlainReader.rich(url)
        case "kfx", "kpf": throw BookError("This is a Kindle KFX book, which Digby can't open.", "Use an EPUB, a PDF or your own manuscript instead.")
        default: throw BookError("Digby doesn't read .\(url.pathExtension) files.", "It reads \(["EPUB", "Word", "MOBI", "AZW3", "PDF", "text", "Markdown", "web pages", "RTF", "OpenDocument"].joined(separator: ", ")).") }
        if d.title.trimmed.isEmpty { d.title = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: " ").trimmed }
        d.title = d.title.replacing("\\s+", " ").trimmed
        // Placeholders that programs fill in when nobody typed a name.
        d.authors = d.authors.filter { !["microsoft office user", "unknown", "user", "author", "admin", "administrator", "owner"].contains($0.lowercased().trimmed) }
        var b = Book(draft: d, chapters: []); b.chapters = Assemble.chapters(&d)
        guard b.chapters.contains(where: { $0.blocks.contains { !$0.text.trimmed.isEmpty } || !$0.notes.isEmpty }) || !d.images.isEmpty else { throw BookError("Digby found no text in this file.", "Try a different copy or format.") }
        if readPictures, !d.images.isEmpty {
            progress("Reading words in \(d.images.count) picture\(d.images.count == 1 ? "" : "s")")
            let k = d.images.keys.sorted(), im = d.images
            for (n, t) in zip(k, OCR.map(k) { OCR.words(in: im[$0]!) }) { if let t { b.machineText[n] = t } } }
        b.draft = d
        return b
    }

    public static func convert(_ url: URL, into l: Library, readPictures: Bool = true, progress: (String) -> Void = { _ in }) throws -> Report {
        try l.write(try read(url, readPictures: readPictures, progress: progress), source: url.standardizedFileURL)
    }

    /// Files Digby can read in the given files and folders, in name order. Hidden files are skipped.
    public static func gather(_ urls: [URL]) -> [URL] {
        var out: [URL] = [], seen = Set<String>()
        func add(_ u: URL) { if seen.insert(u.standardizedFileURL.path).inserted { out.append(u) } }
        for u in urls { var dir: ObjCBool = false; FileManager.default.fileExists(atPath: u.path, isDirectory: &dir)
            if !dir.boolValue || u.pathExtension.lowercased() == "rtfd" { add(u); continue }
            let e = FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
            for f in ((e?.allObjects as? [URL]) ?? []).filter({ formats.contains($0.pathExtension.lowercased()) }).sorted(by: { $0.path.localizedStandardCompare($1.path) == .orderedAscending }) { add(f) } }
        return out
    }
}
