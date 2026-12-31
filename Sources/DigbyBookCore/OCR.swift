import Vision
import ImageIO
import CoreGraphics

/// Apple's on-device text recognition. Nothing leaves the Mac.
enum OCR {
    struct Line { let text: String, box: CGRect, confidence: Double }   // box: 0…1, origin bottom left
    static func lines(_ im: CGImage) -> [Line] {
        let r = VNRecognizeTextRequest(); r.recognitionLevel = .accurate; r.usesLanguageCorrection = true; r.automaticallyDetectsLanguage = true
        try? VNImageRequestHandler(cgImage: im).perform([r])
        return (r.results ?? []).compactMap { o in o.topCandidates(1).first.map { Line(text: $0.string, box: o.boundingBox, confidence: Double($0.confidence)) } }
    }
    static func image(_ d: Data) -> CGImage? {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 2000, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
    }
    /// Words in a picture, or nil when there's nothing worth keeping.
    static func words(in d: Data) -> String? {
        guard let im = image(d), im.width >= 120, im.height >= 50 else { return nil }
        let l = lines(im).filter { $0.confidence >= 0.4 }; let t = l.map(\.text).joined(separator: " ").replacing("\\s+", " ").trimmed
        return t.wordCount >= 3 ? t : nil
    }
    /// Runs `f` on several items at once, but few enough to keep the Mac responsive.
    static func map<T, R>(_ items: [T], width: Int = 4, _ f: @escaping (T) -> R) -> [R] {
        var out = [R?](repeating: nil, count: items.count); let lock = NSLock(); var next = 0
        DispatchQueue.concurrentPerform(iterations: min(width, max(1, items.count))) { _ in
            while true { lock.lock(); let i = next; next += 1; lock.unlock(); guard i < items.count else { return }
                let r = autoreleasepool { f(items[i]) }; lock.lock(); out[i] = r; lock.unlock() } }
        return out.map { $0! }
    }
}
