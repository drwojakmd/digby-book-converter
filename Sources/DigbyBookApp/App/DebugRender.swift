import SwiftUI
import AppKit
import DigbyBookCore

/// Developer aid: `DIGBY_BOOK_RENDER=<dir>` with `DIGBY_BOOK_LIBRARY=<demo library>` saves pictures of the app's own window for
/// each screen, light and dark, then quits. It draws only its own views, so it needs no screen recording permission.
enum DebugRender {
    static let on = ProcessInfo.processInfo.environment["DIGBY_BOOK_RENDER"] != nil
    @MainActor static func runIfRequested(_ m: AppModel) {
        let env = ProcessInfo.processInfo.environment; guard let dir = env["DIGBY_BOOK_RENDER"], AppSettings.isolated != nil else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let only = env["DIGBY_BOOK_SHOTS"].map { Set($0.split(separator: ",").map(String.init)) }
        Task { @MainActor in
            guard let win = NSApp.windows.first(where: { $0.isVisible }) ?? NSApp.windows.first else { exit(1) }
            let size = env["DIGBY_BOOK_SIZE"]?.split(separator: "x").compactMap { Double($0) } ?? [1240, 820]
            @MainActor func snap(_ n: String, _ wait: Double = 0.6) async {
                if let only, !only.contains(n) { return }
                try? await Task.sleep(for: .seconds(wait))
                for dark in [false, true] { NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); win.setContentSize(NSSize(width: size[0], height: size[1])); try? await Task.sleep(for: .seconds(0.7)); save(win, "\(dir)/\(n)\(dark ? "-dark" : "").png") }
                print("render: \(n)") }
            await snap("add-empty")
            if let f = env["DIGBY_BOOK_FILES"] { let u = f.split(separator: ":").map { URL(fileURLWithPath: String($0)) }; m.add(u); try? await Task.sleep(for: .seconds(1.5)); await snap("add-files"); if let j = m.jobs.first(where: { $0.url.lastPathComponent.contains("my copy") }), let c = m.jobs.first(where: { $0.id != j.id && $0.peek?.isPDF == true }) { j.marked = true; j.clean = c.url; m.remove(c); await snap("add-marked") }
                m.convertAll(); try? await Task.sleep(for: .seconds(0.3)); await snap("add-working", 0)
                while m.jobs.contains(where: \.isBusy) { try? await Task.sleep(for: .seconds(0.2)) }; await snap("add-done") }
            m.screen = .library; await snap("library")
            if let q = env["DIGBY_BOOK_QUERY"] { m.query = q; m.search(); await snap("search", 2); m.query = ""; m.hits = [] }
            if let b = m.books.first(where: \.hasMarks) ?? m.books.first { m.open(b.folder); await snap("book"); m.tab = .marks; await snap("marks", 1.5); m.tab = .read; await snap("read", 1.2) }
            m.screen = .marks; await snap("all-marks", 1)
            m.screen = .quotes; await snap("quotes-empty")
            if let d = env["DIGBY_BOOK_DRAFT"] { m.openDraft(URL(fileURLWithPath: d)); await snap("quotes", 2.5) }
            for (n, v) in [("settings-library", AnyView(LibrarySettings())), ("settings-colors", AnyView(ColorSettings())), ("settings-privacy", AnyView(PrivacySettings())), ("mark-editor", AnyView(MarkEditor(start: Editing(item: nil, mark: { var k = Mark(of: .highlight); k.text = "Our life is frittered away by detail."; k.color = "red"; k.page = "47"; return k }())) { _ in }))] where only?.contains(n) ?? true {
                for dark in [false, true] { await saveView(AnyView(v.frame(width: 560, height: 440).environment(m)), "\(dir)/\(n)\(dark ? "-dark" : "").png", dark) } }
            print("render: done"); exit(0)
        }
    }
    @MainActor static func saveView(_ v: AnyView, _ path: String, _ dark: Bool) async {
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); let host = NSHostingView(rootView: v.background(Color(nsColor: .windowBackgroundColor))), s = host.fittingSize
        let w = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: s.width, height: s.height), styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        w.contentView = host; w.orderFrontRegardless(); try? await Task.sleep(for: .seconds(0.6)); save(w, path); w.orderOut(nil)
    }
    @MainActor static func save(_ win: NSWindow, _ path: String) {
        guard let v = win.contentView?.superview ?? win.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
