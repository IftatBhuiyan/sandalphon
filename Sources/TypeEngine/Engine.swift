#if os(WASI)
import FoundationEssentials // keeps the web build small; nothing here needs more
#else
import Foundation
#endif

public struct Suggestion: Equatable {
    /// Text to put in place of the word being typed (or to insert, for a next-word prediction).
    public let text: String
    /// True when this is what pressing space would change the typed word into.
    public let isAutocorrect: Bool

    public init(text: String, isAutocorrect: Bool) {
        self.text = text
        self.isAutocorrect = isAutocorrect
    }
}

struct Candidate {
    let key: String      // lowercase; may contain a space for split corrections
    let display: String  // default written form
    var score: Float     // log probability minus error cost
    var cost: Float
    var p: Float = 0     // probability in context, for completions
}

enum CasePattern {
    case lower, capitalized, upper, mixed

    init(_ s: String) {
        let letters = s.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        let upper = letters.filter { CharacterSet.uppercaseLetters.contains($0) }.count
        if upper == 0 { self = .lower }
        else if upper == letters.count { self = letters.count == 1 ? .capitalized : .upper }
        else if upper == 1, let f = s.unicodeScalars.first, CharacterSet.uppercaseLetters.contains(f) { self = .capitalized }
        else { self = .mixed }
    }

    func apply(to display: String) -> String {
        switch self {
        case .lower, .mixed: return display
        case .capitalized: return display.prefix(1).uppercased() + display.dropFirst()
        case .upper: return display.uppercased()
        }
    }
}

private func env(_ name: String) -> Float? { Experiments.string(name).flatMap(Float.init) }

/// Spelling correction, word completion and next-word prediction.
/// Not thread-safe: call from one queue.
/// Something that reads a sentence and says, for one word of it, how much that word looks typed in place of
/// another: a number above 0 for "probably", below for "probably not", or nil when it cannot say.
public protocol SentenceReader: AnyObject {
    func doubt(words: [String], at index: Int) -> Float?
}

public final class Engine {
    public let lexicon: Lexicon
    public let user: UserModel
    private let keyboard: KeyboardModel

    /// Write names, places and brands with their capitals ("london" -> "London").
    public var capitalizeNames = true
    private var phrases: [String: String] = [:]

    /// How strongly an edit counts against a candidate, in nats per unit of edit cost.
    var alpha: Float = 6.0
    /// Exponent on word probability: below 1 keeps very common words from swallowing everything nearby.
    var gamma: Float = 0.7
    /// How far ahead of the runner-up a correction must be before it is applied without asking.
    var margin: Float = 1.4
    /// Words of four letters or fewer need this much more margin: short typos are the ambiguous ones.
    var shortFactor: Float = 2.0
    /// Three letters or fewer are as likely an acronym as a typo: only swaps and doubled letters are fixed.
    var autoCostTiny: Float = env("SANDALPHON_AUTOCOST_TINY") ?? 0.5
    /// Up to seven letters: one slip of the kind fingers actually make. A substitution between keys that are
    /// nowhere near each other does not qualify, which is what protects "uber" from becoming "user".
    var autoCostShort: Float = env("SANDALPHON_AUTOCOST") ?? 0.96
    var swapFactor: Float = Experiments.string("SANDALPHON_SWAP").flatMap(Float.init) ?? 0.6
    var autoCostLong: Float = env("SANDALPHON_AUTOCOST_LONG") ?? 1.5
    var rareLimit: Float = -13.5
    /// Eight letters or more with several slips at once: allowed this much, plus a little per extra letter,
    /// under the stricter conditions in `decide`. Set SANDALPHON_SEVERAL_SLIPS=0 for the old behaviour.
    var severalSlips: Float = env("SANDALPHON_SEVERAL_SLIPS") ?? 1.9
    var severalSlipsPerLetter: Float = 0.2
    /// Four to seven letters with two slips at once ("wokrrd"), under the same stricter conditions.
    var midSlips: Float = env("SANDALPHON_MID_SLIPS") ?? 1.2
    var acceptModel: AcceptModel?
    var lookBackModel: AcceptModel?
    /// The look-back decision that also has the sentence reader's opinion (`lookback_sentence.txt`), used when
    /// there is a reader.
    var sentenceModel: AcceptModel?
    /// Words left alone for now because their fix was undone: until when (see `leftAlone`). Not saved.
    var held: [String: TimeInterval] = [:]
    /// What has happened to fixes of a word since the app started. Not saved.
    struct Stance { var undos = 0, restores = 0, counted = false }
    var stance: [String: Stance] = [:]
    /// The plain decision again, learned with the candidates from `slips.txt` among its cases. It is used only
    /// beside the reader of sentences: without a reader those candidates are not offered at all, and look-back
    /// decides exactly as `lookback.txt` always has.
    var slipModel: AcceptModel?
    /// Reads the sentence around a word, where the platform has one (Core ML on the Mac).
    public var reader: SentenceReader?
    /// For a real word and another it may have been meant as: the log odds that it was, and the log of how often
    /// the pair was seen (`Data/typed_for.txt`). Pairs not listed take `typedForBase` and 0.
    var typedFor: [UInt64: (odds: Float, seen: Float)] = [:]
    var typedForBase: Float = -4
    /// Real words that real typing shows are typed in place of others ("the" for "that"), however far apart on
    /// the keyboard: for a typed word, the words it has stood for, with the log odds and the log of the count
    /// (`Data/slips.txt`). Look-back considers these beside the words a slip of the keys could explain.
    var slips: [Int32: [(meant: Int32, odds: Float, seen: Float)]] = [:]
    static var lookBackRescue: Float = Experiments.string("SANDALPHON_LB_RESCUE").flatMap(Float.init) ?? 0.85
    static var lookBackVeto: Float = Experiments.string("SANDALPHON_LB_VETO").flatMap(Float.init) ?? 0
    static var nameRescue: Float = Experiments.string("SANDALPHON_NAME_RESCUE").flatMap(Float.init) ?? 0.97
    static var nameRescueAny: Float = Experiments.string("SANDALPHON_NAME_ANY").flatMap(Float.init) ?? 0.99
    static var sentenceRescue: Float = Experiments.string("SANDALPHON_SENTENCE_RESCUE").flatMap(Float.init) ?? 0.94
    /// Below this in the plain look-back decision, the reader of sentences is not asked at all: it costs a few
    /// milliseconds, and it would not carry such a case over the line.
    static var sentenceFloor: Float = Experiments.string("SANDALPHON_SENTENCE_FLOOR").flatMap(Float.init) ?? 0.3
    static let slipCost: Float = 1.5
    static var acceptRescue: Float = Experiments.string("SANDALPHON_RESCUE").flatMap(Float.init) ?? 0.9
    static var acceptVeto: Float = Experiments.string("SANDALPHON_VETO").flatMap(Float.init) ?? 0.5
    var midSlipsFrom: Int = 5
    var midSlipsMargin: Float = 2
    var midSlipsCommon: Float = -12
    /// Two or three letters that are not a word: how far the fix may be when the word before supports it, how
    /// often that pair must have been seen, and how common the fix must be. SANDALPHON_TINY_CTX=0 switches it off.
    var tinyWithContext: Float = env("SANDALPHON_TINY_CTX") ?? 0.95
    var tinyPair: Float = 100
    var tinyCommon: Float = -9
    /// Pseudo-count that keeps rarely seen previous words from producing overconfident bigram estimates.
    private let bigramPrior: Float = 5e7
    private let probFloor: Float = 1e-12

    /// Well-known misspellings that are fixed outright (Data/misspellings.txt).
    private var overrides: [String: String] = ["ill": "I'll"]
    /// "ill" is left alone after these words ("feel ill").
    private let illContexts: Set<String> = [
        "feel", "feeling", "feels", "felt", "was", "is", "am", "are", "were", "be", "been", "being", "very",
        "really", "so", "got", "get", "getting", "fell", "fall", "seriously", "critically", "mentally",
        "terminally", "too", "quite", "looks", "look", "looked", "become", "became", "taken", "of", "the", "no",
    ]
    /// Lexicon words that are always written with a capital.
    private let alwaysCapitalized: Set<String> = [
        "i", "i'm", "i've", "i'll", "i'd", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday",
        "sunday", "january", "february", "april", "june", "july", "september", "october", "november", "december",
    ]

    public convenience init(dataDirectory: URL, user: UserModel = UserModel()) throws {
        try self.init(lexicon: Lexicon(dataDirectory: dataDirectory), dataDirectory: dataDirectory, user: user)
    }

