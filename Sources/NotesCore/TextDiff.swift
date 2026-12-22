import Foundation

/// What was added and removed between two versions of a text.
public enum TextDiff {
    public enum Change: Equatable, Sendable { case same, added, removed }
    public struct Piece: Equatable, Sendable {
        public let text: String, change: Change
    }
    /// One line. A changed line has pieces of every kind, a whole new or removed one only its own.
    public struct Line: Equatable, Sendable, Identifiable {
        public let id: Int, change: Change?, pieces: [Piece]
        /// Nil for a line in which only some words changed.
        public var isChanged: Bool { change != .same }
    }

    public static func compare(_ old: String, _ new: String) -> [Line] {
        var out: [Line] = []
        func add(_ change: Change?, _ pieces: [Piece]) { out.append(Line(id: out.count, change: change, pieces: pieces)) }
        func whole(_ s: String, _ c: Change) { add(c, [Piece(text: s, change: c)]) }
        for step in steps(lines(old), lines(new)) {
            switch step {
            case .same(let s): whole(s, .same)
            case .changed(let gone, let came):
                // Lines that were edited sit next to their old text. Lines with little in common are shown apart.
                var rest = came[...]
                for g in gone {
                    guard let c = rest.first(where: { !g.isEmpty && !$0.isEmpty && similarity(g, $0) >= 0.4 }) else { whole(g, .removed); continue }
                    while let first = rest.first, first != c { whole(first, .added); rest = rest.dropFirst() }
                    rest = rest.dropFirst()
                    add(nil, words(g, c))
                }
                for c in rest { whole(c, .added) }
            }
        }
        return out
    }

    /// How many lines came, went and were edited.
    static func lineCounts(_ old: String, _ new: String) -> (added: Int, removed: Int, edited: Int) {
        compare(old, new).reduce(into: (0, 0, 0)) { n, l in
            switch l.change { case .added: n.0 += 1; case .removed: n.1 += 1; case nil: n.2 += 1; case .same: break }
        }
    }

    private static func lines(_ s: String) -> [String] { s.isEmpty ? [] : s.components(separatedBy: "\n") }

    private static func words(_ old: String, _ new: String) -> [Piece] {
        var out: [Piece] = []
        func add(_ parts: [String], _ c: Change) { if !parts.isEmpty { out.append(Piece(text: parts.joined(), change: c)) } }
        var same: [String] = []
        for step in steps(tokens(old), tokens(new)) {
            switch step {
            case .same(let s): same.append(s)
            case .changed(let gone, let came): add(same, .same); same = []; add(gone, .removed); add(came, .added)
            }
        }
        add(same, .same)
        return out
    }

    /// Words, and everything between them one sign at a time.
    private static func tokens(_ s: String) -> [String] {
        var out: [String] = [], word = ""
        for c in s {
            if c.isLetter || c.isNumber { word.append(c); continue }
            if !word.isEmpty { out.append(word); word = "" }
            out.append(String(c))
        }
        return word.isEmpty ? out : out + [word]
    }

    /// 0 to 1: how much of the words two lines share.
    private static func similarity(_ a: String, _ b: String) -> Double {
        func bag(_ s: String) -> [String: Int] { tokens(s.lowercased()).filter { $0 != " " }.reduce(into: [:]) { $0[$1, default: 0] += 1 } }
        let x = bag(a), y = bag(b), shared = x.reduce(0) { $0 + min($1.value, y[$1.key] ?? 0) }
        return Double(2 * shared) / Double(max(x.values.reduce(0, +) + y.values.reduce(0, +), 1))
    }

    private enum Step { case same(String), changed([String], [String]) }

    private static func steps(_ a: [String], _ b: [String]) -> [Step] {
        // The start and end are usually the same. Only the middle needs work.
        var head = 0, tail = 0
        while head < a.count, head < b.count, a[head] == b[head] { head += 1 }
        while tail < a.count - head, tail < b.count - head, a[a.count - 1 - tail] == b[b.count - 1 - tail] { tail += 1 }
        let x = Array(a[head..<(a.count - tail)]), y = Array(b[head..<(b.count - tail)])
        var out = a[..<head].map(Step.same)
        if x.isEmpty || y.isEmpty || x.count * y.count > 25_000_000 {
            // Two huge texts with nothing in common in the middle: show it as replaced instead of making the user wait.
            if !x.isEmpty || !y.isEmpty { out.append(.changed(x, y)) }
        } else {
            let d = y.difference(from: x)
            var gone = Set<Int>(), came = Set<Int>()
            for c in d { switch c { case .remove(let i, _, _): gone.insert(i); case .insert(let i, _, _): came.insert(i) } }
            var i = 0, j = 0
            while i < x.count || j < y.count {
                var g: [String] = [], c: [String] = []
                while gone.contains(i) { g.append(x[i]); i += 1 }
                while came.contains(j) { c.append(y[j]); j += 1 }
                if !g.isEmpty || !c.isEmpty { out.append(.changed(g, c)) } else { out.append(.same(x[i])); i += 1; j += 1 }
            }
        }
        return out + a[(a.count - tail)...].map(Step.same)
    }
}
