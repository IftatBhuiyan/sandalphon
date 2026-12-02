#if os(WASI)
import FoundationEssentials // keeps the web build small; nothing here needs more
#else
import Foundation
#endif

/// What Sandalphon has learned from this person's typing. Stored locally as JSON, never sent anywhere.
public final class UserModel: Codable {
    /// Word counts (lowercase).
    public var words: [String: Int] = [:]
    /// previous word -> next word -> count
    public var bigrams: [String: [String: Int]] = [:]
    /// "two previous words" -> next word -> count
    public var trigrams: [String: [String: Int]] = [:]
    /// Words whose autocorrection the user undid: never touch these again.
    public var keep: Set<String> = []
    /// How the user capitalises words the lexicon does not know.
    public var casing: [String: String] = [:]

    public var total: Int = 0
    public private(set) var dirty = false

    /// Corrections the user made by hand: a mistyped word -> the word before it and what they changed it to
    /// ("the calendar") -> how many times. Once the same change has been made twice after the same word,
    /// Sandalphon makes it for them there. (The "" entry counts repairs too few to keep, see `persisted`.)
    public var fixes: [String: [String: Int]] = [:]

    enum CodingKeys: String, CodingKey { case words, bigrams, trigrams, keep, casing, total, fixes }

    public init() {}