    /// Shares an already loaded lexicon (it is immutable) with a separate user model.
    public init(lexicon: Lexicon, dataDirectory: URL, user: UserModel = UserModel()) throws {
        self.lexicon = lexicon
        self.user = user
        keyboard = KeyboardModel(dataDirectory: dataDirectory)
        // With the learned costs a left-out letter is cheap enough that a short name is often one slip from a
        // common word ("jon", "john"); a slightly lower limit keeps those as typed. Tuned with the costs.
        if keyboard.learned, env("SANDALPHON_AUTOCOST") == nil { autoCostShort = 0.9 }
        // The hand-written list is read last so that it wins over the imported one.
        for name in ["misspellings_wikipedia.txt", "misspellings.txt"] {
            guard let text = try? String(contentsOf: dataDirectory.appendingPathComponent(name), encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") where !line.hasPrefix("#") {
                let parts = line.split(separator: " ", maxSplits: 1)
                if parts.count == 2, parts[0] != parts[1] { overrides[String(parts[0])] = String(parts[1]) }
            }
        }
        if let text = try? String(contentsOf: dataDirectory.appendingPathComponent("phrases.txt"), encoding: .utf8) {
            for line in text.split(separator: "\n") where !line.hasPrefix("#") {
                let parts = line.split(separator: "|")
                if parts.count == 2 { phrases[String(parts[0])] = String(parts[1]) }
            }
        }
        if Experiments.string("SANDALPHON_NO_ACCEPT") == nil {
            acceptModel = AcceptModel(url: dataDirectory.appendingPathComponent("decision.txt"))
            lookBackModel = AcceptModel(url: dataDirectory.appendingPathComponent("lookback.txt"))
            sentenceModel = AcceptModel(url: dataDirectory.appendingPathComponent("lookback_sentence.txt"))
            slipModel = AcceptModel(url: dataDirectory.appendingPathComponent("lookback_slips.txt"))
        }
        // How often one real word is typed for another ("form" for "from"), learned from real typing.
        if let text = try? String(contentsOf: dataDirectory.appendingPathComponent("typed_for.txt"), encoding: .utf8) {
            for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
                let p = line.split(separator: " ")
                if p.count == 2, p[0] == "base", let v = Float(p[1]), v.isFinite { typedForBase = v }
                guard p.count == 4, let a = lexicon.index[String(p[0])], let b = lexicon.index[String(p[1])],
                      let odds = Float(p[2]), let seen = Float(p[3]), odds.isFinite, seen.isFinite else { continue }
                typedFor[Lexicon.key(a, b)] = (odds, seen)
            }
        }
        if let text = try? String(contentsOf: dataDirectory.appendingPathComponent("slips.txt"), encoding: .utf8) {
            for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
                let p = line.split(separator: " ")
                guard p.count == 4, let a = lexicon.index[String(p[0])], let b = lexicon.index[String(p[1])],
                      let n = Float(p[2]), let total = Float(p[3]), n.isFinite, total.isFinite, n > 0, total >= n else { continue }
                slips[a, default: []].append((b, log((n + 1) / (total + 100)), log(1 + n)))
            }
        }
        if let v = Experiments.string("SANDALPHON_ALPHA").flatMap(Float.init) { alpha = v }
        if let v = Experiments.string("SANDALPHON_GAMMA").flatMap(Float.init) { gamma = v }
        if let v = Experiments.string("SANDALPHON_MARGIN").flatMap(Float.init) { margin = v }
        if let v = Experiments.string("SANDALPHON_SHORT").flatMap(Float.init) { shortFactor = v }
        if let v = Experiments.string("SANDALPHON_RARE").flatMap(Float.init) { rareLimit = v }
    }

    // MARK: - Language model

    /// Context resolved once per query so scoring many candidates stays cheap.
    struct Ctx {
        let words: [String]
        let prev: String?
        let b: Int32?      // index of the previous word
        let a: Int32?      // index of the word before that
        let cb: Float      // conversational count of b
        let webSum: Float  // web bigram mass of b, or -1
        let cab: Float     // conversational count of (a, b), or -1
        let userBigramTotal: Int
        let userTrigrams: [String: Int]?
        let userTrigramTotal: Int
    }

    func makeContext(_ words: [String]) -> Ctx {
        let prev = words.last
        let b = prev.flatMap { lexicon.contextIndex($0) }
        let a = words.count >= 2 ? lexicon.contextIndex(words[words.count - 2]) : nil
        var cab: Float = -1
        if let a, let b, let c = lexicon.conv2[Lexicon.key(a, b)] { cab = c }
        let tri = words.count >= 2 && user.total > 0 ? user.trigrams[words[words.count - 2] + " " + prev!] : nil
        return Ctx(words: words, prev: prev, b: b, a: a,
                   cb: b.map { lexicon.convUni[Int($0)] } ?? 0,
                   webSum: b.flatMap { lexicon.bigramSum[$0] } ?? -1,
                   cab: cab,
                   userBigramTotal: prev.map { user.bigramTotal($0) } ?? 0,
                   userTrigrams: tri, userTrigramTotal: tri?.values.reduce(0, +) ?? 0)
    }

    /// P(word | context): interpolated trigram / bigram / unigram, plus what the user has typed before.
    func probability(_ word: String, _ index: Int32?, _ ctx: Ctx) -> Float {
        var p: Float = 0
        if let i = index {
            let pu = lexicon.prob[Int(i)]
            p = pu
            if let b = ctx.b {
                var p2: Float = -1
                if ctx.cb > 0 { p2 = (lexicon.conv2[Lexicon.key(b, i)] ?? 0) / ctx.cb }
                if ctx.webSum >= 0 {
                    let pw = (lexicon.bigram[Lexicon.key(b, i)] ?? 0) / (ctx.webSum + bigramPrior)
                    p2 = p2 < 0 ? pw : 0.65 * p2 + 0.35 * pw
                }
                if p2 >= 0 {
                    let weight = max(ctx.cb, 200)
                    p = (weight * p2 + 100 * pu) / (weight + 100)
                }
                if ctx.cab > 0, let a = ctx.a {
                    let c3 = lexicon.conv3[Lexicon.key3(a, b, i)] ?? 0
                    p = (c3 + 20 * p) / (ctx.cab + 20)
                }
            }
        }
        if user.total > 0 {
            // What the user has typed before counts, but only once it has been seen more than once: a single
            // occurrence (possibly the very slip being judged) is not evidence of a habit.
            let uc = user.count(word)
            if uc > 1 {
                p += 0.15 * Float(uc - 1) / Float(user.total + 300)
                if let prev = ctx.prev {
                    let bc = user.bigramCount(prev, word)
                    if bc > 1 { p += 0.5 * Float(bc - 1) / Float(ctx.userBigramTotal + 3) }
                    if let tc = ctx.userTrigrams?[word], tc > 1 { p += 0.6 * Float(tc - 1) / Float(ctx.userTrigramTotal + 2) }
                }
            }
        }
        return max(p, probFloor)
    }

    func probability(_ word: String, context: [String]) -> Float {
        probability(word, lexicon.index[word], makeContext(context))
    }

    /// A word we should not try to correct.
    public func isKnown(_ lower: String) -> Bool {
        lexicon.contains(lower) || user.keep.contains(lower) || user.count(lower) >= 3
    }

    private func display(for key: String) -> String {
        if let i = lexicon.index[key] { return lexicon.displayForm(i) }
        return user.casing[key] ?? key
    }

    // MARK: - Fuzzy search

    private struct Match { let node: Int32; let word: Int32; let cost: Float }

    /// Walks the trie computing a weighted Damerau-Levenshtein distance between each vocabulary word
    /// (what was meant) and `t` (what was typed). In prefix mode, matches trie prefixes instead of whole words.
    private func fuzzy(_ t: [UInt8], maxCost: Float, prefixMode: Bool, early: Bool = false) -> [Match] {
        let n = t.count
        guard n > 0 else { return [] }
        let lex = lexicon
        let width = n + 1
        let maxDepth = n + 3
        // Hot loop: a raw buffer and local copies avoid a uniqueness check on every write and a class or
        // global read on every node.
        let rows = UnsafeMutableBufferPointer<Float>.allocate(capacity: (maxDepth + 1) * width)
        rows.initialize(repeating: 0)
        defer { rows.deallocate() }
        let tChar = lex.tChar, tFirst = lex.tFirst, tNext = lex.tNext, tWord = lex.tWord
        let transposition = keyboard.transposition, firstLetter = keyboard.firstLetterMultiplier
        let extra = keyboard.extraCosts(t, early: early)
        for j in 1...n { rows[j] = rows[j - 1] + extra[j - 1] }
        var out: [Match] = []
        let sub = keyboard.sub, omitTable = keyboard.omitTable

        func visit(_ node: Int32, _ d: Int, _ parent: UInt8, _ parentMin: Float) {
            let c = tChar[Int(node)]
            let cur = d * width, prev = (d - 1) * width
            let omit = omitTable[(d == 1 ? KeyboardModel.omitFirst : c == parent ? KeyboardModel.omitDouble : KeyboardModel.omitOther) + Int(c)]
            rows[cur] = rows[prev] + omit
            var minV = rows[cur]
            for j in 1...n {
                let tc = t[j - 1]
                var s = sub[Int(c) * alphabetSize + Int(tc)]
                if d == 1 && j == 1 { s *= firstLetter }
                var v = rows[prev + j - 1] + s
                let del = rows[prev + j] + omit
                if del < v { v = del }
                let ins = rows[cur + j - 1] + extra[j - 1]
                if ins < v { v = ins }
                if d >= 2 && j >= 2 && c == t[j - 2] && parent == tc && c != parent {
                    let tr = rows[(d - 2) * width + j - 2] + transposition
                    if tr < v { v = tr }
                }
                rows[cur + j] = v
                if v < minV { minV = v }
            }
            // A transposition can reach back to the row above, so that row must be hopeless too.
            var total = rows[cur + n]
            if !prefixMode && d >= 2 {
                // Everything typed, and only the word's last letter left out.
                let short = rows[prev + n] + omitTable[KeyboardModel.omitLast + Int(c)]
                if short < total { total = short }
            }
            if minV > maxCost && parentMin + transposition > maxCost && total > maxCost { return }
            if total <= maxCost {
                if prefixMode {
                    if d >= n - 1 { out.append(Match(node: node, word: -1, cost: total)) }
                } else if tWord[Int(node)] >= 0 {
                    out.append(Match(node: node, word: tWord[Int(node)], cost: total))
                }
            }
            guard d < maxDepth else { return }
            var child = tFirst[Int(node)]
            while child >= 0 {
                visit(child, d + 1, c, minV)
                child = tNext[Int(child)]
            }
        }

        var child = tFirst[0]
        while child >= 0 {
            visit(child, 1, 255, 0)
            child = tNext[Int(child)]
        }
        return out
    }

    // MARK: - Corrections

    /// Ranked corrections for a finished word, best first. Does not include the typed word itself.
    func corrections(lower: String, t: [UInt8], ctx: Ctx, early: Bool = false) -> [Candidate] {
        let n = t.count
        var out: [Candidate] = []
        for m in fuzzy(t, maxCost: keyboard.maxCost(length: n), prefixMode: false, early: early) {
            let w = lexicon.words[Int(m.word)]
            if w == lower { continue }
            let score = gamma * log(probability(w, m.word, ctx)) - alpha * m.cost
            out.append(Candidate(key: w, display: lexicon.displayForm(m.word), score: score, cost: m.cost))
        }
        // A missing space: "thankyou" -> "thank you". Needs both halves to be words that are seen together.
        if n >= 4, !lower.contains("'") {
            let utf8 = Array(lower.utf8)
            for i in 1..<(n - 1) {
                let left = String(decoding: utf8[0..<i], as: UTF8.self)
                let right = String(decoding: utf8[i...], as: UTF8.self)
                // Both halves must be real, substantial words; short fragments ("tom or") are coincidences.
                guard left.count >= 3, right.count >= 3,
                      let li = lexicon.index[left], let ri = lexicon.index[right] else { continue }
                var pair: Float = 0
                if let c = lexicon.conv2[Lexicon.key(li, ri)], lexicon.convUni[Int(li)] > 0 {
                    pair = c / lexicon.convUni[Int(li)]
                }
                if let c = lexicon.bigram[Lexicon.key(li, ri)], let sum = lexicon.bigramSum[li] {
                    pair = max(pair, c / (sum + bigramPrior))
                }
                guard pair > 0.004 else { continue }
                let p = probability(left, li, ctx) * pair
                let cost: Float = 0.8
                out.append(Candidate(key: left + " " + right,
                                     display: lexicon.displayForm(li) + " " + lexicon.displayForm(ri),
                                     score: gamma * log(max(p, probFloor)) - alpha * cost, cost: cost))
            }
        }
        out.sort { $0.score > $1.score }
        return out
    }

    /// Decides whether `typed` should be replaced outright. `cands` receives the ranked corrections if they
    /// were computed along the way, so callers do not search twice.
    private func decide(typed: String, lower: String, t: [UInt8], pattern: CasePattern, ctx: Ctx,
                        cands: inout [Candidate]?, ownFixes: Bool = true) -> String? {
        if pattern == .upper { return nil }
        if leftAlone(lower) { return nil }
        if pattern == .mixed { return shiftHeld(typed: typed, lower: lower, t: t, ctx: ctx) }
        if let fixed = overrides[lower] {
            if lower == "ill" {
                guard let prev = ctx.prev, prev != Lexicon.startToken, !illContexts.contains(prev) else { return nil }
            }
            return differing(pattern.apply(to: fixed), from: typed)
        }
        // "mr smith", "dr patel": the word after a title is a surname.
        let afterTitle = capitalizeNames && pattern == .lower && t.count >= 3 && ctx.prev.map(Engine.titles.contains) == true
        if let i = lexicon.index[lower] {
            if alwaysCapitalized.contains(lower) || (capitalizeNames && pattern == .lower && lexicon.autoCap.contains(i)) {
                return differing(pattern.apply(to: lexicon.displayForm(i)), from: typed)
            }
            // A known word is only taken for a surname when that pairing is actually seen ("mr brown", not "dr said").
            if afterTitle, let p = ctx.prev.flatMap({ lexicon.index[$0] }), !Engine.notSurnames.contains(lower),
               Engine.alwaysNamed.contains(ctx.prev ?? "") || lexicon.conv2[Lexicon.key(p, i)] != nil
                || lexicon.logP[Int(i)] < -13.5 {
                return differing(CasePattern.capitalized.apply(to: lower), from: typed)
            }
            return nil
        }
        if user.count(lower) >= 3 { return nil }
        // A single letter is a label, an initial or a variable; there is nothing to correct it to.
        if t.count < 2 { return nil }
        // The possessive of a word we know ("the dog's bowl") is fine as it stands.
        if lower.hasSuffix("'s"), isKnown(String(lower.dropLast(2))) { return nil }
        if afterTitle { return differing(CasePattern.capitalized.apply(to: lower), from: typed) }
        // A capitalised unknown word in the middle of a sentence is almost always a name: the rules leave it alone.
        // Only what was learned from real typing may change it, and only when it is surer than for other words
        // ("Standford", "Novemeber"; never "Kevyn").
        if pattern == .capitalized, let prev = ctx.prev, prev != Lexicon.startToken {
            if lexicon.names.contains(lower) { return nil }
            guard let model = acceptModel, user.count(lower) == 0, user.fixes[lower] == nil else { return nil }
            let list = corrections(lower: lower, t: t, ctx: ctx)
            // (To a word that is itself written with a capital; to any other only when surer still: "Hsi" is not "His".)
            guard let best = list.first, !blocked(best.key), !lower.hasPrefix(best.key) else { return nil }
            let sure = model.probability(evidence(typed: typed, lower: lower, t: t, ctx: ctx, list: list))
            // ("I'm" is written with a capital and is no name.)
            let proper = best.display != best.key && best.display.lowercased() == best.key && !best.key.contains("'") && best.key != "i"
            guard sure >= (proper ? Engine.nameRescue : Engine.nameRescueAny) else { return nil }
            return differing(pattern.apply(to: best.display), from: typed)
        }
        // A change this person has made by hand at least twice ("improt" -> "import") is made for them, written
        // the way that word is written ("mnodya" -> "Monday"). Only after the word it was made after, never to a
        // word typed with a capital, and only while they have not left the word standing as their own: "rsync"
        // repaired to "sync" in one place is still rsync in another.
        if ownFixes, pattern == .lower, user.count(lower) <= (user.rejected[lower] ?? 0), let prev = ctx.prev,
           let own = user.personalFix(lower, after: prev),
           !Engine.neverSubstitute.contains(own) {
            let shown = lexicon.index[own].map { lexicon.displayForm($0) } ?? own
            return differing(pattern.apply(to: shown), from: typed)
        }

        // A name may resemble another name. Leave the choice to suggestions or a personal repair.
        if lexicon.names.contains(lower) { return nil }
        let ruled = judge(typed: typed, lower: lower, t: t, pattern: pattern, ctx: ctx, early: false, cands: &cands)
        // What was learned from real typing has a say next to the rules: a correction they hold back is made when
        // it is nearly certain to be right, and one they would make is held back when it is more likely wrong.
        if let model = acceptModel, t.count >= 2, let list = cands, let best = list.first, !blocked(best.key) {
            let sure = model.probability(evidence(typed: typed, lower: lower, t: t, ctx: ctx, list: list))
            let top = differing(pattern.apply(to: best.display), from: typed)
            if let fix = ruled {
                if fix == top, sure < Engine.acceptVeto { return nil }
            } else if sure >= Engine.acceptRescue, user.count(lower) == 0, // not a word they have left standing
                      user.fixes[lower] == nil, // nor one they repair by hand: their own repairs decide that
                      !(t.count >= 4 && t[0] != t[1] && (2..<t.count).allSatisfy({ t[$0] == t[$0 - 2] })), // "uhuh"
                      !lower.hasPrefix(best.key) { // nor a word with an ending of its own ("oughta", "mikey"): the rules judge those
                return top
            }
        }
        if let fix = ruled { return fix }
        // A letter typed too early ("ihim", "ethe") is a second reading, tried only when the ordinary one finds
        // nothing to fix: it may add a correction, never change one ("ucut" stays "uncut").
        guard t.count <= KeyboardModel.earlyMax, keyboard.typedEarly(t) else { return nil }
        // (If this reading is turned down too, the suggestions stay those of the ordinary one.)
        var second: [Candidate]?
        guard let fix = judge(typed: typed, lower: lower, t: t, pattern: pattern, ctx: ctx, early: true, cands: &second) else { return nil }
        cands = second
        return fix
    }

    /// A correction that must never be made by itself: one of the words it would write is on the list.
    private func blocked(_ key: String) -> Bool {
        Engine.neverSubstitute.contains(key) || key.split(separator: " ").contains { Engine.neverSubstitute.contains(String($0)) }
    }

    /// The best correction for a word that is not a word, if it is certain enough to make outright.
    private func judge(typed: String, lower: String, t: [UInt8], pattern: CasePattern, ctx: Ctx, early: Bool,
                       cands: inout [Candidate]?) -> String? {
        let list = corrections(lower: lower, t: t, ctx: ctx, early: early)
        cands = list
        guard let best = list.first, !Engine.neverSubstitute.contains(best.key) else { return nil }
        // Two letters taking turns ("uhuh", "ahaha") are meant. (The learned cost of a stray first key is low enough
        // to read "uhuh" as "huh".)
        if t.count >= 4, t[0] != t[1], (2..<t.count).allSatisfy({ t[$0] == t[$0 - 2] }) { return nil }
        // Changing a word outright takes more certainty than suggesting: about one real slip for ordinary
        // words, and only a trivial slip if the replacement is itself an uncommon word. This is what keeps
        // names and jargon ("priya") from being turned into the nearest dictionary word ("pray").
        let usual = t.count <= 3 ? autoCostTiny : (t.count <= 7 ? autoCostShort : autoCostLong)
        // A long word typed fast can hold two or three slips at once ("unibveraiyt"). That much damage is
        // accepted only when no other word comes close, and when the letters as typed could not be a word
        // at all: a rare but real word ("abiogenesis") is made of ordinary letter runs, a slip is not.
        // (The search itself stops at `keyboard.maxCost(length:)`; looking further cost a quarter more time per
        // word for no measurable gain.)
        var limit = t.count >= 8 && severalSlips > 0
            ? max(usual, severalSlips + severalSlipsPerLetter * Float(t.count - 8)) : usual
        if t.count >= midSlipsFrom, t.count <= 7, midSlips > usual { limit = midSlips }
        if t.count <= 3, best.cost > limit {
            // Two or three letters that are not a word ("te", "yu", "wrk"). On their own they could be anything,
            // an abbreviation as easily as a slip. They are fixed only when the word before points to one very
            // common word: that pair must have been seen in conversation often.
            guard tinyWithContext > 0, best.cost <= tinyWithContext, ctx.prev != Lexicon.startToken,
                  let b = ctx.b, let bi = lexicon.index[best.key],
                  lexicon.logP[Int(bi)] > tinyCommon,
                  let seen = lexicon.conv2[Lexicon.key(b, bi)], seen >= tinyPair else { return nil }
        } else if best.cost > limit { return nil }
        // A capitalised word nobody knows is a name before it is a slip ("Kevyn"): no extra reach for those.
        if best.cost > usual, t.count < 8, pattern == .capitalized { return nil }
        // The extra reach is for two slips. One wrong letter that far from its key ("kevyn") is more likely a
        // name spelt its own way.
        if best.cost > usual, t.count >= midSlipsFrom, t.count < 8, best.key.utf8.count == t.count,
           zip(best.key.utf8, lower.utf8).reduce(0, { $0 + ($1.0 == $1.1 ? 0 : 1) }) == 1 { return nil }
        // A letter typed too early is only taken as that when the word it leaves is a very common one ("him",
        // "the"); "anana" is left alone.
        if early {
            guard best.key.utf8.count == t.count - 1, let bi = lexicon.index[best.key], lexicon.logP[Int(bi)] >= tinyCommon else { return nil }
        }
        // The extra reach is for keys hit wrong or out of order, which leave the length as it was; and a letter
        // held down ("grrrr") is not a slip.
        if best.cost > usual, t.count >= midSlipsFrom, t.count < 8 {
            if best.key.utf8.count != t.count { return nil }
            for k in 2..<t.count where t[k] == t[k - 1] && t[k] == t[k - 2] { return nil }
        }
        if best.cost > usual, t.count >= 4 {
            if list.count > 1, best.score - list[1].score < margin * (t.count >= 8 ? 2 : midSlipsMargin) { return nil }
            if lexicon.oddTrigrams(t) == 0 { return nil }
            if t.count < 8, let bi = lexicon.index[best.key], lexicon.logP[Int(bi)] < midSlipsCommon { return nil }
        }
        if !best.key.contains(" "), let bi = lexicon.index[best.key], lexicon.logP[Int(bi)] < rareLimit, best.cost > 0.6 {
            return nil
        }
        // The correction has to be a reasonably common word, and clearly better than the runner-up.
        if !best.key.contains(" "), let bi = lexicon.index[best.key], lexicon.logP[Int(bi)] < -16.5 { return nil }
        var needed = t.count <= 4 ? margin * shortFactor : margin
        // The same letters in a different order is the clearest sign of a slip there is. If only the best
        // candidate is such a swap, it needs less of a lead.
        if list.count > 1, isSwap(best.key, lower), !isSwap(list[1].key, lower) { needed *= swapFactor }
        // A dropped double letter ("universaly") beats a rival that throws a typed letter away ("universal").
        if list.count > 1, t.count >= 7, best.cost <= 0.5, list[1].cost >= best.cost + 0.4 { needed *= 0.5 }
        if list.count > 1, best.score - list[1].score < needed { return nil }
        return differing(pattern.apply(to: best.display), from: typed)
    }

    /// What the typed word should be silently replaced with when the user moves on, or nil to leave it alone.
    /// `ownFixes` false leaves out the user's own repairs (when the change could not be undone).
    public func autocorrection(for typed: String, context: [String], ownFixes: Bool = true) -> String? {
        guard typed.count >= 1, typed.count <= 24 else { return nil }
        let lower = normalize(typed)
        guard let t = encode(lower) else { return nil }
        var cands: [Candidate]?
        return decide(typed: typed, lower: lower, t: t, pattern: CasePattern(typed), ctx: makeContext(context),
                      cands: &cands, ownFixes: ownFixes)
    }

    static let titles: Set<String> = ["mr", "mrs", "ms", "dr", "miss", "professor", "prof", "sir", "captain", "judge"]
    /// Titles that are always followed by a name; the others ("the dr said") need more evidence.
    static let alwaysNamed: Set<String> = ["mr", "mrs", "ms"]
    /// Words that follow a title without being a name ("the dr said", "miss you").
    static let notSurnames: Set<String> = ["said", "says", "you", "and", "the", "was", "is", "will", "can", "has", "had",
                                           "would", "could", "should", "did", "does", "just", "who", "that", "this",
                                           "for", "but", "not", "are", "were", "him", "her", "them", "your", "out", "all",
                                           "may", "might", "must", "about", "what", "when", "then", "there", "here"]

    /// Words we never turn something into on our own. Typing them directly still works.
    static let neverSubstitute: Set<String> = ["fuck", "fucked", "fucking", "fucker", "shit", "shitty", "bitch", "cunt",
                                               "dick", "cock", "pussy", "slut", "whore", "ass", "asshole", "bastard",
                                               "porn", "sex", "sexy", "rape", "nazi", "piss", "tits", "boob", "boobs",
                                               "slave", "retard", "fag", "nigger", "nigga", "damn", "crap"]

    private func isSwap(_ a: String, _ b: String) -> Bool {
        a.utf8.count == b.utf8.count && a.utf8.sorted() == b.utf8.sorted()
    }

    private func differing(_ s: String, from typed: String) -> String? {
        s == typed.replacingOccurrences(of: "\u{2019}", with: "'") ? nil : s
    }

    // MARK: - Completions

    func completions(lower: String, t: [UInt8], ctx: Ctx) -> [Candidate] {
        var ids = Set<Int32>()
        if let node = lexicon.node(forPrefix: t) {
            for w in lexicon.topWords(under: node, k: 16) { ids.insert(w) }
        }
        // Words that tend to follow the context and start with what has been typed.
        func scan(_ words: ArraySlice<Int32>, take: Int) {
            var found = 0
            for w in words where lexicon.bytes[Int(w)].starts(with: t) {
                ids.insert(w)
                found += 1
                if found >= take { break }
            }
        }
        if let b = ctx.b {
            if let a = ctx.a, let r = lexicon.f3Range[Lexicon.key(a, b)] { scan(lexicon.f3Word[r].prefix(600), take: 8) }
            if let r = lexicon.f2Range[b] { scan(lexicon.f2Word[r].prefix(800), take: 8) }
            if let list = lexicon.followers[b] {
                var found = 0
                for (w, _) in list.prefix(600) where lexicon.bytes[Int(w)].starts(with: t) {
                    ids.insert(w)
                    found += 1
                    if found >= 6 { break }
                }
            }
        }
        var out: [Candidate] = []
        for w in ids {
            let key = lexicon.words[Int(w)]
            if key == lower { continue }
            let p = probability(key, w, ctx)
            out.append(Candidate(key: key, display: lexicon.displayForm(w), score: gamma * log(p) - 0.5, cost: 0, p: p))
        }
        if user.total > 0 {
            for (w, c) in user.words where c >= 3 && w != lower && w.hasPrefix(lower) && lexicon.index[w] == nil {
                let p = probability(w, nil, ctx)
                out.append(Candidate(key: w, display: display(for: w), score: gamma * log(p) - 0.5, cost: 0, p: p))
            }
        }
        out.sort { $0.score > $1.score }
        return out
    }

    /// Completions when the typed prefix itself contains a slip ("recie" -> "receive").
    private func fuzzyCompletions(t: [UInt8], ctx: Ctx) -> [Candidate] {
        let n = t.count
        guard n >= 3 else { return [] }
        let limit: Float = n <= 4 ? 0.6 : 1.0
        var best: [String: Candidate] = [:]
        let matches = fuzzy(t, maxCost: limit, prefixMode: true).sorted { $0.cost < $1.cost }.prefix(8)
        for m in matches {
            for w in lexicon.topWords(under: m.node, k: 3) {
                let key = lexicon.words[Int(w)]
                let score = gamma * log(probability(key, w, ctx)) - alpha * m.cost - 0.5
                if let old = best[key], old.score >= score { continue }
                best[key] = Candidate(key: key, display: lexicon.displayForm(w), score: score, cost: m.cost)
            }
        }
        return best.values.sorted { $0.score > $1.score }
    }

    // MARK: - Public suggestion API

    public struct Analysis {
        /// Suggestions to show; the first is what Tab inserts.
        public let suggestions: [Suggestion]
        /// What the word becomes if the user moves on without choosing.
        public let autocorrection: String?
    }

    /// Everything about the word under the caret in one pass.
    public func analyze(typed: String, context: [String], limit: Int = 3, eager: Bool = false) -> Analysis {
        guard typed.count >= 1, typed.count <= 24 else { return Analysis(suggestions: [], autocorrection: nil) }
        let lower = normalize(typed)
        guard let t = encode(lower) else { return Analysis(suggestions: [], autocorrection: nil) }
        let pattern = CasePattern(typed)
        let ctx = makeContext(context)
        var cands: [Candidate]?
        let auto = decide(typed: typed, lower: lower, t: t, pattern: pattern, ctx: ctx, cands: &cands)
        guard typed.count >= 2, pattern != .mixed else {
            return Analysis(suggestions: auto.map { [Suggestion(text: $0, isAutocorrect: true)] } ?? [], autocorrection: auto)
        }

        var pool: [String: Candidate] = [:]
        func add(_ c: Candidate) {
            if let old = pool[c.key], old.score >= c.score { return }
            pool[c.key] = c
        }
        // Completions are only worth interrupting for when they save real typing and are likely. A word that
        // is already complete is left in peace unless a longer one is clearly what is meant here.
        let known = isKnown(lower)
        let typedP = known ? probability(lower, lexicon.index[lower], ctx) : 0
        var comps = completions(lower: lower, t: t, ctx: ctx)
        if eager {
            // The user asked to see options: offer everything reasonable, including near-misses of real words.
        } else {
            // When the likeliest ending is a single letter away ("wan" -> "want"), offering the longer, less
            // likely ones instead would only mislead.
            if let top = comps.first, top.key.count - lower.count < 2,
               let next = comps.first(where: { $0.key.count - lower.count >= 2 }), top.p > next.p * 3 {
                comps = []
            }
            comps = comps.filter { c in
                guard c.key.count - lower.count >= 2 else { return false }
                if known { return c.p > typedP * 4 }
                return t.count >= 3 || c.p >= 0.05
            }
        }
        comps.prefix(6).forEach(add)
        if (!known || eager) && overrides[lower] == nil {
            (cands ?? corrections(lower: lower, t: t, ctx: ctx)).filter { !$0.key.contains(" ") }.prefix(4).forEach(add)
            if comps.isEmpty { fuzzyCompletions(t: t, ctx: ctx).prefix(4).forEach(add) }
        }
        let everything = pool.values.sorted { $0.score > $1.score }
        var ranked = everything
        // Long shots only add clutter next to a good option.
        if let top = ranked.first { ranked = ranked.filter { $0.score >= top.score - 4.5 } }

        var out: [Suggestion] = []
        var seen = Set<String>()
        let typedPlain = typed.replacingOccurrences(of: "\u{2019}", with: "'")
        func push(_ text: String, _ isAuto: Bool) {
            guard out.count < limit, text != typedPlain, seen.insert(text).inserted else { return }
            out.append(Suggestion(text: text, isAutocorrect: isAuto))
        }
        // The pending autocorrection always gets a slot; it leads unless a completion clearly outranks it.
        if let auto {
            let autoScore = everything.first { pattern.apply(to: $0.display) == auto }?.score ?? .infinity
            if let top = ranked.first, top.score > autoScore + 1 { push(pattern.apply(to: top.display), false) }
            push(auto, true)
        }
        for c in ranked { push(pattern.apply(to: c.display), false) }
        return Analysis(suggestions: out, autocorrection: auto)
    }

    /// Every correction the search finds for `word`, best first, for diagnostics: is the right word found at all,
    /// and where does it rank.
    public func ranked(_ word: String, context: [String]) -> [(key: String, score: Float, cost: Float)] {
        let lower = normalize(word)
        guard let t = encode(lower) else { return [] }
        return corrections(lower: lower, t: t, ctx: makeContext(context)).map { ($0.key, $0.score, $0.cost) }
    }

    /// The names of the numbers `evidence` returns, in order.
    public static let evidenceNames = ["cost", "lead", "costGap", "common", "length", "lengthChange", "oddTriples", "swap",
                                       "capital", "sentenceStart", "fit", "rivals", "twoWords", "firstLetter", "costShare",
                                       "pairSeen", "typedFit", "doubleOnly", "lettersDiffer", "lastLetter"]

    /// What is known about the best correction of a word that is not a word, as numbers: the evidence a decision
    /// to change it can be learned from. Nil when the word is known or nothing is found.
    public func evidence(typed: String, context: [String]) -> (best: String, numbers: [Float])? {
        let lower = normalize(typed)
        guard let t = encode(lower), t.count >= 2, t.count <= 24, lexicon.index[lower] == nil else { return nil }
        let ctx = makeContext(context)
        let list = corrections(lower: lower, t: t, ctx: ctx)
        guard let best = list.first else { return nil }
        return (best.key, evidence(typed: typed, lower: lower, t: t, ctx: ctx, list: list))
    }

    /// The model's probability that the best correction of `typed` is right, for diagnostics.
    public func acceptProbability(typed: String, context: [String]) -> Float? {
        guard let model = acceptModel, let e = evidence(typed: typed, context: context) else { return nil }
        return model.probability(e.numbers)
    }

    private func evidence(typed: String, lower: String, t: [UInt8], ctx: Ctx, list: [Candidate]) -> [Float] {
        let best = list[0]
        let bi = lexicon.index[best.key]
        let second = list.count > 1 ? list[1] : nil
        let pair: Float = { if let b = ctx.b, let i = bi, lexicon.conv2[Lexicon.key(b, i)] != nil { return 1 }; return 0 }()
        return [
            best.cost,
            second.map { min(best.score - $0.score, 10) } ?? 10,
            second.map { min($0.cost - best.cost, 3) } ?? 3,
            bi.map { lexicon.logP[Int($0)] } ?? -20,
            Float(t.count),
            Float(best.key.utf8.count - t.count),
            Float(min(lexicon.oddTrigrams(t), 3)),
            isSwap(best.key, lower) ? 1 : 0,
            CasePattern(typed) == .capitalized ? 1 : 0,
            ctx.prev == Lexicon.startToken || ctx.prev == nil ? 1 : 0,
            log(max(probability(best.key, bi, ctx), 1e-12)),
            Float(min(list.filter { $0.cost <= best.cost + 0.3 }.count, 5)),
            best.key.contains(" ") ? 1 : 0,
            best.key.utf8.first == lower.utf8.first ? 1 : 0,
            best.cost / keyboard.maxCost(length: t.count),
            pair,
            log(max(probability(lower, nil, ctx), 1e-12)),
            // (Whether the correction is a name, or sounds like what was typed, were tried and left out: the typing
            // data is full of copied celebrity and place names, and with them valid names were changed to others.)
            Engine.squeezed(lower) == Engine.squeezed(best.key) ? 1 : 0,
            Float(min(zip(lower.utf8, best.key.utf8).filter { $0 != $1 }.count, 8)),
            lower.utf8.last == best.key.utf8.last ? 1 : 0,
        ]
    }

    /// Shift held a moment too long: two capitals, then only small letters ("HOpefuly", "THe"). Taken as the word
    /// with one capital, and fixed only to a word that is written that way or to what the rules would make of the
    /// word typed with one capital. Anything else mixed ("OAuth", "iPhone", "McDonald") is left as typed.
    private func shiftHeld(typed: String, lower: String, t: [UInt8], ctx: Ctx) -> String? {
        let s = Array(typed.unicodeScalars)
        // (One small letter is enough for a very common word, "THe", "ANd"; not for the "s" of a plural, "IDs", or a
        // unit, "GHz".)
        let small = s.dropFirst(2).filter { $0.properties.isLowercase }.count
        guard s.count >= 3, s[0].properties.isUppercase, s[1].properties.isUppercase,
              s.dropFirst(2).allSatisfy({ $0.properties.isLowercase || $0 == "'" }),
              small >= 2 || (small == 1 && s.count == 3 && s[2] != "s"
                                && lexicon.index[lower].map { lexicon.logP[Int($0)] > -8 } == true),
              user.casing[lower] == nil else { return nil }
        let once = String(typed.prefix(1)) + typed.dropFirst().lowercased()
        if let i = lexicon.index[lower] {
            let display = lexicon.displayForm(i)
            // A word with a capital inside it ("iPhone") is written its own way: leave it to the person.
            guard display.dropFirst().allSatisfy({ !$0.isUppercase }) else { return nil }
            return differing(CasePattern.capitalized.apply(to: display), from: typed)
        }
        var cands: [Candidate]?
        return decide(typed: once, lower: lower, t: t, pattern: .capitalized, ctx: ctx, cands: &cands)
    }

    /// A word with each run of one letter written once ("tarrifs" and "tariffs" are both "tarifs").
    static func squeezed(_ s: String) -> [UInt8] {
        var out: [UInt8] = []
        for c in s.utf8 where c != out.last { out.append(c) }
        return out
    }

    /// Ranked corrections with scores, for diagnostics.
    public func explain(_ word: String, context: [String]) -> [String] {
        let lower = normalize(word)
        guard let t = encode(lower) else { return [] }
        return corrections(lower: lower, t: t, ctx: makeContext(context)).prefix(6).map {
            #if os(WASI)
            "\($0.key) score=\($0.score) cost=\($0.cost)"
            #else
            String(format: "%@ score=%.2f cost=%.2f", $0.key, $0.score, $0.cost)
            #endif
        }
    }

    /// Other words the given (finished) word might have been meant to be, best first.
    public func alternatives(for word: String, context: [String], limit: Int = 3) -> [String] {
        let lower = normalize(word)
        guard word.count >= 1, word.count <= 24, let t = encode(lower) else { return [] }
        let pattern = CasePattern(word)
        var out: [String] = []
        if let fixed = overrides[lower] { out.append(pattern.apply(to: fixed)) }
        for c in corrections(lower: lower, t: t, ctx: makeContext(context)) where out.count < limit {
            let text = pattern.apply(to: c.display)
            if text != word, !out.contains(text) { out.append(text) }
        }
        return out
    }

    public func suggestions(typed: String, context: [String], limit: Int = 3) -> [Suggestion] {
        analyze(typed: typed, context: context, limit: limit).suggestions
    }

    /// Likely next words after `context` (lowercase words, most recent last; "<s>" marks a sentence start).
    public func predictions(context: [String], limit: Int = 3) -> [String] {
        guard let prev = context.last else { return [] }
        let ctx = makeContext(context)
        var scored: [String: Float] = [:]
        func consider(_ w: Int32) {
            let key = lexicon.words[Int(w)]
            if scored[key] == nil { scored[key] = probability(key, w, ctx) }
        }
        if let b = ctx.b {
            if let a = ctx.a, let r = lexicon.f3Range[Lexicon.key(a, b)] { lexicon.f3Word[r].prefix(12).forEach(consider) }
            if let r = lexicon.f2Range[b] { lexicon.f2Word[r].prefix(12).forEach(consider) }
            if let list = lexicon.followers[b] { list.prefix(8).forEach { consider($0.word) } }
        }
        if user.total > 0 {
            var mine: [String] = []
            if let row = user.bigrams[prev] { mine += row.filter { $0.value >= 2 }.keys }
            if let row = ctx.userTrigrams { mine += row.filter { $0.value >= 2 }.keys }
            for w in mine where scored[w] == nil { scored[w] = probability(w, lexicon.index[w], ctx) }
        }
        // Only offer predictions we have real evidence for.
        // Only speak up when one continuation is genuinely likely; otherwise stay quiet.
        var ranked = Array(scored.filter { $0.value > 0.03 }.sorted { $0.value > $1.value }.prefix(limit))
        if (ranked.first?.value ?? 0) < 0.06 { ranked = [] }
        let capitalize = prev == Lexicon.startToken
        return ranked.map { capitalize ? CasePattern.capitalized.apply(to: display(for: $0.key)) : display(for: $0.key) }
    }

    // MARK: - Grammar

    private static let repeatable: Set<String> = ["the", "a", "an", "to", "of", "and", "in", "is", "it", "for", "on",
                                                  "with", "at", "this", "be", "are", "was", "we", "you", "my", "i"]
    /// Words after which a lone "a" is more likely a label or list item than an article ("plan a or b").
    private static let notAfterA: Set<String> = ["or", "and", "is", "in", "on", "at", "of", "if", "it", "as", "an", "are",
                                                 "am", "i", "into", "onto", "its", "it's", "isn't", "also", "even",
                                                 "one", "once", "ones", "either", "each", "all", "only", "about"]

    /// Fixes slips that only show once two words are side by side: "could of", "a apple", "the the".
    /// Returns the text that should replace both words, or nil.
    public func pairFix(prev: String, word: String) -> String? {
        let p = normalize(prev), w = normalize(word)
        // Not when either word is one the user said to leave alone, and not in text typed in capitals.
        guard !p.isEmpty, !w.isEmpty, !leftAlone(p + " " + w), !leftAlone(p), !leftAlone(w),
              !(prev.count > 1 && CasePattern(prev) == .upper), !(word.count > 1 && CasePattern(word) == .upper) else { return nil }
        let capital = prev.first?.isUppercase == true && p != "i"
        func cased(_ s: String) -> String { capital ? s.prefix(1).uppercased() + s.dropFirst() : s }

        if let fixed = phrases[p + " " + w] { return cased(fixed) }
        // (A capital letter typed twice is a label, "A A rated", not a repeated word.)
        if p == w, Engine.repeatable.contains(p), !(word.count == 1 && word == prev && word.first?.isUppercase == true) { return prev }
        guard let wi = lexicon.index[w], CasePattern(word) == .lower, let first = w.first else { return nil }
        if p == "a", "aeio".contains(first), w.count >= 2, !Engine.notAfterA.contains(w), !w.hasPrefix("eu") {
            return cased("an") + " " + word
        }
        if p == "an", !"aeiouh".contains(first), w.count >= 4, wi < 30_000 {
            return cased("a") + " " + word
        }
        return nil
    }

    // MARK: - Second thoughts

    var retroMarginKnown: Float = Experiments.string("SANDALPHON_RETRO_KNOWN").flatMap(Float.init) ?? 10.0
    var retroMarginUnknown: Float = Experiments.string("SANDALPHON_RETRO_UNKNOWN").flatMap(Float.init) ?? 3.0

    /// Looks again at a word now that the words after it are known.
    ///
    /// - Parameters:
    ///   - typed: the keys the user actually pressed for this word.
    ///   - current: what stands in the text now (the same, or an earlier correction).
    ///   - left: up to two words before it; right: one or two words after it.
    /// - Returns: a better word, or nil if what is there should stay.
    // MARK: - Confusable real words

    /// Real words that are easy to type in place of each other. Each is only ever changed to another member of
    /// its own set, and only once the words on both sides are known (the look-back pass).
    static let confusionSets: [[String]] = [
        ["their", "there", "they're"], ["your", "you're"], ["its", "it's"], ["then", "than"], ["loose", "lose"],
        ["to", "too"], ["affect", "effect"], ["who's", "whose"], ["were", "where", "we're"],
    ]
    private static let confusionIndex: [String: [String]] = {
        var m: [String: [String]] = [:]
        for set in confusionSets { for w in set { m[w] = set } }
        return m
    }()
    var confusableMargin: Float = env("SANDALPHON_CONF_MARGIN") ?? 10
    /// How much more often the replacement must be seen with these exact neighbours than the word as typed.
    var confusableRatio: Float = env("SANDALPHON_CONF_RATIO") ?? 6
    var confusableRight = Int(env("SANDALPHON_CONF_RIGHT") ?? 2)
    /// How many times the replacement must have been seen with both neighbours at once ("going to lose you").
    var confusableSpan: Float = env("SANDALPHON_CONF_SPAN") ?? 1
    var confusableEnabledSets: Set<String>? = Experiments.string("SANDALPHON_CONF_SETS")
        .map { Set($0.split(separator: ",").map(String.init)) }

    /// Whether `word` belongs to one of the confusable sets.
    public func isConfusable(_ word: String) -> Bool { Engine.confusionIndex[normalize(word)] != nil }

    /// A different member of `current`'s confusable set, if the words around it make that one clearly right.
    /// `left` is up to two words before (or the sentence-start token), `right` one or two words after.
    public func confusable(current: String, left: [String], right: [String]) -> String? {
        let lower = normalize(current)
        // Two following words, not one: with only one, "Their lovely hum" reads as "They're lovely".
        guard right.count >= confusableRight, let set = Engine.confusionIndex[lower], let r1 = right.first, let r1i = lexicon.index[r1],
              let ci = lexicon.index[lower], !leftAlone(lower),
              CasePattern(current) != .upper, CasePattern(current) != .mixed else { return nil }
        if let only = confusableEnabledSets, !only.contains(set[0]) { return nil }
        let l1 = left.last.flatMap { lexicon.contextIndex($0) }
        let l2 = left.count >= 2 ? lexicon.contextIndex(left[left.count - 2]) : nil
        let r2i = right.count > 1 ? lexicon.index[right[1]] : nil
        let ctx = makeContext(left)

        /// How well `w` fits between its neighbours, as in `reconsider`.
        func fit(_ w: String, _ wi: Int32) -> Float {
            var s = log(probability(w, wi, ctx))
            s += log(probability(r1, r1i, makeContext((left.last.map { [$0] } ?? []) + [w])))
            if let r2i { s += log(probability(right[1], r2i, makeContext([w, r1]))) }
            return s
        }
        /// Direct sightings of `w` with these exact neighbours: pairs on each side and the triples around it.
        /// Back-off to plain word frequency is deliberately not evidence ("to" is 20 times commoner than "too").
        func seen(_ w: Int32) -> Float {
            var e: Float = 0
            if let l1 { e += lexicon.conv2[Lexicon.key(l1, w)] ?? 0 }
            e += lexicon.conv2[Lexicon.key(w, r1i)] ?? 0
            if let l1 { e += 3 * (lexicon.conv3[Lexicon.key3(l1, w, r1i)] ?? 0) }
            if let l1, let l2 { e += 2 * (lexicon.conv3[Lexicon.key3(l2, l1, w)] ?? 0) }
            if let r2i { e += 2 * (lexicon.conv3[Lexicon.key3(w, r1i, r2i)] ?? 0) }
            return e
        }
        /// Sightings that need the word in the middle: a triple spanning it, which a lone common neighbour
        /// cannot supply.
        func spanned(_ w: Int32) -> Float {
            guard let l1 else { return 0 }
            return lexicon.conv3[Lexicon.key3(l1, w, r1i)] ?? 0
        }

        let currentFit = fit(lower, ci), currentSeen = seen(ci)
        var best: (word: Int32, fit: Float)?
        for other in set where other != lower {
            guard let oi = lexicon.index[other] else { continue }
            let f = fit(other, oi)
            if best == nil || f > best!.fit { best = (oi, f) }
        }
        guard let best, best.fit - currentFit >= confusableMargin else { return nil }
        let bestSeen = seen(best.word)
        guard spanned(best.word) >= confusableSpan || (confusableSpan == 0 && bestSeen >= 50),
              bestSeen >= confusableRatio * max(currentSeen, 1) else { return nil }
        return CasePattern(current).apply(to: lexicon.displayForm(best.word))
    }

    /// `before` is the sentence up to the word, as it stands in the field, for the reader of sentences.
    public func reconsider(typed: String, current: String, left: [String], right: [String], before: [String]? = nil) -> String? {
        var numbers: [Float]?, top: String?
        let ruled = lookBack(typed: typed, current: current, left: left, right: right, numbers: &numbers, top: &top)
        // What was learned from real typing has a say here too, for a real word left as typed ("form" for "from").
        guard let model = (reader != nil ? slipModel : nil) ?? lookBackModel, let numbers, let top else { return ruled }
        // (The older table knows fewer numbers: the ones it was learned with come first.)
        var sure = model.probability(Array(numbers.prefix(model.features))), limit = Engine.lookBackRescue
        var read = false
        // With a reader of sentences, the decision that was learned with its opinion takes over.
        if let table = sentenceModel, ruled == nil, sure >= Engine.sentenceFloor, let before, let seen = doubts(typed: typed, other: top, before: before, right: right) {
            sure = table.probability(numbers + seen)
            limit = Engine.sentenceRescue
            // Wait for both following words before relaxing the threshold. A large gap alone
            // can mean both readings are bad, so the two logits must also disagree on the sign.
            // Only give this extra leeway to a single typing slip. More distant replacements
            // suggested by the learned pairs ("that" to "the") still need the full threshold.
            if right.count >= 2, seen[0] > 0, seen[1] < 0, seen[2] >= 6,
               Engine.distance(Array(normalize(typed).utf8), Array(normalize(top).utf8)) == 1 {
                limit = min(limit, 0.85)
            }
            read = true
        }
        // "you voice your concerns": a possessive and then another one two words on makes the word between them
        // a verb, not the thing owned.
        let possessive: Set<String> = ["your", "my", "his", "her", "their", "our", "its"]
        if possessive.contains((ruled ?? top).lowercased()) {
            // With only "you voice" so far, committing "your" would bypass the check below.
            if read, right.count == 1, normalize(typed) == "you" { return nil }
            if right.count >= 2, possessive.contains(normalize(right[1])) { return nil }
        }
        if let fix = ruled { return fix.lowercased() == top.lowercased() && sure < Engine.lookBackVeto ? nil : fix }
        // Not for a word and its own longer or shorter form ("reconfigure", "reconfigured"): which of those is
        // meant is grammar, and the words around say too little about it. The reader of sentences does know
        // grammar ("you" for "your", "question" for "questions"), so with its opinion this is allowed.
        let a = normalize(typed), b = top.lowercased()
        if !read, a.hasPrefix(b) || b.hasPrefix(a) { return nil }
        // Nor for a name ("jim" is not "him", "brian" is not "brain"): the words around a name say little about it.
        if let ai = lexicon.index[a], lexicon.autoCap.contains(ai) || lexicon.displayForm(ai) != a { return nil }
        // The same for two endings of one longer word ("assures", "assured"; "resend", "resent").
        if min(a.count, b.count) >= 6, a.commonPrefix(with: b).count >= min(a.count, b.count) - 2 { return nil }
        // Nor a pair that real typing shows is hardly ever confused this way round ("here" is not "there").
        if let ai = lexicon.index[a], let bi = lexicon.index[b], let known = typedFor[Lexicon.key(ai, bi)], known.odds < typedForBase { return nil }
        // Nor a word typed with a capital in the middle of a sentence: that is a name, whatever else it spells ("Mike").
        if CasePattern(typed) == .capitalized, let before = left.last, before != Lexicon.startToken { return nil }
        // (Whether they have typed the word before says nothing here: it is a real word, and it has just been
        // counted. A change they undid is remembered, and is not made again.)
        return sure >= limit && !leftAlone(a) ? top : nil
    }

    /// What the reader of sentences makes of the word as typed and of the other word in its place, with the two
    /// words that follow: how much each looks typed for something else, and the difference.
    func doubts(typed: String, other: String, before: [String], right: [String]) -> [Float]? {
        guard let reader else { return nil }
        let lead = Array(before.suffix(40))
        var words = lead + [typed] + right.prefix(2)
        guard let mine = reader.doubt(words: words, at: lead.count) else { return nil }
        words[lead.count] = other
        guard let theirs = reader.doubt(words: words, at: lead.count) else { return nil }
        return [mine, theirs, mine - theirs]
    }

    /// The names of the numbers `lookBackEvidence` returns, in order.
    public static let lookBackNames = ["cost", "fitGain", "leftGain", "rightGain", "common", "typedCommon", "length", "swap",
                                       "sameLength", "firstLetter", "leftPair", "rightPair", "typedLeftPair", "typedRightPair",
                                       "lead", "twoAfter", "sentenceStart", "capital", "typedFor", "typedForSeen", "otherWay", "otherWaySeen", "slip", "slipSeen"]

    /// For learning the look-back decision: the best other word for a real word left as typed, what is known
    /// about it as numbers, and what the rules alone do.
    public func lookBackEvidence(typed: String, left: [String], right: [String], before: [String]? = nil) -> (best: String, numbers: [Float], ruled: String?)? {
        var numbers: [Float]?, top: String?
        let ruled = lookBack(typed: typed, current: typed, left: left, right: right, numbers: &numbers, top: &top)
        guard let numbers, let top else { return nil }
        if let before, reader != nil { return (top.lowercased(), numbers + (doubts(typed: typed, other: top, before: before, right: right) ?? [0, 0, 0]), ruled) }
        return (top.lowercased(), numbers, ruled)
    }

    private func lookBack(typed: String, current: String, left: [String], right: [String],
                          numbers: inout [Float]?, top: inout String?) -> String? {
        let lowerTyped = normalize(typed), lowerCurrent = normalize(current)
        guard let r1 = right.first, let r1i = lexicon.index[r1], typed.count >= 2, typed.count <= 24,
              let t = encode(lowerTyped), !leftAlone(lowerTyped), !leftAlone(lowerCurrent),
              CasePattern(typed) != .mixed, CasePattern(typed) != .upper, !lowerCurrent.contains(" ") else { return nil }
        // A confusable real word left as typed is judged only against the other members of its set.
        if lowerCurrent == lowerTyped, Engine.confusionIndex[lowerCurrent] != nil, confusableEnabledSets?.contains("off") != true {
            return confusable(current: current, left: left, right: right)
        }
        if lowerCurrent == lowerTyped, lexicon.names.contains(lowerTyped) { return nil }
        let typedKnown = isKnown(lowerTyped)
        if lowerCurrent == lowerTyped, lexicon.handPicked.contains(lowerTyped) { return nil } // "ofc", "tmp": meant as typed
        if lowerTyped.hasSuffix("'s"), isKnown(String(lowerTyped.dropLast(2))) { return nil }
        if !lexicon.contains(lowerCurrent) && isKnown(lowerCurrent) { return nil } // the user's own word
        // A well-known misspelling already has its one right answer (thier -> their); context must not move it.
        if lowerCurrent != lowerTyped, overrides[lowerTyped]?.lowercased() == lowerCurrent { return nil }
        let ctx = makeContext(left)
        let r2i = right.count > 1 ? lexicon.index[right[1]] : nil

        /// How well `c` fits between what came before and what came after.
        func fit(_ c: String, _ ci: Int32?) -> Float {
            var s = log(probability(c, ci, ctx))
            let after = makeContext((left.last.map { [$0] } ?? []) + [c])
            s += log(probability(r1, r1i, after))
            if let r2i { s += log(probability(right[1], r2i, makeContext([c, r1]))) }
            return s
        }
        func follows(_ ci: Int32) -> Bool {
            lexicon.conv2[Lexicon.key(ci, r1i)] != nil || lexicon.bigram[Lexicon.key(ci, r1i)] != nil
        }

        var costs: [Int32: Float] = [:]
        // A two-letter word that is a word ("ai", "ok") is only ever swapped for a very near one, as before the
        // search for two-letter slips was widened.
        let reach: Float = t.count == 2 && typedKnown ? 0.6 : keyboard.maxCost(length: t.count)
        for m in fuzzy(t, maxCost: reach, prefixMode: false) {
            costs[m.word] = min(costs[m.word] ?? .infinity, m.cost)
        }
        // Words this one is known to be typed for, even when no slip of the keys explains it ("the" for "that").
        if typedKnown, lowerCurrent == lowerTyped, let ti = lexicon.index[lowerTyped] {
            if reader != nil, slipModel != nil {
                for other in slips[ti] ?? [] where costs[other.meant] == nil { costs[other.meant] = Engine.slipCost }
            }
        }
        let currentIndex = lexicon.index[lowerCurrent]
        let currentCost: Float = lowerCurrent == lowerTyped ? 0 : (currentIndex.flatMap { costs[$0] } ?? 1)
        let currentScore = gamma * fit(lowerCurrent, currentIndex) - alpha * currentCost

        var best: (word: Int32, score: Float)?
        var second: Float = -.infinity // the next best score, for how far ahead the best is
        // Once a word has been corrected, a second opinion may only pick a spelling about as close to what was
        // typed as the first one; a better-fitting but more distant word (their -> this) is a different word.
        let costCeiling: Float = lowerCurrent == lowerTyped ? .infinity : currentCost + 0.3
        for (ci, cost) in costs where lexicon.words[Int(ci)] != lowerCurrent && cost <= costCeiling && follows(ci)
            && !Engine.neverSubstitute.contains(lexicon.words[Int(ci)]) {
            // A different word needs evidence from both sides, not just a common neighbour.
            let score = gamma * fit(lexicon.words[Int(ci)], ci) - alpha * cost
            if best == nil || score > best!.score { second = best?.score ?? second; best = (ci, score) } else if score > second { second = score }
        }
        guard let best, lexicon.logP[Int(best.word)] > -16.5 else { return nil }
        if typedKnown, lowerCurrent == lowerTyped, let ti = lexicon.index[lowerTyped] {
            let bw = lexicon.words[Int(best.word)]
            let leftGain = log(probability(bw, best.word, ctx)) - log(probability(lowerTyped, ti, ctx))
            let fitGain = fit(bw, best.word) - fit(lowerTyped, ti)
            func pair(_ a: Int32?, _ b: Int32?) -> Float { if let a, let b, lexicon.conv2[Lexicon.key(a, b)] != nil { return 1 }; return 0 }
            numbers = [
                costs[best.word] ?? 3, fitGain, leftGain, fitGain - leftGain,
                lexicon.logP[Int(best.word)], lexicon.logP[Int(ti)], Float(t.count),
                isSwap(bw, lowerTyped) ? 1 : 0, bw.utf8.count == t.count ? 1 : 0, bw.utf8.first == lowerTyped.utf8.first ? 1 : 0,
                pair(ctx.b, best.word), pair(best.word, r1i), pair(ctx.b, ti), pair(ti, r1i),
                min(best.score - second, 10), r2i == nil ? 0 : 1,
                ctx.prev == Lexicon.startToken || ctx.prev == nil ? 1 : 0, CasePattern(typed) == .capitalized ? 1 : 0,
                typedFor[Lexicon.key(ti, best.word)]?.odds ?? typedForBase, typedFor[Lexicon.key(ti, best.word)]?.seen ?? 0,
                typedFor[Lexicon.key(best.word, ti)]?.odds ?? typedForBase, typedFor[Lexicon.key(best.word, ti)]?.seen ?? 0,
                slips[ti]?.first { $0.meant == best.word }?.odds ?? -12, slips[ti]?.first { $0.meant == best.word }?.seen ?? 0,
            ]
            top = CasePattern(current).apply(to: lexicon.displayForm(best.word))
        }
        // A capitalised word nobody knows is a name before it is a slip ("Kevyn"): as when it was first typed,
        // only a plain single slip is taken from it.
        if CasePattern(typed) == .capitalized, !typedKnown, lowerCurrent == lowerTyped, t.count < 8,
           (costs[best.word] ?? .infinity) > (t.count <= 3 ? autoCostTiny : autoCostShort) { return nil }
        let margin = (typedKnown && lowerCurrent == lowerTyped) ? retroMarginKnown : retroMarginUnknown
        guard best.score - currentScore >= margin else { return nil }
        let pattern = CasePattern(current)
        return pattern.apply(to: lexicon.displayForm(best.word))
    }

    /// Whether some known word is `stem` followed by an apostrophe ("don" -> "don't", "i" -> "I'm").
    public func startsContraction(_ stem: String) -> Bool { contractionStems.contains(normalize(stem)) }

    private lazy var contractionStems: Set<String> = {
        var stems = Set<String>()
        for w in lexicon.words {
            if let i = w.firstIndex(of: "'"), i != w.startIndex { stems.insert(String(w[..<i])) }
        }
        return stems
    }()

    /// Whether `word` hardly ever ends a sentence ("to", "the", "my", "and"), so that a second space after it
    /// is a slip of the thumb and not the double-space full stop.
    public func rarelyEndsSentence(_ word: String) -> Bool {
        guard let share = lexicon.endsSentenceShare(normalize(word)) else { return false }
        return share < 0.12
    }

    /// The user went back and changed `typed` to `word` themselves, after the word `prev`. Remembered when it looks
    /// like the repair of a slip: `typed` is not a word, `word` is one, and the two are close. `prev` must be a
    /// dictionary word (or the start of a sentence), so no name or other rare word is kept for it.
    public func learnOwnFix(typed: String, word: String, after prev: String) {
        let a = normalize(typed), b = normalize(word)
        // They had undone a fix of this word, and now make one by hand: the undo is what they take back.
        // (Only for a word near it: "teh" made "dog" by hand is a new word, not the fix put back.)
        if a != b, !user.keep.contains(a), held[a] != nil, isKnown(b), let ta = encode(a), let tb = encode(b),
           Engine.distance(ta, tb) <= 2 {
            restored(word: a)
            return
        }
        guard a != b, prev == Lexicon.startToken || lexicon.contains(prev),
              a.count >= 3, b.count >= 2, a.count <= 24, b.count <= 24, !isKnown(a), isKnown(b),
              !user.keep.contains(a), let ta = encode(a), let tb = encode(b),
              abs(ta.count - tb.count) <= 2, Engine.distance(ta, tb) <= 2 else { return }
        // A word stopped partway and carried on ("impr", Backspace, "import") was never a finished mistake.
        if tb.count > ta.count, zip(ta, tb).prefix(while: { $0 == $1 }).count >= ta.count - 1 { return }
        user.observeFix(typed: a, word: b, after: prev)
    }

    /// The user undid a fix of `typed` that may have been one of their own repairs: stop making it, and if it was
    /// one, leave the word as typed from now on.
    /// Erases everything learned, and what this run holds back or has seen the user do.
    func forgetSession() {
        held = [:]
        stance = [:]
    }

    public func forgetOwnFix(_ typed: String) {
        let lower = normalize(typed)
        if user.forgetFix(lower) { user.markKept(lower) }
    }

    /// Whether the user has taught a repair of this word.
    public func hasOwnFix(_ typed: String) -> Bool {
        user.fixes[normalize(typed)]?.values.contains { $0 >= 2 } == true
    }

    /// Plain Damerau-Levenshtein distance (each edit costs 1), capped use only: small inputs.
    static func distance(_ a: [UInt8], _ b: [UInt8]) -> Int {
        if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
        var d = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { d[i][0] = i }
        for j in 0...b.count { d[0][j] = j }
        for i in 1...a.count {
            for j in 1...b.count {
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
            }
        }
        return d[a.count][b.count]
    }

    // MARK: - Learning

    /// Records a word the user committed (after any correction), so future suggestions adapt.
    public func learn(word: String, context: [String]) {
        let lower = normalize(word)
        guard lower.count >= 1, lower.count <= 24, encode(lower) != nil else { return }
        // A word left alone only because its fix was undone a moment ago is not thereby a word of theirs: typed
        // a few times while held, it would otherwise become one, and one slip of the hand would last for good.
        if held[lower] != nil, !user.keep.contains(lower), leftAlone(lower) { return }
        user.observe(word: lower, context: context)
        if !lexicon.contains(lower), word != lower, CasePattern(word) != .upper || word.count <= 5 {
            user.casing[lower] = word
        }
    }

    /// A word that was learned turned out to be a slip and has been replaced: forget it, learn the fix.
    /// Takes back one use of a word: the user has gone back into it, so it was not what they meant.
    public func unlearn(word: String, context: [String]) {
        user.retract(word: normalize(word), context: context)
    }

    public func relearn(from old: String, to new: String, context: [String]) {
        user.retract(word: normalize(old), context: context)
        learn(word: new, context: context)
    }

    /// Registers a name (the user's own, for instance) so it is never corrected and completes with its capital.
    public func addName(_ name: String) {
        let lower = normalize(name)
        guard lower.count >= 2, encode(lower) != nil, !lexicon.contains(lower) else { return }
        user.keep.insert(lower)
        user.casing[lower] = name
        if user.count(lower) < 3 { user.words[lower] = 3 }
    }

    /// Never correct this word again (the user said so outright, in Settings or by undoing its fix twice).
    public func keep(word: String) {
        user.forgetFix(normalize(word))
        user.markKept(normalize(word))
    }

    // MARK: - What the user does with a fix
    //
    // People do not reject a fix in one tidy way. They undo it by accident and put it back, delete it and type
    // the word again with another slip, undo it in the app with Command-Z, or flip the same word back and forth.
    // So one event decides nothing for good. What counts is how the word was left:
    //   - a fix undone and left so: the word is left alone for a while (`holdTime`), and that is one rejection;
    //   - the same on a second occasion: the word is kept as typed from then on (`UserModel.keep`);
    //   - an undo they reversed themselves (typed the fix, or the app's redo): no rejection at all;
    //   - back and forth three times on one word: it is not touched again until the app is restarted, and the
    //     whole to-and-fro counts as one rejection at most;
    //   - a later fix of the word left standing clears a single old rejection.

    /// How long a word is left alone after one undo of its fix, in seconds: the rest of the piece being written.
    public static var holdTime: TimeInterval = 600
    /// The time, in seconds; replaced in tests.
    public var clock: () -> TimeInterval = { Date().timeIntervalSinceReferenceDate }

    /// A word that is not to be corrected now: kept for good, or held after an undo.
    func leftAlone(_ lower: String) -> Bool {
        if user.keep.contains(lower) { return true }
        guard let until = held[lower] else { return false }
        if until > clock() { return true }
        held[lower] = nil
        return false
    }

    /// Whether the word is being left alone only for now (see `leftAlone`).
    public func isHeld(_ word: String) -> Bool {
        let lower = normalize(word)
        return !user.keep.contains(lower) && leftAlone(lower)
    }

    /// A fix of `word` was just undone. Nothing is concluded yet, but the fix is not made again meanwhile.
    public func undone(word: String) {
        let lower = normalize(word)
        stance[lower, default: Stance()].undos += 1
        if held[lower] != .infinity { held[lower] = clock() + Engine.holdTime }
    }

    /// The undo stands: they typed on and left the word as they had typed it.
    public func rejected(word: String) {
        let lower = normalize(word)
        var s = stance[lower] ?? Stance()
        if s.undos + s.restores >= 3 { held[lower] = .infinity }
        // Counted once for each time they undo it, but to-and-fro on the same word is one rejection, not several.
        if !s.counted || s.restores == 0 {
            user.reject(lower)
            s.counted = true
        }
        stance[lower] = s
    }

    /// The undo was itself reversed: the fix stands again, by their own hand or the app's redo.
    public func restored(word: String) {
        let lower = normalize(word)
        var s = stance[lower] ?? Stance()
        s.restores += 1
        if s.counted {
            takeBack(lower)
            s.counted = false
        }
        stance[lower] = s
        if s.undos + s.restores >= 3 { held[lower] = .infinity } else { held[lower] = nil }
    }

    /// The undo turned out to be no judgement of the fix at all (they went on to delete the word and wrote
    /// something else): as if it had not happened.
    public func dismissed(word: String) {
        let lower = normalize(word)
        if var s = stance[lower] {
            s.undos = max(0, s.undos - 1)
            stance[lower] = s
        }
        if held[lower] != .infinity { held[lower] = nil }
    }

    /// A fix of `word` was made and they typed on: a single earlier undo of it is forgotten.
    public func accepted(word: String) {
        guard !user.rejected.isEmpty else { return }
        let lower = normalize(word)
        guard user.rejected[lower] != nil else { return }
        takeBack(lower)
        // (If the undo was made since the app started, this is a change of mind like any other.)
        if var s = stance[lower], s.counted {
            s.counted = false
            s.restores += 1
            stance[lower] = s
        }
    }

    /// One rejection of `lower` no longer counts. If they had taught a repair of it, the one use of the word that
    /// the undo left standing would hold that repair back (as a use of any mistyped word does): it goes too.
    private func takeBack(_ lower: String) {
        user.unreject(lower)
        if user.fixes[lower] != nil, user.count(lower) > 0 { user.retract(word: lower, context: []) }
    }
}
