import SwiftUI
import PDFKit
import DigbyDesign

/// Draws pages of the original PDFs, keeping the last few.
actor PageImages {
    static let shared = PageImages()
    private var docs: [String: PDFDocument] = [:], kept: [(String, NSImage)] = []
    func image(_ file: String, _ sheet: Int) -> NSImage? {
        let k = "\(file)#\(sheet)"; if let i = kept.first(where: { $0.0 == k }) { return i.1 }
        if docs[file] == nil { if docs.count > 2 { docs = [:] }; docs[file] = PDFDocument(url: URL(fileURLWithPath: file)) }
        guard let p = docs[file]?.page(at: sheet - 1) else { return nil }
        let b = p.bounds(for: .mediaBox), turned = p.rotation % 180 != 0, w = turned ? b.height : b.width, h = turned ? b.width : b.height, s = 1500 / max(w, h, 1)
        let i = p.thumbnail(of: CGSize(width: w * s, height: h * s), for: .mediaBox); kept.append((k, i)); if kept.count > 12 { kept.removeFirst() }; return i }
}

/// One page of the original, with an optional frame around a spot on it.
struct OriginalPage: View {
    var file: String, sheet: Int, label: String, spot: [Double]? = nil
    @State private var image: NSImage?
    @State private var missing = false
    @State private var big = false
    var body: some View {
        VStack(spacing: 8) {
            HStack { Text(label).font(TypeStyle.caption.weight(.medium)).foregroundStyle(.secondary); Spacer()
                RoundIconButton(big ? "minus.magnifyingglass" : "plus.magnifyingglass", help: big ? "Fit the page" : "Zoom in") { big.toggle() }.disabled(image == nil)
                RoundIconButton("arrow.up.forward.square", help: "Open the original file") { NSWorkspace.shared.open(URL(fileURLWithPath: file)) }.disabled(missing) }
            GeometryReader { g in
                if let i = image {
                    let fit = min(g.size.width / i.size.width, g.size.height / i.size.height) * (big ? 2 : 1), w = i.size.width * fit, h = i.size.height * fit
                    ScrollView([.horizontal, .vertical]) {
                        Image(nsImage: i).resizable().interpolation(.high).frame(width: w, height: h).overlay(alignment: .topLeading) {
                            if let s = spot, s.count == 4 { RoundedRectangle(cornerRadius: 5).strokeBorder(Brand.accent, lineWidth: 2.5).frame(width: s[2] * w + 14, height: s[3] * h + 14).offset(x: s[0] * w - 7, y: (1 - s[1] - s[3]) * h - 7) } }
                            .background(.white).clipShape(RoundedRectangle(cornerRadius: 4)).shadow(color: .black.opacity(0.18), radius: 5, y: 2).frame(minWidth: g.size.width, minHeight: g.size.height)
                    }.accessibilityLabel("Picture of \(label) in the original")
                } else if missing { VStack(spacing: 8) { Image(systemName: "questionmark.folder").font(.system(size: 30, weight: .light)); Text("The original PDF has moved, so Digby can't show the page. Everything else still works.").font(TypeStyle.body).multilineTextAlignment(.center) }.foregroundStyle(.secondary).padding(30).frame(maxWidth: .infinity, maxHeight: .infinity) }
                else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
        }.padding(14)
        .task(id: "\(file)#\(sheet)") { missing = false; let i = await PageImages.shared.image(file, sheet); if Task.isCancelled { return }; image = i; missing = i == nil }
    }
}
