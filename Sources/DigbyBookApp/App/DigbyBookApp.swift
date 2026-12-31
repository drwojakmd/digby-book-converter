import SwiftUI
import AppKit
import DigbyDesign

@main enum Entry { static func main() { Worker.runIfAsked(); DigbyBookApp.main() } }

struct DigbyBookApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()
    var body: some Scene {
        Window("Digby Book Converter", id: "main") {
            ContentView().environment(model).tint(Brand.accent).modifier(CaptureLook()).frame(minWidth: 980, minHeight: 660)
                .onAppear { AppDelegate.model = model; model.add(AppDelegate.pending); AppDelegate.pending = []; DebugRender.runIfRequested(model) }
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1180, height: 780)
        .commands {
            CommandGroup(replacing: .appInfo) { Button("About Digby Book Converter") { AboutWindow.show() } }
            CommandGroup(replacing: .newItem) {
                Button("Add Books…") { model.openPanel() }.keyboardShortcut("o")
                Button("Open a Draft to Check…") { model.screen = .quotes; model.draftPanel() }.keyboardShortcut("o", modifiers: [.command, .shift])
                Button("Import Kindle Highlights…") { model.clippingsPanel() }
                Divider()
                Button("Show Library in Finder") { model.showLibrary() }.keyboardShortcut("l", modifiers: [.command, .shift])
            }
            CommandMenu("Go") {
                Button("Add Books") { model.screen = .add }.keyboardShortcut("1")
                Button("Library") { model.screen = .library }.keyboardShortcut("2")
                Button("All Marks") { model.screen = .marks }.keyboardShortcut("3")
                Button("Quote Check") { model.screen = .quotes }.keyboardShortcut("4")
                Divider()
                Button("Search All Books") { model.screen = .library; NotificationCenter.default.post(name: .findBooks, object: nil) }.keyboardShortcut("f")
            }
            CommandMenu("Books") {
                Button("Convert All") { model.convertAll() }.keyboardShortcut(.return, modifiers: .command).disabled(!model.jobs.contains(where: \.isReady))
                Button("Stop All") { model.stopAll() }.keyboardShortcut(".").disabled(model.workLeft == 0)
                Divider()
                Button("Copy Prompt for an AI Tool") { model.copy(model.prompt(for: { if case .book(let f) = model.screen { return model.book(f) }; return nil }()), "Prompt copied") }.keyboardShortcut("c", modifiers: [.command, .shift])
            }
        }
        Settings { SettingsView().environment(model) }
    }
}
extension Notification.Name { static let findBooks = Notification.Name("DigbyBook.find") }

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var model: AppModel?
    @MainActor static var pending: [URL] = []
    func applicationDidFinishLaunching(_ n: Notification) { NSApp.servicesProvider = self }
    /// Finder's right-click menu: Services > Convert with Digby.
    @objc func convertWithDigby(_ board: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let u = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []; MainActor.assumeIsolated { NSApp.activate(ignoringOtherApps: true); if let m = Self.model { m.add(u) } else { Self.pending += u } } }
    /// Files opened from Finder, or dropped on the Dock icon.
    func application(_ application: NSApplication, open urls: [URL]) { MainActor.assumeIsolated { if let m = Self.model { m.add(urls) } else { Self.pending += urls } } }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard let m = Self.model, m.workLeft > 0 else { return .terminateNow }
            let a = NSAlert(); a.messageText = "Digby is still converting."; a.informativeText = "\(m.workLeft) book\(m.workLeft == 1 ? " isn't" : "s aren't") finished. If you quit now, you'll need to add \(m.workLeft == 1 ? "it" : "them") again. Finished books are safe."
            a.addButton(withTitle: "Keep Converting"); a.addButton(withTitle: "Quit"); if a.runModal() == .alertFirstButtonReturn { return .terminateCancel }
            m.stopAll(); return .terminateNow }
    }
}

/// About window: the lockup, the version, a plain line on what it uses. No personal links.
enum AboutWindow {
    @MainActor private static var window: NSWindow?
    @MainActor static func show() {
        if let w = window { w.makeKeyAndOrderFront(nil); return }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let view = VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
            DigbyLockup(size: 24, color: .primary)
            Text("Version \(version)").font(TypeStyle.caption).foregroundStyle(.secondary)
            Text("Your books, ready to work with.").font(TypeStyle.body)
            Text("Uses only what's built into macOS. Your books, marks and drafts stay on this Mac.").font(TypeStyle.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(width: 300)
            Text("Free and open source (MIT). © 2026 Digby").font(TypeStyle.caption).foregroundStyle(.secondary)
        }.padding(28)
        let w = NSWindow(contentViewController: NSHostingController(rootView: view)); w.title = "About Digby Book Converter"; w.styleMask = [.titled, .closable]; w.isReleasedWhenClosed = false
        w.center(); w.makeKeyAndOrderFront(nil); window = w
    }
}

/// Captures are drawn while the window is in the background; this makes them look the way the app does in use.
struct CaptureLook: ViewModifier { func body(content: Content) -> some View { if DebugRender.on { content.environment(\.controlActiveState, .key) } else { content } } }
