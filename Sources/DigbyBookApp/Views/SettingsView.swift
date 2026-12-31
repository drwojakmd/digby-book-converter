import SwiftUI
import DigbyDesign
import DigbyBookCore

struct SettingsView: View {
    var body: some View {
        TabView { LibrarySettings().tabItem { Label("Library", systemImage: "books.vertical") }; ColorSettings().tabItem { Label("Highlight Colors", systemImage: "highlighter") }; PrivacySettings().tabItem { Label("Privacy", systemImage: "lock") } }.frame(width: 560, height: 440)
    }
}
struct LibrarySettings: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var s = model.settings
        Form {
            Section("Where your library lives") { LabeledContent((s.library.path as NSString).abbreviatingWithTildeInPath) { Button("Change…") { chooseLibrary(model) }.disabled(model.workLeft > 0) }; Text("An ordinary folder of text files and pictures. You can open it in any app, back it up, or point an AI tool at it. Books already converted stay where they are if you choose another folder.").font(TypeStyle.caption).foregroundStyle(.secondary) }
            Section("Pictures") { Toggle("Read the words inside pictures", isOn: $s.readPictures); Text("On: words in charts, screenshots and figures can be searched, and are labeled as machine-read. Off: illustrated books convert much faster, but those words are missing. Scanned pages are always read.").font(TypeStyle.caption).foregroundStyle(.secondary) }
        }.formStyle(.grouped)
    }
}
struct ColorSettings: View {
    @Environment(AppModel.self) private var model
    @State private var c: [String: String] = [:]
    @State private var loaded = false
    var body: some View {
        Form { Section { ForEach(["yellow", "red", "orange", "green", "blue", "purple", "grey"], id: \.self) { n in HStack { Circle().fill(Brand.dot(n)).frame(width: 12, height: 12); Text(american(n).capitalized).frame(width: 64, alignment: .leading); TextField("", text: Binding(get: { c[n] ?? "" }, set: { c[n] = $0 }), prompt: Text("For example: \(["yellow": "Key point", "red": "Disagree", "orange": "Look this up", "green": "Good quote", "blue": "Definition", "purple": "Person or place", "grey": "Background"][n]!)")).labelsHidden().accessibilityLabel("What \(american(n)) means") } } } header: { Text("What each color means to you") } footer: { Text("Leave any color empty if it has no special meaning. Digby shows these names in Marks and lists them in your library's INDEX.md, so an AI tool knows what you meant.").font(TypeStyle.caption).foregroundStyle(.secondary) } }.formStyle(.grouped)
            .onAppear { c = model.library.colors(); loaded = true }.onDisappear { if loaded, c != model.library.colors() { model.attempt { try model.library.setColors(c) } } }
    }
}
struct PrivacySettings: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) { Text("Everything stays on this Mac").font(TypeStyle.title)
            InfoRow("Digby has no account, no uploads, no tracking and no ads. Reading, handwriting and checking all happen on your Mac.", systemImage: "lock.fill", tint: Brand.good); InfoRow("Your original files are only read, never changed.", systemImage: "doc", tint: Brand.good)
            InfoRow("Converting a book again never touches your notes.md, and keeps any file you edited.", systemImage: "pencil", tint: Brand.good); InfoRow("If you point an AI tool at your library, that tool may send what it reads to its maker. That's between you and the tool; check its privacy settings.", systemImage: "exclamationmark.triangle", tint: Brand.warn)
            Spacer() }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
    }
}
