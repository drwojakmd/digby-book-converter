import Foundation

extension QuoteChecker {
    /// Finds words or a phrase across all books and marks, best matches first.
    public func search(_ words: String, limit: Int = 200) -> [SearchHit] { find(words, limit: limit).hits }

    /// The same, with how many places matched in all. Words in "quote marks" must appear together; otherwise they may be up to 40 words apart.
    /// Capitals and accents don't matter, and a word also finds its simple plural.
    public func find(_ words: String, limit: Int = 200) -> (hits: [SearchHit], total: Int) {
        let t = words.trimmed, phrase = t.count > 2 && "\"“".contains(t.first!) && "\"”".contains(t.last!)
        let sc = QuoteScanner(full: true, book: false); sc.loose(t); let terms = sc.finish().main.words.map { $0.norm.folding(options: .diacriticInsensitive, locale: nil) }
        guard !terms.isEmpty, limit > 0 else { return ([], 0) }
        func forms(_ s: String) -> [String] { guard !phrase, s.count > 3, s.allSatisfy(\.isLetter) else { return [s] }; var o = [s, s + "s", s + "'s"]; if s.hasSuffix("s"), !s.hasSuffix("ss") { o.append(String(s.dropLast())) }; return o }
        let ids = terms.map { forms($0).map { QuoteScanner.id(Array($0.utf8)) } }, m = terms.count, reach = m == 1 ? 1 : m + 38
        struct Spot { var v: Int, a: Int, z: Int, rank: Int }
        let spots = OCR.map(Array(volumes.indices), width: max(2, ProcessInfo.processInfo.activeProcessorCount - 2)) { vi -> [Spot] in
            let v = self.volumes[vi]; var out: [Spot] = []
            v.ids.withUnsafeBufferPointer { p in
                // Every place any of the words occurs; then the tightest stretch holding them all.
                var at: [(Int, Int)] = []; let flat = ids.enumerated().flatMap { (k, f) in f.map { ($0, k) } }, only = Set(terms).count
                var bits: UInt64 = 0; for (x, _) in flat { bits |= 1 << UInt64(x & 63) }
                for i in 0..<p.count where bits & (1 << UInt64(p[i] & 63)) != 0 { for (x, k) in flat where x == p[i] { at.append((i, k)); break } }
                if m == 1 { for (i, _) in at { out.append(Spot(v: vi, a: i, z: i, rank: p[i] == ids[0][0] ? 0 : 1)) }; return }
                if phrase || m > 1 { for (i, k) in at where k == 0 && i + m <= p.count && (1..<m).allSatisfy({ ids[$0].contains(p[i + $0]) }) { out.append(Spot(v: vi, a: i, z: i + m - 1, rank: (0..<m).allSatisfy { ids[$0][0] == p[i + $0] } ? 0 : 1)) } }
                if phrase { return }
                let whole = out; var last = [Int](repeating: -1, count: m), done = -1, w = 0
                let first = terms.enumerated().map { (i, t) in terms.firstIndex(of: t)! == i ? i : -1 }
                for (i, k) in at { last[k] = i; let have = first.filter { $0 >= 0 }.map { last[$0] }; guard have.count == only, let a = have.min(), a >= 0, i - a < reach, a > done else { continue }
                    if (a...i).contains(where: { p[$0] == 0 }) { continue }
                    while w < whole.count, whole[w].z < a { w += 1 }; done = i; if w < whole.count, whole[w].a <= i { continue }
                    out.append(Spot(v: vi, a: a, z: i, rank: 2 + i - a)) } }
            return out }
        let all = spots.flatMap { $0 }.sorted { ($0.rank, $0.v, $0.a) < ($1.rank, $1.v, $1.a) }, store = TextStore(self)
        // Show each passage once, however often the word is in it.
        var hits: [SearchHit] = [], total = 0, seen = Set<String>(), at = 0; let step = max(64, limit)
        while at < all.count, hits.count < limit { let part = Array(all[at..<min(all.count, at + step)]); at += part.count
            let r = OCR.map(part.indices.map { $0 }, width: 8) { k -> SearchHit? in let s = part[k]; guard let g = store.region(s.v, s.a, s.z + 1), g.words.count > s.z - s.a else { return nil }
                let have = Set(g.words.map { $0.norm.folding(options: .diacriticInsensitive, locale: nil) }); guard terms.allSatisfy({ forms($0).contains { have.contains($0) } }) else { return nil }
                let v = self.volumes[s.v]; return SearchHit(place: g.place(self, 0, s.z - s.a), fromMarks: v.runs[v.run(s.a)].kind == .mark) }
            for (h, s) in zip(r, part) { guard let h else { continue }; if seen.insert("\(s.v)|\(h.fromMarks)|\(h.place.page ?? "")|\(h.place.passage)").inserted { if hits.count < limit { hits.append(h) }; total += 1 } } }
        return (hits, at < all.count ? max(total, all.count) : total)
    }
}