    /// Files written by earlier versions lack the newer fields, so each is read only if present.
    public required init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        words = try c.decodeIfPresent([String: Int].self, forKey: .words) ?? [:]
        bigrams = try c.decodeIfPresent([String: [String: Int]].self, forKey: .bigrams) ?? [:]
        trigrams = try c.decodeIfPresent([String: [String: Int]].self, forKey: .trigrams) ?? [:]
        keep = try c.decodeIfPresent(Set<String>.self, forKey: .keep) ?? []
        casing = try c.decodeIfPresent([String: String].self, forKey: .casing) ?? [:]
        total = try c.decodeIfPresent(Int.self, forKey: .total) ?? 0
        fixes = try c.decodeIfPresent([String: [String: Int]].self, forKey: .fixes) ?? [:]
    }

    /// The user changed `typed`, which followed `prev`, to `word` by hand.
    func observeFix(typed: String, word: String, after prev: String) {
        guard fixes.count < 5000 || fixes[typed] != nil else { return }
        fixes[typed, default: [:]][prev + " " + word, default: 0] += 1
        dirty = true
    }

    /// What the user has changed `typed` to at least twice after `prev`, and far more often than to anything
    /// else anywhere.
    func personalFix(_ typed: String, after prev: String) -> String? {
        let lead = prev + " "
        guard let options = fixes[typed],
              let best = options.filter({ $0.key.hasPrefix(lead) }).max(by: { $0.value < $1.value }),
              best.value >= 2 else { return nil }
        let others = options.values.reduce(0, +) - best.value
        return best.value >= 2 * max(others, 1) || others == 0 ? String(best.key.dropFirst(lead.count)) : nil
    }

    /// The user undid a fix of `typed`: stop making it.
    func forgetFix(_ typed: String) {
        if fixes.removeValue(forKey: typed) != nil { dirty = true }
    }

    public static func load(from url: URL) -> UserModel {
        guard let data = try? Data(contentsOf: url),
              let model = try? JSONDecoder().decode(UserModel.self, from: data) else { return UserModel() }
        model.sanitize()
        // Files written by older versions kept single uses and were backed up: rewrite them on the next save.
        model.dirty = true
        return model
    }

    /// The largest count kept, so a hand-edited file can never make a later `+= 1` overflow.
    static let countLimit = 1 << 30

    /// Drops impossible counts from a file that may have been edited by hand.
    private func sanitize() {
        func clean(_ table: [String: Int]) -> [String: Int] {
            table.compactMapValues { $0 > 0 ? min($0, Self.countLimit) : nil }
        }
        words = clean(words)
        bigrams = bigrams.compactMapValues { let t = clean($0); return t.isEmpty ? nil : t }
        trigrams = trigrams.compactMapValues { let t = clean($0); return t.isEmpty ? nil : t }
        fixes = fixes.compactMapValues { let t = clean($0); return t.isEmpty ? nil : t }
        total = min(max(total, 0), Self.countLimit)
    }

    /// What is written to disk: only words and phrases used more than once. Something typed a single time, such
    /// as a password in a field that shows it or a recovery phrase, stays in memory for this session and is
    /// never saved.
    func persisted() -> UserModel {
        let copy = UserModel()
        copy.words = words.filter { $0.value > 1 }
        func repeated(_ table: [String: [String: Int]]) -> [String: [String: Int]] {
            table.compactMapValues { next in
                let kept = next.filter { $0.value > 1 }
                return kept.isEmpty ? nil : kept
            }
        }
        copy.bigrams = repeated(bigrams)
        copy.trigrams = repeated(trigrams)
        copy.keep = keep
        // Repairs made once are not saved as words, but how many there were is, so that a typo repaired in
        // several different ways is not later taken to have one clear answer.
        copy.fixes = fixes.compactMapValues { options in
            var kept = options.filter { $0.value > 1 && !$0.key.isEmpty }
            guard !kept.isEmpty else { return nil }
            let others = options.filter { $0.value <= 1 || $0.key.isEmpty }.values.reduce(0, +)
            if others > 0 { kept[""] = others }
            return kept
        }
        copy.casing = casing.filter { copy.words[$0.key] != nil }
        copy.total = copy.words.values.reduce(0, +)
        return copy
    }

    public func save(to url: URL) {
        #if os(WASI)
        return // the web demo keeps nothing
        #else
        takeUnsaved()?.write(to: url)
        #endif
    }

    /// If anything has changed since the last save, a copy of what belongs on disk, to be written with
    /// `write(to:)` on any thread. The model itself is then considered saved. Call on the model's own thread.
    public func takeUnsaved() -> UserModel? {
        guard dirty else { return nil }
        prune()
        dirty = false
        return persisted()
    }

    /// Writes this model to `url`. Slow (encoding and disk), so the app does it off the key thread, on a copy
    /// from `takeUnsaved()`.
    public func write(to url: URL) {
        #if !os(WASI)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        // Kept out of Time Machine, so "Forget Everything" really does forget.
        var file = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
        #endif
    }

    /// Forgets everything learned.
    public func clear() {
        words = [:]; bigrams = [:]; trigrams = [:]; keep = []; casing = [:]; total = 0; fixes = [:]
        dirty = true
    }

    func observe(word: String, context: [String]) {
        guard total < Self.countLimit else { return }
        words[word, default: 0] += 1
        total += 1
        if let prev = context.last {
            bigrams[prev, default: [:]][word, default: 0] += 1
            if context.count >= 2 {
                let key = context[context.count - 2] + " " + prev
                trigrams[key, default: [:]][word, default: 0] += 1
            }
        }
        dirty = true
    }

    /// Takes back one observation (the word turned out to be a slip that was corrected).
    func retract(word: String, context: [String]) {
        func lower(_ table: inout [String: [String: Int]], _ key: String) {
            guard let n = table[key]?[word] else { return }
            if n <= 1 { table[key]?[word] = nil } else { table[key]?[word] = n - 1 }
            if table[key]?.isEmpty == true { table[key] = nil }
        }
        guard let n = words[word] else { return }
        if n <= 1 { words[word] = nil } else { words[word] = n - 1 }
        total = max(0, total - 1)
        if let prev = context.last {
            lower(&bigrams, prev)
            if context.count >= 2 { lower(&trigrams, context[context.count - 2] + " " + prev) }
        }
        dirty = true
    }

    func markKept(_ word: String) {
        keep.insert(word)
        dirty = true
    }

    func count(_ word: String) -> Int { words[word] ?? 0 }

    func bigramCount(_ prev: String, _ word: String) -> Int { bigrams[prev]?[word] ?? 0 }

    func bigramTotal(_ prev: String) -> Int { bigrams[prev]?.values.reduce(0, +) ?? 0 }

    private func prune() {
        func trim(_ table: inout [String: [String: Int]], limit: Int) {
            let size = table.values.reduce(0) { $0 + $1.count }
            guard size > limit else { return }
            for key in table.keys {
                table[key] = table[key]!.filter { $0.value > 1 }
                if table[key]!.isEmpty { table[key] = nil }
            }
        }
        trim(&bigrams, limit: 60_000)
        trim(&trigrams, limit: 60_000)
        if words.count > 40_000 { words = words.filter { $0.value > 1 } }
    }
}
