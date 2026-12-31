import Foundation
import DigbyBookCore

/// One piece of work, done in a separate copy of this program. A damaged file can then never take the app down with it,
/// and Stop really stops.
struct WorkOrder: Codable { var file: String, marked = false, clean: String? = nil, library: String, readPictures = true }
struct WorkResult: Codable { var report: Report? = nil, marks: MarkReport? = nil, error: String? = nil, advice: String? = nil }

enum Worker {
    /// Called first thing. Returns only if this copy is the app itself.
    static func runIfAsked() {
        let a = CommandLine.arguments; guard a.count == 3, a[1] == "--digby-work", let o = try? JSONDecoder().decode(WorkOrder.self, from: Data(a[2].utf8)) else { return }
        let out = FileHandle(fileDescriptor: dup(1)); dup2(open("/dev/null", O_WRONLY), 1); dup2(open("/dev/null", O_WRONLY), 2)
        let lock = NSLock(); func say(_ s: String) { lock.lock(); out.write(Data((s + "\n").utf8)); lock.unlock() }
        nonisolated(unsafe) var saving = false
        // If the app goes away, so does this.
        let parent = getppid(); let watch = DispatchSource.makeTimerSource(queue: .global()); watch.schedule(deadline: .now() + 2, repeating: 2); watch.setEventHandler { if getppid() != parent, !saving { exit(9) } }; watch.resume()
        var r = WorkResult()
        do {
            let f = URL(fileURLWithPath: o.file), c = o.clean.map { URL(fileURLWithPath: $0) }, l = Library(URL(fileURLWithPath: o.library)), src = (o.marked ? c : nil) ?? f
            say("P Reading the text"); let b = try Converter.read(src, readPictures: o.readPictures) { say("P \($0)") }
            var set: MarkSet?; if o.marked { say("P Looking for marks"); set = try MarkReader.read(marked: f, clean: c, book: b) { say("P \($0)") } }
            signal(SIGTERM, SIG_IGN); saving = true; say("P Saving")       // never stop halfway through writing
            let rep = try l.write(b, source: src.standardizedFileURL); r.report = rep; if let set { r.marks = try l.write(set, into: rep, marked: f) }
        } catch let e as BookError { r.error = e.title; r.advice = e.advice }
        catch { r.error = "Digby couldn't save this book."; r.advice = error.localizedDescription }
        say("R " + String(decoding: (try? JSONEncoder().encode(r)) ?? Data(), as: UTF8.self)); exit(0)
    }

    /// Starts the work and reports back on the main thread.
    static func start(_ o: WorkOrder, progress: @escaping @MainActor (String) -> Void, done: @escaping @MainActor (WorkResult) -> Void) -> Process? {
        let p = Process(), pipe = Pipe(); p.executableURL = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        p.arguments = ["--digby-work", String(decoding: (try? JSONEncoder().encode(o)) ?? Data(), as: UTF8.self)]; p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { Task { @MainActor in done(WorkResult(error: "Digby couldn't start the conversion.", advice: error.localizedDescription)) }; return nil }
        Thread.detachNewThread {
            var buffer = Data(), result: WorkResult?; let h = pipe.fileHandleForReading
            while true { let d = h.availableData; if d.isEmpty { break }; buffer.append(d)
                while let n = buffer.firstIndex(of: 10) { let line = String(decoding: buffer[buffer.startIndex..<n], as: UTF8.self); buffer.removeSubrange(buffer.startIndex...n)
                    if line.hasPrefix("P ") { let s = String(line.dropFirst(2)); Task { @MainActor in progress(s) } }
                    else if line.hasPrefix("R ") { result = try? JSONDecoder().decode(WorkResult.self, from: Data(line.dropFirst(2).utf8)) } } }
            p.waitUntilExit(); let r = result ?? WorkResult(error: "Digby had to give up on this file.", advice: "Something in it stopped the conversion. Your file is unchanged. Try another copy or format of the same book.")
            Task { @MainActor in done(r) } }
        return p
    }
}
