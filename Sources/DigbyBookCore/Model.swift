import Foundation

/// A plain-English failure: what went wrong, and what to do about it.
public struct BookError: Error, CustomStringConvertible {
    public let title: String, advice: String
    public init(_ title: String, _ advice: String) { self.title = title; self.advice = advice }
    public var description: String { "\(title) \(advice)" }
}

/// One piece of a book, in reading order. Text is Markdown, with note references still held as tokens (see `Token`).
public enum Block {
    case heading(Int, String)
    case para(String)
    case item(String, depth: Int, number: Int?)
    case quote(String)
    case code(String)
    case table([[String]])
    case image(name: String, alt: String, caption: String)
    case page(String, machineRead: Bool)
    case rule

    var text: String {
        switch self {
        case .heading(_, let t), .para(let t), .quote(let t), .code(let t): return t
        case .item(let t, _, _): return t
        case .table(let r): return r.map { $0.joined(separator: " ") }.joined(separator: " ")
        case .image(_, _, let c): return c
        case .page, .rule: return ""
        }
    }
    func mapText(_ f: (String) -> String) -> Block {
        switch self {
        case .heading(let l, let t): return .heading(l, f(t))
        case .para(let t): return .para(f(t))
        case .item(let t, let d, let n): return .item(f(t), depth: d, number: n)
        case .quote(let t): return .quote(f(t))
        case .table(let r): return .table(r.map { $0.map(f) })
        case .image(let n, let a, let c): return .image(name: n, alt: a, caption: f(c))
        case .code, .page, .rule: return self
        }
    }
    var isHeading: Bool { if case .heading = self { return true }; return false }
}

public struct Node {
    public var block: Block
    public var anchors: [String] = []
    public init(_ b: Block, _ a: [String] = []) { block = b; anchors = a }
}

/// Private-use characters that stand for links and notes until chapters are known.
enum Token {
    static let linkOpen = "\u{E000}", linkMid = "\u{E001}", linkClose = "\u{E002}"
    static let noteOpen = "\u{E003}", noteClose = "\u{E004}"
    static func note(_ key: Int) -> String { "\(noteOpen)\(key)\(noteClose)" }
}

public struct Note { var label: String; var text: String }
public struct TocEntry { var title: String; var node: Int; var level: Int }

/// What a reader produces: the whole book in order, before it is divided into chapters.
public struct Draft {
    public var title = "", authors: [String] = [], language = "", year = ""
    public var format = ""
    public var nodes: [Node] = []
    public var notes: [Int: Note] = [:]
    public var toc: [TocEntry] = []
    public var images: [String: Data] = [:]
    public var warnings: [String] = []
    public var facts: [String] = []
    public var pageCount: Int? = nil
    public var hasPrintedPages = false
    public var pageLabels: [String] = []   // the page number printed on each page of a PDF
    public var noisy = false           // mostly scanned: type sizes, and so headings, are guesses
    public var rawMarkdown = false      // the source was already Markdown: pass it through
    public init() {}
}

public struct Chapter { public var title: String; public var blocks: [Block]; public var notes: [(String, String)] = []; public var pages: (String, String)? = nil }

public struct Book {
    public var draft: Draft
    public var chapters: [Chapter]
    public var machineText: [String: String] = [:]
}

public struct Report: Codable {
    public var title = "", author = "", source = "", format = "", folder = ""
    public var chapters = 0, pictures = 0, picturesWithText = 0, notes = 0, words = 0
    public var pages: Int? = nil
    public var warnings: [String] = [], facts: [String] = []
    public var headline: String {
        func n(_ c: Int, _ s: String) -> String { "\(c.formatted(.number.locale(Locale(identifier: "en_GB")))) \(s)\(c == 1 ? "" : "s")" }
        var p = [n(chapters, "chapter"), n(words, "word")]
        if pictures > 0 { p.append(n(pictures, "picture")) }
        if notes > 0 { p.append(n(notes, "note")) }
        return p.joined(separator: ", ") + ". " + (warnings.isEmpty ? "Nothing to check." : "\(n(warnings.count, "thing")) to check.")
    }
}

extension String {
    func replacing(_ pattern: String, _ with: String, _ o: NSRegularExpression.Options = []) -> String {
        Rx.get(pattern, o).stringByReplacingMatches(in: self, range: NSRange(startIndex..., in: self), withTemplate: with)
    }
    func matches(_ pattern: String) -> Bool { Rx.get(pattern).firstMatch(in: self, range: NSRange(startIndex..., in: self)) != nil }
    func groups(_ pattern: String) -> [[String]] {
        let s = self as NSString
        return Rx.get(pattern).matches(in: self, range: NSRange(location: 0, length: s.length)).map { m in
            (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : s.substring(with: m.range(at: $0)) } }
    }
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Letters and digits only, lower case: used to compare text without caring about spacing or punctuation.
    var skeleton: String {
        var out = String.UnicodeScalarView()
        for u in precomposedStringWithCompatibilityMapping.lowercased().unicodeScalars where CharacterSet.alphanumerics.contains(u) { out.append(u) }
        return String(out)
    }
    var wordCount: Int { split { $0.isWhitespace }.count }
}

enum Rx {
    private static let lock = NSLock()
    private static var cache: [String: NSRegularExpression] = [:]
    static func get(_ p: String, _ o: NSRegularExpression.Options = []) -> NSRegularExpression {
        lock.lock(); defer { lock.unlock() }
        let k = "\(o.rawValue)|\(p)"
        if let r = cache[k] { return r }
        let r = try! NSRegularExpression(pattern: p, options: o); cache[k] = r; return r
    }
}
