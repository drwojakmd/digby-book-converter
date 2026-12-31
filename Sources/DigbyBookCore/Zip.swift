import Foundation
import Compression

/// Reads a ZIP archive in memory. Nothing is unpacked to disk, so odd paths inside a book can't write anywhere.
struct ZipFile {
    private struct Entry { let method: Int, packed: Int, size: Int, offset: Int, encrypted: Bool }
    private let d: Data
    private var table: [String: Entry] = [:]
    private(set) var names: [String] = []

    init(_ url: URL) throws {
        d = try Data(contentsOf: url, options: .mappedIfSafe)
        let bad = BookError("Digby couldn't open this file.", "It isn't complete, or it isn't the kind of file its name says. Try downloading or exporting it again.")
        guard d.count > 22 else { throw bad }
        var e = d.count - 22; let stop = max(0, d.count - 65_558)
        while e >= stop, d.u32le(e) != 0x0605_4b50 { e -= 1 }
        guard e >= stop else { throw bad }
        var p = d.u32le(e + 16)
        for _ in 0..<d.u16le(e + 10) {
            guard p + 46 <= d.count, d.u32le(p) == 0x0201_4b50 else { throw bad }
            let n = d.u16le(p + 28), x = d.u16le(p + 30), c = d.u16le(p + 32)
            guard p + 46 + n <= d.count else { throw bad }
            let name = String(decoding: d.sub(p + 46, n), as: UTF8.self)
            if !name.hasSuffix("/") {
                table[name] = Entry(method: d.u16le(p + 10), packed: d.u32le(p + 20), size: d.u32le(p + 24), offset: d.u32le(p + 42), encrypted: d.u16le(p + 8) & 1 == 1)
                names.append(name)
            }
            p += 46 + n + x + c
        }
    }

    func read(_ name: String) -> Data? {
        guard let e = table[name] ?? table.first(where: { $0.key.lowercased() == name.lowercased() })?.value,
              !e.encrypted, e.size < 1 << 30, e.offset + 30 <= d.count else { return nil }
        let start = e.offset + 30 + d.u16le(e.offset + 26) + d.u16le(e.offset + 28)
        guard start + e.packed <= d.count else { return nil }
        let raw = d.sub(start, e.packed)
        if e.method == 0 { return raw }
        guard e.method == 8 else { return nil }
        if e.size == 0 { return Data() }
        var out = Data(count: e.size)
        let n = out.withUnsafeMutableBytes { o in raw.withUnsafeBytes { i in
            compression_decode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, e.size, i.bindMemory(to: UInt8.self).baseAddress!, raw.count, nil, COMPRESSION_ZLIB) } }
        return n == e.size ? out : nil
    }
    func text(_ name: String) -> String? { read(name).map(decodeText) }
}

extension Data {
    /// Bytes from `o`, stopping at the end: damaged files often promise more than they hold.
    func sub(_ o: Int, _ n: Int) -> Data { let a = Swift.min(Swift.max(0, o), count), b = Swift.min(Swift.max(a, a + Swift.max(0, n)), count); return Data(self[(startIndex + a)..<(startIndex + b)]) }
    func at(_ i: Int) -> Int { i >= 0 && i < count ? Int(self[startIndex + i]) : 0 }
    func u16le(_ i: Int) -> Int { at(i) | at(i + 1) << 8 }
    func u32le(_ i: Int) -> Int { u16le(i) | u16le(i + 2) << 16 }
    func u16(_ i: Int) -> Int { at(i) << 8 | at(i + 1) }
    func u32(_ i: Int) -> Int { u16(i) << 16 | u16(i + 2) }
}

/// UTF-8, UTF-16 with a byte-order mark, the encoding the file declares, or Western text as a last resort.
func decodeText(_ d: Data) -> String {
    if d.starts(with: [0xFF, 0xFE]) || d.starts(with: [0xFE, 0xFF]), let s = String(data: d, encoding: .utf16) { return s }
    if let s = String(data: d, encoding: .utf8) { return s.hasPrefix("\u{FEFF}") ? String(s.dropFirst()) : s }
    let head = String(decoding: d.prefix(1024), as: UTF8.self)
    if let n = head.groups("(?:charset|encoding)\\s*=\\s*[\"']?([A-Za-z0-9_-]+)").first?[1] {
        let e = CFStringConvertIANACharSetNameToEncoding(n as CFString)
        if e != kCFStringEncodingInvalidId, let s = String(data: d, encoding: .init(rawValue: CFStringConvertEncodingToNSStringEncoding(e))) { return s }
    }
    return String(data: d, encoding: .windowsCP1252) ?? String(data: d, encoding: .macOSRoman) ?? String(decoding: d, as: UTF8.self)
}
