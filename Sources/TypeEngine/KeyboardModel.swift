#if os(WASI)
import FoundationEssentials // keeps the web build small; nothing here needs more
#else
import Foundation
#endif

/// Costs of single typing errors, roughly in "edits". Cheaper means more likely to be a slip of the fingers.
struct KeyboardModel {
    /// A swap of two neighbouring letters.
    let transposition: Float
    /// A wrong or stray first letter costs this many times more: people rarely miss the start of a word.
    let firstLetterMultiplier: Float
    /// A letter typed too early: the cost of that stray key in the middle of a word, at its start, and how
    /// many letters ahead its real place may be.
    static var early: Float = ProcessInfo.processInfo.environment["SANDALPHON_EARLY"].flatMap(Float.init) ?? 0.6
    static var earlyFirst: Float = ProcessInfo.processInfo.environment["SANDALPHON_EARLY_FIRST"].flatMap(Float.init) ?? 0.84
    /// The longest word it is looked for in. In a longer one a repeated letter a few places on is ordinary
    /// spelling ("alate", "preprint").
    static let earlyMax = 4
    static var earlyReach: Int = ProcessInfo.processInfo.environment["SANDALPHON_EARLY_REACH"].flatMap(Int.init) ?? 3

    /// sub[intended * 27 + typed]
    let sub: [Float]
    let adjacent: [Bool]
    /// Leaving out an intended letter, `omitTable[kind * 27 + letter]`: first letter of the word, one of a
    /// double, anywhere else, and last letter of the word.
    let omitTable: [Float]
    static let omitFirst = 0, omitDouble = alphabetSize, omitOther = 2 * alphabetSize, omitLast = 3 * alphabetSize
    /// A stray typed letter, `extraTable[kind * 27 + letter]`: the letter before typed twice, a key next to
    /// the letter before or after, and anything else.
    let extraTable: [Float]
    /// How far the search looks, by length of the typed word: 0-1, 2, 3, 4, 5-6, 7-8, 9-11 and 12 or more letters.
    /// Two letters reach far enough to find "the" for "te"; whether to use it is decided with context.
    let reach: [Float]
    static let handSetReach: [Float] = [0.6, 0.95, 0.95, 1.1, 1.5, 1.9, 2.4, 2.4]
    /// The learned costs make a left-out letter about half as dear, so the same reach would take in three
    /// of them where it took one, and the search would be twice as slow for nothing. Tuned with the costs.
    /// The longest words keep theirs: they are rare, and they are the ones typed with three slips at once.
    /// Four letters reach further: more near words found means fewer certain enough to change outright, and with
    /// the language data and limits of #39 and #43, 1.0 instead of 0.9 left 342 correct words damaged on the
    /// development sentences instead of 499, fixing slightly more; 1.15 then found more of the extra or left-out
    /// first letters ("athe", "eed") with no more wrong changes or damage (and one more lowercase name, "kylo",
    /// changed). Two and three letters reach just far enough
    /// for a neighbouring key on the common letters ("bht", "but"), which the word before can then support.
    static let learnedReach: [Float] = [0.5, 0.78, 0.78, 1.15, 1.2, 1.5, 2.05, 2.4]
    /// True when the costs came from `typing_costs.txt`.
    let learned: Bool

    /// The built-in costs, set by hand.
    init() {
        let rows: [(String, Float)] = [("qwertyuiop", 0), ("asdfghjkl", 0.25), ("zxcvbnm", 0.75)]
        var pos = [(x: Float, y: Float)](repeating: (-10, -10), count: alphabetSize)
        for (r, row) in rows.enumerated() {
            for (i, ch) in row.0.utf8.enumerated() {
                pos[Int(ch - 97)] = (Float(i) + row.1, Float(r))
            }
        }
        pos[Int(apostropheCode)] = (10.25, 1) // right of ; on the home row
        let vowels: Set<UInt8> = [0, 4, 8, 14, 20]
        var sub = [Float](repeating: 1, count: alphabetSize * alphabetSize)
        var adj = [Bool](repeating: false, count: alphabetSize * alphabetSize)
        for a in 0..<alphabetSize {
            for b in 0..<alphabetSize where a != b {
                let dx = pos[a].x - pos[b].x, dy = pos[a].y - pos[b].y
                let d = (dx * dx + dy * dy).squareRoot()
                if d < 1.3 {
                    adj[a * alphabetSize + b] = true
                    sub[a * alphabetSize + b] = 0.55
                } else if vowels.contains(UInt8(a)) && vowels.contains(UInt8(b)) {
                    sub[a * alphabetSize + b] = 0.75
                }
            }
            sub[a * alphabetSize + a] = 0
        }
        self.sub = sub
        self.adjacent = adj
        transposition = ProcessInfo.processInfo.environment["SANDALPHON_TRANS"].flatMap(Float.init) ?? 0.5
        firstLetterMultiplier = 1.4
        let n = alphabetSize, apostrophe = Int(apostropheCode)
        var omit = [Float](repeating: 0.9, count: n) + [Float](repeating: 0.5, count: n) + [Float](repeating: 0.9, count: 2 * n)
        for i in 0..<n { omit[i] *= firstLetterMultiplier }
        for kind in 0..<4 { omit[kind * n + apostrophe] = 0.1 }
        omitTable = omit
        extraTable = [Float](repeating: 0.45, count: n) + [Float](repeating: 0.7, count: n) + [Float](repeating: 0.95, count: n)
        reach = KeyboardModel.handSetReach
        learned = false
    }

    /// Costs learned from real typing (`typing_costs.txt`, written by `scripts/learn_error_costs.py`) when the
    /// data folder has them, and the built-in ones when it does not or the file is not complete.
    init(dataDirectory: URL) {
        let base = KeyboardModel()
        guard let text = try? String(contentsOf: dataDirectory.appendingPathComponent("typing_costs.txt"), encoding: .utf8) else {
            self = base
            return
        }
        let n = alphabetSize
        var sub = base.sub, omit = base.omitTable, extra = base.extraTable
        var transposition = base.transposition, first = base.firstLetterMultiplier
        var subRows = 0, omitRows = 0
        let omitKinds = ["first": 0, "double": 1, "other": 2, "last": 3], extraKinds = ["double": 0, "adjacent": 1, "other": 2]
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: " ")
            guard let name = parts.first else { continue }
            let numbers = parts.dropFirst(2).compactMap { Float($0) }
            if name == "transposition", parts.count == 2, let v = Float(parts[1]) { transposition = v }
            else if name == "first_letter", parts.count == 2, let v = Float(parts[1]) { first = v }
            else if parts.count == n + 2, numbers.count == n {
                let key = String(parts[1])
                if name == "sub", let a = encode(key), a.count == 1 {
                    for b in 0..<n where b != Int(a[0]) { sub[Int(a[0]) * n + b] = numbers[b] }
                    subRows += 1
                } else if name == "omit", let kind = omitKinds[key] {
                    for c in 0..<n { omit[kind * n + c] = numbers[c] }
                    omitRows += 1
                } else if name == "extra", let kind = extraKinds[key] {
                    for c in 0..<n { extra[kind * n + c] = numbers[c] }
                }
            }
        }
        // Half a table would be worse than either whole one. (Stray keys are optional: the file leaves them out.)
        guard subRows == n, omitRows == 4 else {
            self = base
            return
        }
        self.sub = sub
        self.adjacent = base.adjacent
        self.omitTable = omit
        self.extraTable = extra
        self.transposition = transposition
        self.firstLetterMultiplier = first
        self.reach = KeyboardModel.learnedReach
        self.learned = true
    }

    @inline(__always) func isAdjacent(_ a: UInt8, _ b: UInt8) -> Bool {
        adjacent[Int(a) * alphabetSize + Int(b)]
    }

    /// Cost of each typed character being a stray extra keypress.
    func extraCosts(_ t: [UInt8], early: Bool = false) -> [Float] {
        var out = [Float](repeating: 0, count: t.count)
        for j in 0..<t.count {
            var kind = 2
            if j > 0 && t[j] == t[j - 1] {
                kind = 0
            } else if (j > 0 && isAdjacent(t[j], t[j - 1])) || (j + 1 < t.count && isAdjacent(t[j], t[j + 1])) {
                kind = 1
            }
            out[j] = extraTable[kind * alphabetSize + Int(t[j])]
            if j == 0 { out[j] *= firstLetterMultiplier }
            // A letter typed too early: the finger for a letter that is coming up gets there first ("ihim").
            let ahead = (j + 2 < t.count && t[j] == t[j + 2]) || (KeyboardModel.earlyReach >= 3 && j + 3 < t.count && t[j] == t[j + 3])
            // Letters taking turns ("uhuh", "ahaha") are meant.
            let turns = (j + 3 < t.count && t[j] == t[j + 2] && t[j + 1] == t[j + 3]) || (j > 0 && j + 2 < t.count && t[j] == t[j + 2] && t[j - 1] == t[j + 1])
            if early, t.count <= KeyboardModel.earlyMax, ahead, !turns, (j == 0 || t[j] != t[j - 1]), j + 1 < t.count, t[j] != t[j + 1] {
                let c = j == 0 ? KeyboardModel.earlyFirst : KeyboardModel.early
                if c < out[j] { out[j] = c }
            }
        }
        return out
    }

    /// Whether `t` holds a key that `extraCosts` would take for a letter typed too early.
    func typedEarly(_ t: [UInt8]) -> Bool {
        let plain = extraCosts(t), early = extraCosts(t, early: true)
        return zip(plain, early).contains { $0 != $1 }
    }

    /// Largest total cost we are willing to consider for a typed word of this length.
    func maxCost(length n: Int) -> Float {
        reach[n <= 1 ? 0 : n <= 4 ? n - 1 : n <= 6 ? 4 : n <= 8 ? 5 : n <= 11 ? 6 : 7]
    }
}
