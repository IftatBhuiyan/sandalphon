import Foundation
import TypeEngine
import SentenceJudge

// Offline quality check for the engine: false positives on real words, recall on typos, and speed.
// Usage: sandalphon-eval [dataDir] [--type "some text"]

Experiments.enabled = true   // the SANDALPHON_... tuning knobs are for this tool only
let args = CommandLine.arguments
let dataDir = URL(fileURLWithPath: args.count > 1 && !args[1].hasPrefix("--") ? args[1] : "Data")
let start = Date()
let engine = try Engine(dataDirectory: dataDir)
// --judge DIR: with the small language model that reads the sentence at look-back (judge.mlmodelc, judge_vocab.txt).
let judge: CoreMLReader? = args.firstIndex(of: "--judge").flatMap { $0 + 1 < args.count ? CoreMLReader(directory: URL(fileURLWithPath: args[$0 + 1])) : nil }
if args.contains("--judge"), judge == nil { FileHandle.standardError.write(Data("--judge needs a folder with judge.mlmodelc and judge_vocab.txt\n".utf8)); exit(1) }
engine.reader = judge
// --steer NAME: with one of the leanings a user can choose ("typos-aggressive"; see Steering.swift), to measure it.
if let i = args.firstIndex(of: "--steer") {
    guard i + 1 < args.count, Steering.all.contains(where: { $0.name == args[i + 1] }) else {
        FileHandle.standardError.write(Data("--steer needs one of: \(Steering.all.map(\.name).joined(separator: ", "))\n".utf8)); exit(1)
    }
}
/// The leaning asked for with --steer. Every engine this tool makes is leaned the same way.
let steering = Steering(name: args.firstIndex(of: "--steer").map { args[$0 + 1] })
engine.steer(steering)
print(String(format: "loaded %d words in %.0f ms", engine.lexicon.count, Date().timeIntervalSince(start) * 1000))

if let i = args.firstIndex(of: "--explain"), i + 1 < args.count {
    let context = Array(args.dropFirst(i + 2))
    engine.explain(args[i + 1], context: context).forEach { print($0) }
    if let sure = engine.acceptProbability(typed: args[i + 1], context: context), let e = engine.evidence(typed: args[i + 1], context: context) {
        print(String(format: "learned decision: %.3f for %@;", sure, e.best), zip(Engine.evidenceNames, e.numbers).map { String(format: "%@ %.2f", $0, $1) }.joined(separator: ", "))
    }
    print("changed to:", engine.autocorrection(for: args[i + 1], context: context) ?? "(left as typed)")
    exit(0)
}
if let i = args.firstIndex(of: "--unknown"), i + 1 < args.count {
    // Valid words the dictionary does not know (names, rare words, jargon): how many get "corrected"?
    let words = ((try? String(contentsOfFile: args[i + 1], encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        .filter { !engine.isKnown($0.lowercased()) && $0.count >= 3 }
    var changed: [String] = []
    for w in words {
        // Mid-sentence, as typed: names keep their capital, the rest are lowercase.
        // `--capitalised` types each with a capital, `--at-start` at the start of a sentence.
        let word = args.contains("--capitalised") ? w.prefix(1).uppercased() + w.dropFirst() : w
        let context = args.contains("--at-start") ? [Lexicon.startToken] : ["ask"]
        if let fix = engine.autocorrection(for: word, context: context) { changed.append("\(word)->\(fix)") }
    }
    print("\(words.count) valid words not in the dictionary: \(changed.count) changed (\(String(format: "%.1f", 100 * Double(changed.count) / Double(max(words.count, 1))))%)")
    if args.contains("--verbose") { print("  ", changed.prefix(60).joined(separator: ", ")) }
    exit(0)
}
if let i = args.firstIndex(of: "--session-speed"), i + 1 < args.count {
    // Time per key for a whole typing session, with suggestions shown as you type and with them hidden.
    let text = String(((try? String(contentsOfFile: args[i + 1], encoding: .utf8)) ?? "").prefix(400_000))
    for visible in [true, false] {
        let session = TypingSession(engine: try Engine(lexicon: engine.lexicon, dataDirectory: dataDir))
        session.engine.steer(steering)
        session.suggestionsVisible = visible
        let t0 = Date()
        let out = session.simulate(typing: text)
        let micros = Date().timeIntervalSince(t0) * 1e6 / Double(text.count)
        print(String(format: "suggestions %@: %.1f µs per key (%d characters out)", visible ? "shown " : "hidden", micros, out.count))
    }
    exit(0)
}
/// Lines up what came out with what was meant when the number of words differs: for each word meant, the word
/// that came out in its place, or nil if nothing did.
func aligned(_ meant: [String], _ out: [String]) -> [String?] {
    if meant.count == out.count { return out }
    let n = meant.count, m = out.count
    var cost = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
    for i in 0...n { cost[i][0] = i }
    for j in 0...m { cost[0][j] = j }
    if n > 0 && m > 0 {
        for i in 1...n { for j in 1...m {
            cost[i][j] = min(cost[i - 1][j - 1] + (meant[i - 1] == out[j - 1] ? 0 : 1), cost[i - 1][j] + 1, cost[i][j - 1] + 1)
        } }
    }
    var result = [String?](repeating: nil, count: n)
    var i = n, j = m
    while i > 0 && j > 0 {
        if cost[i][j] == cost[i - 1][j - 1] + (meant[i - 1] == out[j - 1] ? 0 : 1) { result[i - 1] = out[j - 1]; i -= 1; j -= 1 }
        else if cost[i][j] == cost[i - 1][j] + 1 { i -= 1 } else { j -= 1 }
    }
    return result
}

if let i = args.firstIndex(of: "--slips"), i + 2 < args.count {
    // Which real words are typed for which, counted over a file of real typing: `--slips FILE OUT [--tenths 0,1,2]`
    // writes "typed meant count times-typed" for pairs seen five times or more. With --tenths only sentences
    // whose number ends in one of those digits are counted, so the decision can be learned from the others.
    guard let text = try? String(contentsOfFile: args[i + 1], encoding: .utf8) else { exit(1) }
    let tenths = args.firstIndex(of: "--tenths").flatMap { $0 + 1 < args.count ? Set(args[$0 + 1].split(separator: ",").compactMap { UInt64($0) }) : nil }
    var pairs: [String: Int] = [:], total: [String: Int] = [:]
    for line in text.split(whereSeparator: \.isNewline) {
        let halves = line.split(separator: "\t")
        guard halves.count == 2 else { continue }
        let id = halves[0].lowercased().utf8.reduce(UInt64(5381)) { ($0 &* 33) ^ UInt64($1) } % 1000
        if let tenths, !tenths.contains(id % 10) { continue }
        let meant = halves[0].lowercased().split(separator: " ").map(String.init), typed = halves[1].lowercased().split(separator: " ").map(String.init)
        guard meant.count == typed.count else { continue }
        for (m, t) in zip(meant, typed) where engine.lexicon.contains(t) {
            total[t, default: 0] += 1
            if m != t, engine.lexicon.contains(m) { pairs[t + " " + m, default: 0] += 1 }
        }
    }
    var out = "# Learned from real typing (136M Keystrokes dataset, Dhakal et al., CHI 2018, with the authors' permission):\n# a real word that was typed, the real word that was meant, how often that happened, and how often the first\n# word was typed in all. Pairs seen five times or more. Made by sandalphon-eval --slips; read by Engine.swift.\n"
    for (pair, n) in pairs.sorted(by: { $0.key < $1.key }) where n >= 5 {
        out += "\(pair) \(n) \(total[String(pair.split(separator: " ")[0])] ?? n)\n"
    }
    try? out.write(toFile: args[i + 2], atomically: true, encoding: .utf8)
    exit(0)
}
if let i = args.firstIndex(of: "--lookback-evidence"), i + 2 < args.count {
    // The same for look-back: one line per real word left as typed that has another word near it, with what the
    // engine knows once the next two words are there. `--lookback-evidence FILE OUT`.
    guard let text = try? String(contentsOfFile: args[i + 1], encoding: .utf8) else { exit(1) }
    // With --with-words each line also ends with the line number, the position and the two words, for experiments
    // that score the sentence another way. Such a file holds text from the typing data: it is never committed.
    let withWords = args.contains("--with-words")
    var out = "sentence\tright\tmistake\tapplied\t" + (Engine.lookBackNames + (judge == nil ? [] : ["doubt", "doubtOther", "doubtGap"])).joined(separator: "\t") + (withWords ? "\tline\tposition\ttyped\tbest" : "") + "\n"
    var lineNumber = -1
    for line in text.split(whereSeparator: \.isNewline) {
        lineNumber += 1
        let halves = line.split(separator: "\t")
        guard halves.count == 2 else { continue }
        let meant = halves[0].split(separator: " ").map(String.init), typed = halves[1].split(separator: " ").map(String.init)
        guard meant.count == typed.count, meant.count >= 3 else { continue }
        let id = halves[0].lowercased().utf8.reduce(UInt64(5381)) { ($0 &* 33) ^ UInt64($1) } % 1000
        for k in typed.indices where k + 1 < typed.count && engine.isKnown(typed[k].lowercased()) {
            let before = k == 0 ? ["<s>"] : meant[..<k].suffix(3).map { $0.lowercased() }
            let after = typed[(k + 1)...].prefix(2).map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }
            guard let e = engine.lookBackEvidence(typed: typed[k], left: Array(before), right: Array(after), before: Array(typed[..<k])) else { continue }
            let right = e.best == meant[k].lowercased() ? 1 : 0, mistake = meant[k].lowercased() != typed[k].lowercased() ? 1 : 0
            let applied = e.ruled.map { $0.lowercased() == e.best ? 1 : 2 } ?? 0
            out += "\(id)\t\(right)\t\(mistake)\t\(applied)\t" + e.numbers.map { String(format: "%.4f", $0) }.joined(separator: "\t")
                + (withWords ? "\t\(lineNumber)\t\(k)\t\(typed[k].lowercased())\t\(e.best)" : "") + "\n"
        }
    }
    try? out.write(toFile: args[i + 2], atomically: true, encoding: .utf8)
    exit(0)
}
if let i = args.firstIndex(of: "--evidence"), i + 2 < args.count {
    // For learning the decision to change a word: one line per typed word that is not a word, with what the
    // engine knows about its best correction, whether that correction is the word that was meant, and what the
    // engine does today. `--evidence FILE OUT`. The words before are taken as meant.
    guard let text = try? String(contentsOfFile: args[i + 1], encoding: .utf8) else { exit(1) }
    // `--with-words` adds the word typed, the best correction and the word meant at the end of each line.
    let withWords = args.contains("--with-words")
    var out = "sentence\tright\tmistake\tapplied\t" + Engine.evidenceNames.joined(separator: "\t") + (withWords ? "\ttyped\tbest\tmeant" : "") + "\n"
    for line in text.split(whereSeparator: \.isNewline) {
        let halves = line.split(separator: "\t")
        guard halves.count == 2 else { continue }
        let meant = halves[0].split(separator: " ").map(String.init), typed = halves[1].split(separator: " ").map(String.init)
        guard meant.count == typed.count, meant.count >= 3 else { continue }
        let id = halves[0].lowercased().utf8.reduce(UInt64(5381)) { ($0 &* 33) ^ UInt64($1) } % 1000
        for k in typed.indices {
            let before = k == 0 ? ["<s>"] : meant[..<k].suffix(3).map { $0.lowercased() }
            guard let e = engine.evidence(typed: typed[k], context: Array(before)) else { continue }
            let auto = engine.autocorrection(for: typed[k], context: Array(before))
            let right = e.best == meant[k].lowercased() ? 1 : 0, mistake = meant[k].lowercased() != typed[k].lowercased() ? 1 : 0
            let applied = auto.map { $0.lowercased() == e.best ? 1 : 2 } ?? 0
            out += "\(id)\t\(right)\t\(mistake)\t\(applied)\t" + e.numbers.map { String(format: "%.4f", $0) }.joined(separator: "\t")
                + (withWords ? "\t\(typed[k])\t\(e.best)\t\(meant[k].lowercased())" : "") + "\n"
        }
    }
    try? out.write(toFile: args[i + 2], atomically: true, encoding: .utf8)
    exit(0)
}
if args.last == "--real" {
    FileHandle.standardError.write(Data("--real needs a file\n".utf8))
    exit(1)
}
if let i = args.firstIndex(of: "--real"), i + 1 < args.count {
    // Real typing: lines of "what was meant<TAB>what was typed", word for word, from real people. Each line is
    // typed through a whole session (corrections and look-back) and compared with what was meant.
    /// Stops the run: a scorecard from a file that could not be read would show no damage at all.
    func fail(_ why: String) -> Never { FileHandle.standardError.write(Data((why + "\n").utf8)); exit(1) }
    guard let text = try? String(contentsOfFile: args[i + 1], encoding: .utf8) else { fail("cannot read \(args[i + 1])") }
    // An option spelled wrong must not pass for one left out ("--as-gvien" would score this engine instead).
    let options: Set<String> = ["--real", "--verbose", "--diagnose", "--limit", "--mistakes-per-1000", "--correct-words-beside-a-mistake", "--as-given", "--write", "--judge", "--steer"]
    if let odd = args.first(where: { $0.hasPrefix("--") && !options.contains($0) }) { fail("unknown option \(odd)") }
    /// The number after an option, if it is there and within `range`.
    func number(_ name: String, _ range: ClosedRange<Double>, default d: Double) -> Double {
        guard let k = args.firstIndex(of: name) else { return d }
        guard k + 1 < args.count, let v = Double(args[k + 1]), range.contains(v) else { fail("\(name) needs a number from \(range.lowerBound) to \(range.upperBound)") }
        return v
    }
    let perThousand = number("--mistakes-per-1000", 0...1000, default: 20.2)
    let besideMistake = number("--correct-words-beside-a-mistake", 0...100, default: 12.6) / 100
    var limit = Int.max
    if let k = args.firstIndex(of: "--limit") {
        guard k + 1 < args.count, let n = Int(args[k + 1]), n > 0 else { fail("--limit needs a whole number above 0") }
        limit = n
    }
    let shared = try Engine(lexicon: engine.lexicon, dataDirectory: dataDir)
    shared.steer(steering)
    shared.reader = judge
    /// What kind of mistake turned `a` (meant) into `b` (typed).
    func kind(_ a: String, _ b: String) -> String {
        let x = Array(a), y = Array(b)
        if x.count == y.count {
            let diff = x.indices.filter { x[$0] != y[$0] }
            if diff.count == 1 { return "one wrong letter" }
            if diff.count == 2, diff[1] == diff[0] + 1, x[diff[0]] == y[diff[1]], x[diff[1]] == y[diff[0]] { return "two letters swapped" }
            if x.sorted() == y.sorted() { return "letters in the wrong order" }
        }
        if a.replacingOccurrences(of: "'", with: "") == b { return "apostrophe missing" }
        if y.count + 1 == x.count {
            for k in x.indices where Array(x[..<k] + x[(k + 1)...]) == y {
                if k == 0 { return "first letter missing" }
                if k == x.count - 1 { return "last letter missing" }
                return k > 0 && x[k] == x[k - 1] || k + 1 < x.count && x[k] == x[k + 1] ? "one of a double letter missing" : "letter missing"
            }
        }
        if y.count == x.count + 1 {
            for k in y.indices where Array(y[..<k] + y[(k + 1)...]) == x {
                return k > 0 && y[k] == y[k - 1] || k + 1 < y.count && y[k] == y[k + 1] ? "letter doubled" : "extra letter"
            }
        }
        return "several slips"
    }
    var byKind: [String: [Int]] = [:], byLength: [String: [Int]] = [:], byForm: [String: [Int]] = [:]
    var intact = 0, damaged = 0, added = 0, uneven = 0, lines = 0, perfect = 0, clean = 0, cleanKept = 0
    var wrongs: [String: Int] = [:], lefts: [String: Int] = [:], harms: [String: Int] = [:]
    var unknownMeant = 0 // mistakes that are not words and whose intended word the dictionary does not hold either
    // Mistakes that are the right word with a punctuation key beside it ("up/" at the end of a sentence, where the
    // full stop was missed). The typing data strips the full stop from what was meant, so these count as mistakes
    // left, though nothing should change them.
    var strayKey = 0
    // Mistakes that are not words, leaving out those two kinds: how many, and how many of them were fixed.
    var reachable = 0, reachableFixed = 0
    let strays = CharacterSet(charactersIn: ",./\\;[]-'")
    // Correct words and the wrong changes made to them (damaged words, and words added or split), kept apart for
    // sentences with a mistake [0] and without [1]: the two are damaged at different rates.
    var correct = [0, 0], changed = [0, 0]
    var splitMistakes = 0 // words added or split in a sentence with a mistake, beyond the mistakes already counted wrong
    func bucket(_ w: String) -> String { w.count <= 3 ? "1-3 letters" : w.count <= 5 ? "4-5 letters" : w.count <= 7 ? "6-7 letters" : "8+ letters" }
    func count(_ a: String, _ b: String, _ column: Int) {
        byKind[kind(a, b), default: [0, 0, 0]][column] += 1
        byLength[bucket(a), default: [0, 0, 0]][column] += 1
        byForm[engine.isKnown(b) ? "what was typed is a word" : "what was typed is not a word", default: [0, 0, 0]][column] += 1
    }
    var severalLeft: [String] = []
    // --diagnose: for every mistake not fixed, was the word that was meant found by the search at all, and where
    // did it rank? (The words before it are taken as meant, so this is the search at its best.)
    let diagnose = args.contains("--diagnose"), given = args.contains("--as-given")
    // --write OUT: the lines with what came out as a third column, to compare with another corrector's (--as-given).
    // Such a file holds text from the typing data: it is never committed.
    let writing = args.contains("--write")
    if let k = args.firstIndex(of: "--write"), k + 1 >= args.count || args[k + 1].hasPrefix("--") { fail("--write needs a file to write to") }
    var written = ""
    var why: [String: [String: Int]] = [:], examples: [String: [String: Int]] = [:]
    // SANDALPHON_MISSES=FILE: every miss, one per line (reason, typed as typed, meant, words before), for analysis.
    // The file holds sentences' words: write it outside the repository and delete it afterwards.
    let dumpMisses = ProcessInfo.processInfo.environment["SANDALPHON_MISSES"] != nil
    var missLines: [String] = []
    var original: [String: String] = [:]
    func miss(_ meant: String, _ was: String, _ before: [String], wrong: Bool) {
        let list = engine.ranked(was, context: before)
        let place = list.firstIndex { $0.key == meant }
        var reason: String
        if engine.isKnown(was) { reason = place == nil ? "typed is a word; meant not found" : (place == 0 ? "typed is a word; meant ranked 1st" : "typed is a word; meant ranked lower") }
        else if !engine.isKnown(meant) { reason = "meant is not in the dictionary" }
        else if let place { reason = place == 0 ? "found, ranked 1st, not applied" : (place < 3 ? "found, ranked 2nd-3rd" : "found, ranked 4th or lower") }
        else { reason = "not found by the search" }
        if wrong { reason += " [changed to another word]" }
        for key in ["all", "kind: " + kind(meant, was), "length: " + bucket(meant)] { why[key, default: [:]][reason, default: 0] += 1 }
        // The ones the first scorecard row counts: not a word as typed, a dictionary word meant, no stray key.
        if !engine.isKnown(was), engine.isKnown(meant), was.trimmingCharacters(in: strays) != meant {
            why["fixable, not a word as typed", default: [:]][reason, default: 0] += 1
        }
        examples[reason, default: [:]]["\(was) (\(meant))", default: 0] += 1
        if dumpMisses { missLines.append("\(reason)\t\(original[was] ?? was)\t\(meant)\t\(before.joined(separator: " "))") }
    }
    let started = Date()
    var keysTyped = 0
    for line in text.split(whereSeparator: \.isNewline).prefix(limit) {
        let halves = line.split(separator: "\t", omittingEmptySubsequences: false)
        if given, halves.count != 3 { fail("--as-given needs three columns on every line (meant, typed, what came out): \(halves.count) found") }
        // --as-given: a third column holds what another corrector made of the line (scripts/apple-baseline.swift),
        // and is scored in place of this engine's own output.
        guard halves.count == (given ? 3 : 2) else { continue }
        // Capitals are typed as they were, and compared without case.
        let words = halves[0].lowercased().split(separator: " ").map(String.init)
        let typedCased = halves[1].split(separator: " ").map(String.init), typed = typedCased.map { $0.lowercased() }
        guard words.count == typed.count, words.count >= 3 else { continue }
        let session = TypingSession(engine: shared) // nothing is learned, so one engine serves every line
        session.capitalizeSentences = false
        session.learningEnabled = false
        session.suggestionsEnabled = false
        let keys = typedCased.joined(separator: " ") + " "
        keysTyped += keys.count
        let made = given ? String(halves[2]) : session.simulate(typing: keys)
        if writing { written += "\(halves[0])\t\(halves[1])\t\(made.trimmingCharacters(in: .whitespaces))\n" }
        let produced = made.lowercased().split(separator: " ").map(String.init)
        if produced.count != words.count { uneven += 1 }
        let out = aligned(words, produced)
        let hadSlip = words != typed
        if hadSlip { lines += 1 } else { clean += 1 }
        // Anything that came out beyond the words meant (a word split in two, a word added) is damage too.
        var right = produced.count <= words.count
        if produced.count > words.count {
            added += produced.count - words.count
            harms["(a word was added or split)", default: 0] += produced.count - words.count
        }
        for k in words.indices {
            // Names and other words the engine capitalises are compared without case; apostrophes it adds count as right.
            if words[k] != typed[k] {
                count(words[k], typed[k], 0)
                if !engine.isKnown(typed[k]), !engine.isKnown(words[k]) { unknownMeant += 1 }
                if !engine.isKnown(typed[k]), typed[k].trimmingCharacters(in: strays) == words[k] { strayKey += 1 }
                if !engine.isKnown(typed[k]), engine.isKnown(words[k]), typed[k].trimmingCharacters(in: strays) != words[k] {
                    reachable += 1
                    if out[k] == words[k] { reachableFixed += 1 }
                }
                if out[k] == words[k] { count(words[k], typed[k], 1) } else {
                    right = false
                    if diagnose {
                        if dumpMisses { original[typed[k]] = typedCased[k] }
                        miss(words[k], typed[k], Array(words[..<k].suffix(3)), wrong: out[k] != typed[k])
                    }
                    if out[k] != typed[k] {
                        count(words[k], typed[k], 2)
                        wrongs["\(typed[k])->\(out[k] ?? "(gone)") (\(words[k]))", default: 0] += 1
                    } else {
                        lefts["\(typed[k]) (\(words[k]))", default: 0] += 1
                        if kind(words[k], typed[k]) == "several slips", !engine.isKnown(typed[k]) { severalLeft.append("\(typed[k]) (\(words[k]))") }
                    }
                }
            } else if out[k] == words[k] {
                intact += 1
                correct[hadSlip ? 0 : 1] += 1
            } else {
                damaged += 1
                correct[hadSlip ? 0 : 1] += 1
                changed[hadSlip ? 0 : 1] += 1
                right = false
                harms["\(words[k])->\(out[k] ?? "(gone)")", default: 0] += 1
            }
        }
        // A word added or split is one wrong change. In a sentence with a mistake it belongs to the mistake
        // ("thankyou" made two words). Lining the words up has usually counted it already, as a mistake that came
        // out wrong or a correct word changed; only what is left over is added here.
        if produced.count > words.count {
            // (Only a piece of the word that was split: an unrelated change elsewhere in the line is its own.)
            let counted = words.indices.filter { k in
                guard let piece = out[k], piece != words[k], piece != typed[k] else { return false }
                return typed[k].hasPrefix(piece) || typed[k].hasSuffix(piece) || words[k].hasPrefix(piece) || words[k].hasSuffix(piece)
            }.count
            let extra = max(0, produced.count - words.count - counted)
            if hadSlip { splitMistakes += extra } else { changed[1] += extra }
        }
        if hadSlip { if right { perfect += 1 } } else if right { cleanKept += 1 }
    }
    let seconds = Date().timeIntervalSince(started)
    if writing, let k = args.firstIndex(of: "--write") {
        do { try written.write(toFile: args[k + 1], atomically: true, encoding: .utf8) } catch { fail("cannot write \(args[k + 1])") }
    }
    if lines + clean == 0 { fail("no usable lines in \(args[i + 1]) (meant<TAB>typed, the same number of words on both sides)") }
    func show(_ title: String, _ table: [String: [Int]]) {
        print(title)
        for (key, b) in table.sorted(by: { $0.value[0] > $1.value[0] }) {
            let pad = key.padding(toLength: 30, withPad: " ", startingAt: 0)
            print(String(format: "  %@ %7d  fixed %5.1f%%  wrong %4.1f%%  left %5.1f%%", pad, b[0], 100 * Double(b[1]) / Double(b[0]),
                         100 * Double(b[2]) / Double(b[0]), 100 * Double(b[0] - b[1] - b[2]) / Double(b[0])))
        }
    }
    show("by kind of mistake:", byKind)
    show("by length of the word that was meant:", byLength)
    show("by what was typed:", byForm)
    let all = byLength.values.reduce([0, 0, 0]) { [$0[0] + $1[0], $0[1] + $1[1], $0[2] + $1[2]] }
    print(String(format: "real typing: %d mistakes  fixed %.1f%%  wrong %.1f%%  left %.1f%%;  correctly typed words: %d, damaged %d (%.3f%%)", all[0],
                 100 * Double(all[1]) / Double(max(all[0], 1)), 100 * Double(all[2]) / Double(max(all[0], 1)),
                 100 * Double(all[0] - all[1] - all[2]) / Double(max(all[0], 1)), intact + damaged, damaged,
                 100 * Double(damaged) / Double(max(intact + damaged, 1))))
    print(String(format: "  sentences with a mistake: %d, came out right: %.1f%%; sentences typed without one: %d, left as typed: %.2f%% (capitals not compared)",
                 lines, 100 * Double(perfect) / Double(max(lines, 1)), clean, 100 * Double(cleanKept) / Double(max(clean, 1))))
    print(String(format: "  sentences whose word count changed (lined up before scoring): %d, words added or split: %d;  %.1f µs per key", uneven, added, seconds * 1e6 / Double(max(keysTyped, 1))))
    // The release scorecard (docs/BENCHMARKS.md). The benchmark file holds as many sentences with a mistake as
    // without. People leave about 20 mistakes in every 1,000 words, and about an eighth of their correct words sit
    // in a sentence that has one, so the rates are weighed back to that. A word added or split counts as a wrong change.
    let non = byForm["what was typed is not a word"] ?? [0, 0, 0], real = byForm["what was typed is a word"] ?? [0, 0, 0]
    func pct(_ a: Int, _ b: Int) -> Double { 100 * Double(a) / Double(max(b, 1)) }
    let wrongRate = Double(all[2] + splitMistakes) / Double(max(all[0], 1)), damageRate = Double(damaged) / Double(max(intact + damaged, 1))
    let changeRate = besideMistake * Double(changed[0]) / Double(max(correct[0], 1)) + (1 - besideMistake) * Double(changed[1]) / Double(max(correct[1], 1))
    print("scorecard (target in brackets):")
    // The target is on the ones that can be fixed: a word the dictionary does not hold cannot be put there, and a
    // correct word with a stray punctuation key beside it ("up/") is left alone on purpose.
    print(String(format: "  mistakes that are not words, fixed:   %5.1f%%  [85%%]   of those that can be fixed (%.1f%% of all of them; for %.1f%% the word meant is not in the dictionary, %.1f%% are the right word with a stray punctuation key beside it)",
                 pct(reachableFixed, reachable), pct(non[1], non[0]), pct(unknownMeant, non[0]), pct(strayKey, non[0])))
    print(String(format: "  mistakes that are real words, fixed:  %5.1f%%  [25-30%%]   (%.0f%% of all mistakes)", pct(real[1], real[0]), pct(real[0], all[0])))
    // Without both kinds of sentence (a run cut short with --limit) most of the weight would rest on nothing.
    if correct[0] == 0 || correct[1] == 0 || all[0] == 0 {
        print("  wrong changes per 1,000 words typed:    n/a   [1.0 or fewer]   (needs sentences with a mistake and without)")
    } else {
        print(String(format: "  wrong changes per 1,000 words typed:  %5.2f   [1.0 or fewer]   (%.2f to mistakes, %.2f to correct words)",
                     wrongRate * perThousand + changeRate * (1000 - perThousand), wrongRate * perThousand, changeRate * (1000 - perThousand)))
    }
    print(String(format: "  correct words damaged:                %5.3f%% [0.14%% or less]   (as the benchmark file mixes them)", 100 * damageRate))
    // (Nothing was typed through the engine when the output was given.)
    if !given { print(String(format: "  engine time per key:                  %5.1f µs  [never noticeable: flag anything near 1,000 µs]", seconds * 1e6 / Double(max(keysTyped, 1)))) }
    if let path = ProcessInfo.processInfo.environment["SANDALPHON_MISSES"] {
        try? (missLines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }
    if diagnose {
        print("mistakes not fixed, by why:")
        for (key, reasons) in why.sorted(by: { $0.value.values.reduce(0, +) > $1.value.values.reduce(0, +) }) {
            let n = reasons.values.reduce(0, +)
            print(String(format: "  %@ (%d, %.1f%% of all mistakes)", key, n, 100 * Double(n) / Double(max(all[0], 1))))
            for (reason, c) in reasons.sorted(by: { $0.value > $1.value }) {
                print(String(format: "      %6d  %5.1f%%  %@", c, 100 * Double(c) / Double(max(all[0], 1)), reason))
            }
        }
    }
    if diagnose, args.contains("--verbose") {
        for (reason, pairs) in examples.sorted(by: { $0.value.values.reduce(0, +) > $1.value.values.reduce(0, +) }) {
            print("  e.g. \(reason) (\(pairs.count) different):", pairs.sorted { $0.value > $1.value }.prefix(45).map { "\($0.key) x\($0.value)" }.joined(separator: ", "))
        }
    }
    if args.contains("--verbose") {
        func top(_ t: [String: Int], _ n: Int) -> String { t.sorted { $0.value > $1.value }.prefix(n).map { "\($0.key) x\($0.value)" }.joined(separator: ", ") }
        print("  most often wrong:", top(wrongs, 40))
        print("  most often left:", top(lefts, 60))
        print("  most often damaged:", top(harms, 40))
        print("  several slips left (\(severalLeft.count)):", severalLeft.prefix(220).joined(separator: ", "))
    }
    exit(0)
}
if let i = args.firstIndex(of: "--testset"), i + 1 < args.count {
    // Lines of "right: wrong1 wrong2 ...": isolated human misspellings, no context.
    let text = (try? String(contentsOfFile: args[i + 1], encoding: .utf8)) ?? ""
    var n = 0, fixed = 0, wrong = 0, left = 0, top3 = 0, known = 0
    var wrongs: [String] = [], lefts: [String] = []
    // Per length of the typed word: [count, fixed, wrong].
    var byLength: [String: [Int]] = [:]
    func bucket(_ w: String) -> String { w.count <= 4 ? " 1-4" : w.count <= 7 ? " 5-7" : w.count <= 10 ? " 8-10" : "11+" }
    for line in text.split(separator: "\n") {
        let parts = line.split(separator: ":")
        guard parts.count == 2 else { continue }
        let right = parts[0].trimmingCharacters(in: .whitespaces)
        for w in parts[1].split(separator: " ").map(String.init) where w != right {
            n += 1
            if engine.isKnown(w.lowercased()) { known += 1 }
            let got = engine.autocorrection(for: w, context: [])
            let options = engine.analyze(typed: w, context: [], eager: true).suggestions.map { $0.text.lowercased() }
            if got?.lowercased() == right.lowercased() || options.contains(right.lowercased()) { top3 += 1 }
            byLength[bucket(w), default: [0, 0, 0]][0] += 1
            if let got { byLength[bucket(w)]![got.lowercased() == right.lowercased() ? 1 : 2] += 1 }
            if let got {
                if got.lowercased() == right.lowercased() { fixed += 1 } else { wrong += 1; if wrongs.count < 30 { wrongs.append("\(w)->\(got) (\(right))") } }
            } else { left += 1; if lefts.count < 40 { lefts.append("\(w) (\(right)) [\(options.joined(separator: "|"))]") } }
        }
    }
    func pc(_ a: Int) -> String { String(format: "%.1f%%", 100 * Double(a) / Double(max(n, 1))) }
    print("\(n) misspellings: fixed automatically \(pc(fixed)), changed to the wrong word \(pc(wrong)), left alone \(pc(left)); right answer offered \(pc(top3)); \(pc(known)) are themselves real words")
    if args.contains("--lengths") {
        for key in byLength.keys.sorted() {
            let b = byLength[key]!
            print(String(format: "  %@ letters: %5d  fixed %.1f%%  wrong %.1f%%", key, b[0], 100 * Double(b[1]) / Double(b[0]), 100 * Double(b[2]) / Double(b[0])))
        }
    }
    if args.contains("--verbose") {
        print("  wrong:", wrongs.joined(separator: ", "))
        print("  left:", lefts.joined(separator: ", "))
    }
    exit(0)
}
if let i = args.firstIndex(of: "--reconsider"), i + 5 < args.count {
    // --reconsider typed left2 left1 right1 right2
    print(engine.reconsider(typed: args[i + 1], current: args[i + 1], left: [args[i + 2], args[i + 3]], right: [args[i + 4], args[i + 5]]) ?? "(keep)")
    exit(0)
}
if let i = args.firstIndex(of: "--retro"), i + 1 < args.count {
    // Held-out sentences: how often is a correct word changed, and how often is a planted slip repaired?
    let text = (try? String(contentsOfFile: args[i + 1], encoding: .utf8)) ?? ""
    var checked = 0, changedGood = 0, planted = 0, repaired = 0, misrepaired = 0
    var bad: [String] = [], good: [String] = [], missed: [String] = []
    let swaps: [String: String] = ["from": "form", "their": "there", "then": "than", "than": "then", "your": "you",
                                   "were": "where", "with": "wit", "the": "teh", "what": "waht", "going": "gong",
                                   "think": "thing", "know": "now", "want": "wnat", "have": "hvae", "that": "taht",
                                   "this": "thsi", "good": "god", "just": "jsut", "about": "abut", "here": "her",
                                   "they": "the", "time": "tim", "like": "lik", "right": "rihgt", "really": "relly"]
    for line in text.split(separator: "\n").prefix(40000) {
        let words = line.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
            .split(whereSeparator: { !($0.isLetter || $0 == "'") }).map(String.init)
        guard words.count >= 4, words.allSatisfy({ engine.lexicon.contains($0) }) else { continue }
        for k in 0..<(words.count - 1) {
            let left = Array((["<s>"] + words[..<k]).suffix(2)), right = Array(words[(k + 1)...].prefix(2))
            checked += 1
            let firstLook = engine.reconsider(typed: words[k], current: words[k], left: left, right: Array(right.prefix(1)))
            if let alt = firstLook ?? (right.count > 1 ? engine.reconsider(typed: words[k], current: words[k], left: left, right: right) : nil) {
                changedGood += 1
                if bad.count < 40 { bad.append("\(left.joined(separator: " ")) [\(words[k])->\(alt)] \(right.joined(separator: " "))") }
            }
            if let slip = swaps[words[k]] {
                planted += 1
                // What the forward pass would have left in the text for this slip.
                let forward = engine.autocorrection(for: slip, context: left) ?? slip
                if forward.lowercased() == words[k] { repaired += 1; continue }
                let alt = engine.reconsider(typed: slip, current: forward, left: left, right: right)
                if alt?.lowercased() == words[k] { repaired += 1; if good.count < 12 { good.append("\(slip)->\(alt!)") } }
                else if let alt { misrepaired += 1; if missed.count < 15 { missed.append("\(slip)->\(alt) (\(words[k]))") } }
            }
        }
    }
    print("correct words re-examined: \(checked), wrongly changed: \(changedGood) (\(String(format: "%.3f", 100 * Double(changedGood) / Double(max(checked, 1))))%)")
    print("  ", bad.joined(separator: " | "))
    print("planted slips: \(planted), ended up right: \(repaired) (\(100 * repaired / max(planted, 1))%), changed to something else: \(misrepaired)")
    print("  ", good.joined(separator: ", "), "||", missed.joined(separator: ", "))
    exit(0)
}
if let i = args.firstIndex(of: "--confusables"), i + 1 < args.count {
    // Held-out sentences: for each word in a confusable set, is a correct use ever changed, and when another
    // member of its set is planted in its place, is it put right?
    let text = (try? String(contentsOfFile: args[i + 1], encoding: .utf8)) ?? ""
    let sets = [["their", "there", "they're"], ["your", "you're"], ["its", "it's"], ["then", "than"], ["loose", "lose"],
                ["to", "too"], ["affect", "effect"], ["who's", "whose"], ["were", "where", "we're"]]
    var setOf: [String: Int] = [:]
    for (n, set) in sets.enumerated() { for w in set { setOf[w] = n } }
    var uses = [Int](repeating: 0, count: sets.count), changed = uses, planted = uses, fixed = uses, wrong = uses
    var examples: [String] = []
    var checked = 0
    for line in text.split(separator: "\n").prefix(Int(ProcessInfo.processInfo.environment["CONF_LINES"] ?? "") ?? 200000) {
        let words = line.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
            .split(whereSeparator: { !($0.isLetter || $0 == "'") }).map(String.init)
        guard words.count >= 4, words.allSatisfy({ engine.lexicon.contains($0) }) else { continue }
        for k in 0..<(words.count - 1) {
            guard let n = setOf[words[k]] else { continue }
            checked += 1
            let left = Array((["<s>"] + words[..<k]).suffix(2)), right = Array(words[(k + 1)...].prefix(2))
            uses[n] += 1
            // The app looks once when one word follows and again when two do; either can change the word.
            let firstLook = engine.reconsider(typed: words[k], current: words[k], left: left, right: Array(right.prefix(1)))
            if let alt = firstLook ?? (right.count > 1 ? engine.reconsider(typed: words[k], current: words[k], left: left, right: right) : nil) {
                changed[n] += 1
                if examples.count < 40 { examples.append("\(left.joined(separator: " ")) [\(words[k])->\(alt)] \(right.joined(separator: " "))") }
            }
            for other in sets[n] where other != words[k] {
                planted[n] += 1
                let alt = (engine.reconsider(typed: other, current: other, left: left, right: Array(right.prefix(1)))
                    ?? (right.count > 1 ? engine.reconsider(typed: other, current: other, left: left, right: right) : nil))?.lowercased()
                if alt == words[k] { fixed[n] += 1 } else if alt != nil { wrong[n] += 1 }
            }
        }
    }
    func pct(_ a: Int, _ b: Int) -> String { String(format: "%.2f%%", 100 * Double(a) / Double(max(b, 1))) }
    print("set                       correct uses  changed          planted  fixed            wrong")
    for (n, set) in sets.enumerated() {
        print(set.joined(separator: "/").padding(toLength: 26, withPad: " ", startingAt: 0)
              + String(uses[n]).padding(toLength: 14, withPad: " ", startingAt: 0)
              + "\(changed[n]) (\(pct(changed[n], uses[n])))".padding(toLength: 17, withPad: " ", startingAt: 0)
              + String(planted[n]).padding(toLength: 9, withPad: " ", startingAt: 0)
              + "\(fixed[n]) (\(pct(fixed[n], planted[n])))".padding(toLength: 17, withPad: " ", startingAt: 0)
              + "\(wrong[n])")
    }
    let tu = uses.reduce(0, +), tc = changed.reduce(0, +), tp = planted.reduce(0, +), tf = fixed.reduce(0, +)
    print("total: \(tu) correct uses, \(tc) changed (\(pct(tc, tu))); \(tp) planted, \(tf) fixed (\(pct(tf, tp))), \(wrong.reduce(0, +)) wrong")
    if args.contains("--verbose") { print("  ", examples.joined(separator: " | ")) }
    exit(0)
}
if let i = args.firstIndex(of: "--context"), i + 1 < args.count {
    // Real misspellings inside real sentences (Holbrook corpus format: <ERR targ=right> wrong </ERR>).
    // Each line is typed through a fresh session; every word is then compared with what the writer meant.
    let raw = (try? String(contentsOfFile: args[i + 1], encoding: .isoLatin1)) ?? ""
    let verbose = args.contains("--verbose")
    var nonword = (n: 0, fixed: 0, wrong: 0), realword = (n: 0, fixed: 0, wrong: 0)
    var good = 0, goodChanged = 0, lines = 0, skipped = 0, confusableReal = 0
    var wrongs: [String] = [], lefts: [String] = [], harms: [String] = []
    func bare(_ s: String) -> String { s.lowercased().trimmingCharacters(in: CharacterSet.letters.inverted.subtracting(CharacterSet(charactersIn: "'"))) }
    for line in raw.split(separator: "\n") {
        var typed: [String] = [], meant: [String?] = []   // meant nil = not scored
        var rest = Substring(line)
        var ok = true
        while !rest.isEmpty {
            if let open = rest.range(of: "<ERR targ=") {
                for w in rest[..<open.lowerBound].split(separator: " ") { typed.append(String(w)); meant.append(String(w)) }
                guard let gt = rest[open.upperBound...].firstIndex(of: ">"), let close = rest.range(of: "</ERR>") else { ok = false; break }
                let target = rest[open.upperBound..<gt].trimmingCharacters(in: .whitespaces)
                let wrong = rest[rest.index(after: gt)..<close.lowerBound].split(separator: " ").map(String.init)
                if wrong.count == 1 && !target.contains(" ") { typed.append(wrong[0]); meant.append("\u{1}" + target) }
                else { for w in wrong { typed.append(w); meant.append(nil) } }
                rest = rest[close.upperBound...]
            } else {
                for w in rest.split(separator: " ") { typed.append(String(w)); meant.append(String(w)) }
                rest = ""
            }
        }
        guard ok, typed.count >= 3, typed.contains(where: { $0.contains(where: \.isLetter) }) else { continue }
        // Punctuation is its own token in the corpus; attach it to the word before, as a person would type it.
        var words: [String] = [], targets: [String?] = []
        for (w, m) in zip(typed, meant) {
            if !w.contains(where: { $0.isLetter || $0.isNumber }), !words.isEmpty { words[words.count - 1] += w }
            else { words.append(w); targets.append(m) }
        }
        let session = TypingSession(engine: engine)
        session.learningEnabled = false
        // A look-back fix is applied just before the next key; the last words of a line have none, so the
        // line ends with an extra space, as if the writer had carried on.
        let out = session.simulate(typing: words.joined(separator: " ") + "  ").split(separator: " ").map(String.init)
        lines += 1
        guard out.count == words.count else { skipped += 1; continue }
        for k in 0..<words.count {
            guard let m = targets[k] else { continue }
            let got = bare(out[k]), was = bare(words[k])
            if m.hasPrefix("\u{1}") {
                let want = bare(String(m.dropFirst()))
                guard want != was, !want.isEmpty else { continue }
                let isReal = engine.lexicon.contains(was)
                if isReal { realword.n += 1 } else { nonword.n += 1 }
                if isReal, engine.isConfusable(was), engine.isConfusable(want) { confusableReal += 1 }
                if got == want { if isReal { realword.fixed += 1 } else { nonword.fixed += 1 } }
                else if got != was {
                    if isReal { realword.wrong += 1 } else { nonword.wrong += 1 }
                    if wrongs.count < 60 { wrongs.append("\(was)->\(got) (\(want))") }
                } else if !isReal, lefts.count < 80 { lefts.append("\(was) (\(want))") }
            } else {
                good += 1
                if got != was { goodChanged += 1; if harms.count < 90 { harms.append("\(k > 0 ? words[k - 1] : "^") [\(was)->\(got)] \(k + 1 < words.count ? words[k + 1] : "$")") } }
            }
        }
    }
    func pct(_ a: Int, _ b: Int) -> String { String(format: "%.1f%%", 100 * Double(a) / Double(max(b, 1))) }
    print("sentences: \(lines) (\(skipped) skipped: word count changed)")
    print("misspellings that are not words: \(nonword.n)  fixed \(pct(nonword.fixed, nonword.n))  wrong \(pct(nonword.wrong, nonword.n))  left \(pct(nonword.n - nonword.fixed - nonword.wrong, nonword.n))")
    print("wrong words that are real words:  \(realword.n)  fixed \(pct(realword.fixed, realword.n))  wrong \(pct(realword.wrong, realword.n))")
    print("  of which both words are in a confusable set: \(confusableReal)")
    print("correct words: \(good)  changed \(goodChanged) (\(pct(goodChanged, good)))")
    if verbose {
        print("  wrong:", wrongs.joined(separator: ", "))
        print("  left:", lefts.joined(separator: ", "))
        print("  harmed:", harms.joined(separator: ", "))
    }
    exit(0)
}
if let i = args.firstIndex(of: "--type"), i + 1 < args.count {
    let session = TypingSession(engine: engine)
    print(session.simulate(typing: args[i + 1]))
    print("suggestions:", session.suggestions.map { $0.text })
    exit(0)
}

// 1. Real words must be left alone.
var changed: [String] = []
for w in engine.lexicon.words.prefix(40_000) {
    if let fix = engine.autocorrection(for: w, context: []), fix.lowercased() != w { changed.append("\(w)->\(fix)") }
}
print("real words changed: \(changed.count) of 40000  \(changed.prefix(30))")

// 2. Synthetic slips on common words.
struct RNG: RandomNumberGenerator {
    var state: UInt64 = 0x9E3779B97F4A7C15
    mutating func next() -> UInt64 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return state
    }
}
let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map { Array($0) }
func neighbour(_ c: Character, _ rng: inout RNG) -> Character {
    for row in rows {
        if let i = row.firstIndex(of: c) {
            let options = [i - 1, i + 1].filter { $0 >= 0 && $0 < row.count }
            return row[options.randomElement(using: &rng)!]
        }
    }
    return c
}
func slip(_ w: String, _ rng: inout RNG) -> String {
    var c = Array(w)
    let i = Int.random(in: 1..<c.count, using: &rng)
    switch Int.random(in: 0..<5, using: &rng) {
    case 0: c[i] = neighbour(c[i], &rng)
    case 1: if i + 1 < c.count { c.swapAt(i, i + 1) } else { c.swapAt(i - 1, i) }
    case 2: c.remove(at: i)
    case 3: c.insert(c[i], at: i)
    default: c.insert(neighbour(c[i], &rng), at: i)
    }
    return String(c)
}
var rng = RNG()
if let i = args.firstIndex(of: "--blind"), i + 1 < args.count {
    // Typing without looking: real sentences with slips of many kinds planted in them, typed through a whole
    // session (corrections and look-back), then compared word by word with what was meant.
    let text = (try? String(contentsOfFile: args[i + 1], encoding: .utf8)) ?? ""
    let rate = args.firstIndex(of: "--rate").flatMap { Double(args[$0 + 1]) } ?? 0.15
    let lexicon = engine.lexicon
    let vowels: [Character] = ["a", "e", "i", "o", "u"]
    // The kinds of slip, with how often each is planted. The first five are single finger slips; the rest are
    // what fast, unwatched typing adds on top.
    let kinds: [(name: String, weight: Int)] = [
        ("neighbouring key", 16), ("two letters swapped", 16), ("letter missing", 14), ("letter doubled", 8),
        ("extra neighbouring key", 8), ("letter two places early", 6), ("wrong vowel", 6), ("last letter missing", 6),
        ("two slips in one word", 8), ("space missing", 6), ("space doubled", 6),
    ]
    let totalWeight = kinds.reduce(0) { $0 + $1.weight }
    func plant(_ w: String, _ kind: String) -> String {
        var c = Array(w)
        switch kind {
        case "neighbouring key": let k = Int.random(in: 0..<c.count, using: &rng); c[k] = neighbour(c[k], &rng)
        case "two letters swapped": if c.count >= 2 { let k = Int.random(in: 0..<(c.count - 1), using: &rng); c.swapAt(k, k + 1) }
        case "letter missing": if c.count >= 3 { c.remove(at: Int.random(in: 1..<(c.count - 1), using: &rng)) }
        case "letter doubled": let k = Int.random(in: 0..<c.count, using: &rng); c.insert(c[k], at: k)
        case "extra neighbouring key": let k = Int.random(in: 1...c.count, using: &rng); c.insert(neighbour(c[k - 1], &rng), at: k)
        case "letter two places early":
            if c.count >= 4 { let k = Int.random(in: 2..<c.count, using: &rng); let ch = c.remove(at: k); c.insert(ch, at: k - 2) }
        case "wrong vowel":
            let at = c.indices.filter { vowels.contains(c[$0]) }
            if let k = at.randomElement(using: &rng) { c[k] = vowels.filter { $0 != c[k] }.randomElement(using: &rng)! }
        case "last letter missing": if c.count >= 3 { c.removeLast() }
        case "two slips in one word":
            let once = slip(w, &rng)
            return once.count >= 2 ? slip(once, &rng) : once
        default: break
        }
        return String(c)
    }
    // [planted, fixed, wrong] by kind of slip, by length of the intended word, and by whether the slip is itself a word.
    var byKind: [String: [Int]] = [:], byLength: [String: [Int]] = [:], byForm: [String: [Int]] = [:]
    var intact = 0, damaged = 0, uneven = 0, lines = 0, perfect = 0
    var wrongs: [String] = [], lefts: [String] = [], harms: [String] = []
    func bucket(_ w: String) -> String { w.count <= 3 ? "1-3 letters" : w.count <= 5 ? "4-5 letters" : w.count <= 7 ? "6-7 letters" : "8+ letters" }
    func count(_ kind: String, _ word: String, _ form: String, _ column: Int) {
        for (table, key) in [(0, kind), (1, bucket(word)), (2, form)] {
            switch table {
            case 0: byKind[key, default: [0, 0, 0]][column] += 1
            case 1: byLength[key, default: [0, 0, 0]][column] += 1
            default: byForm[key, default: [0, 0, 0]][column] += 1
            }
        }
    }
    for line in text.split(whereSeparator: \.isNewline).prefix(args.contains("--all") ? .max : 12000) {
        let words = line.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
            .split(whereSeparator: { !($0.isLetter || $0 == "'") }).map(String.init)
        guard words.count >= 4, words.count <= 30, words.allSatisfy({ lexicon.contains($0) }) else { continue }
        var typed = words, gap = [String](repeating: " ", count: words.count)
        var slips: [Int: String] = [:]      // word index -> kind
        var partner = Set<Int>()            // the word after a missing or doubled space
        for k in words.indices where words[k].count >= 2 && !words[k].contains("'") && !partner.contains(k)
            && Double.random(in: 0..<1, using: &rng) < rate {
            var pick = Int.random(in: 0..<totalWeight, using: &rng)
            let kind = kinds.first { pick -= $0.weight; return pick < 0 }!.name
            if kind == "space missing" || kind == "space doubled" {
                guard k + 1 < words.count else { continue }
                gap[k] = kind == "space missing" ? "" : "  "
                slips[k] = kind
                partner.insert(k + 1)
            } else {
                let t = plant(words[k], kind)
                if t != words[k], t.count >= 1 { typed[k] = t; slips[k] = kind }
            }
        }
        guard !slips.isEmpty else { continue }
        lines += 1
        let session = TypingSession(engine: try Engine(lexicon: lexicon, dataDirectory: dataDir))
        session.engine.steer(steering)
        session.capitalizeSentences = false
        session.learningEnabled = false
        session.suggestionsEnabled = false
        var keys = ""
        for k in words.indices { keys += typed[k] + (k + 1 < words.count ? gap[k] : " ") }
        // Split on spaces only, so an added full stop or a joined word shows up as a difference.
        let produced = session.simulate(typing: keys).lowercased().split(separator: " ").map(String.init)
        if produced.count != words.count { uneven += 1 }
        // A split, joined or lost word shifts everything after it, so the words are lined up before scoring.
        let out = aligned(words, produced)
        func form(_ k: Int) -> String {
            if gap[k] != " " { return "spacing slip" }
            return engine.isKnown(typed[k]) ? "slip is itself a word" : "slip is not a word"
        }
        var clean = true
        for k in words.indices {
            if let kind = slips[k] {
                count(kind, words[k], form(k), 0)
                let spacing = gap[k] != " "
                let right = out[k] == words[k] && (!spacing || out[k + 1] == words[k + 1])
                if right { count(kind, words[k], form(k), 1) } else {
                    clean = false
                    // Left exactly as typed (a joined pair still joined counts as left, not wrong).
                    let joined = typed[k] + (k + 1 < typed.count ? typed[k + 1] : "")
                    let untouched = spacing ? gap[k] == "" && (out[k] == joined || out[k + 1] == joined) : out[k] == typed[k]
                    if !untouched {
                        count(kind, words[k], form(k), 2)
                        if wrongs.count < 40 { wrongs.append("\(typed[k])\(spacing ? "|" + typed[k + 1] : "")->\(out[k] ?? "(gone)") (\(words[k]))") }
                    } else if lefts.count < 60 { lefts.append("\(typed[k]) (\(words[k]))") }
                }
            } else if partner.contains(k) { continue } else if out[k] == words[k] { intact += 1 } else {
                damaged += 1
                clean = false
                if harms.count < 40 { harms.append("\(words[k])->\(out[k] ?? "(gone)")") }
            }
        }
        if clean { perfect += 1 }
    }
    func show(_ title: String, _ table: [String: [Int]], order: [String]? = nil) {
        print(title)
        for key in order ?? table.keys.sorted() {
            guard let b = table[key], b[0] > 0 else { continue }
            let pad = key.padding(toLength: 26, withPad: " ", startingAt: 0)
            print(String(format: "  %@ %6d  fixed %5.1f%%  wrong %4.1f%%  left %5.1f%%", pad, b[0], 100 * Double(b[1]) / Double(b[0]),
                         100 * Double(b[2]) / Double(b[0]), 100 * Double(b[0] - b[1] - b[2]) / Double(b[0])))
        }
    }
    show("by kind of slip:", byKind, order: kinds.map(\.name))
    show("by length of the intended word:", byLength)
    show("by what was typed:", byForm)
    let all = byLength.values.reduce([0, 0, 0]) { [$0[0] + $1[0], $0[1] + $1[1], $0[2] + $1[2]] }
    print(String(format: "blind typing: %d slips  fixed %.1f%%  wrong %.1f%%  left %.1f%%;  correct words: %d, damaged %d (%.3f%%)", all[0],
                 100 * Double(all[1]) / Double(all[0]), 100 * Double(all[2]) / Double(all[0]), 100 * Double(all[0] - all[1] - all[2]) / Double(all[0]),
                 intact + damaged, damaged, 100 * Double(damaged) / Double(max(intact + damaged, 1))))
    print(String(format: "  sentences with a slip: %d, came out exactly right: %.1f%%; word count changed (lined up before scoring): %d",
                 lines, 100 * Double(perfect) / Double(max(lines, 1)), uneven))
    if args.contains("--verbose") {
        print("  wrong:", wrongs.joined(separator: ", "))
        print("  left:", lefts.joined(separator: ", "))
        print("  damaged:", harms.joined(separator: ", "))
    }
    exit(0)
}
if args.contains("--multi") {
    // Long words typed with several slips at once, as happens when typing fast without looking.
    let long = engine.lexicon.words.prefix(20000).filter { $0.count >= 8 && !$0.contains("'") }
    for slips in 1...3 {
        var n = 0, ok = 0, bad = 0, offered = 0
        var bads: [String] = [], misses: [String] = []
        for w in long {
            var typo = w
            for _ in 0..<slips { typo = slip(typo, &rng) }
            if typo == w || engine.isKnown(typo) { continue }
            n += 1
            let fix = engine.autocorrection(for: typo, context: [])
            if fix?.lowercased() == w { ok += 1 } else if let fix {
                bad += 1
                if bads.count < 12 { bads.append("\(typo)->\(fix) (\(w))") }
            } else if misses.count < 12 { misses.append("\(typo) (\(w))") }
            if engine.analyze(typed: typo, context: [], eager: true).suggestions.contains(where: { $0.text.lowercased() == w }) { offered += 1 }
        }
        print(String(format: "%d slip(s) in a long word: %d  fixed %.1f%%  wrong %.2f%%  offered %.1f%%", slips, n,
                     100 * Double(ok) / Double(n), 100 * Double(bad) / Double(n), 100 * Double(offered) / Double(n)))
        if args.contains("--verbose") {
            print("   wrong:", bads.joined(separator: ", "))
            print("   left:", misses.joined(separator: ", "))
        }
    }
    exit(0)
}
var right = 0, wrong = 0, untouched = 0, inTop3 = 0, total = 0
var wrongSamples: [String] = [], missSamples: [String] = []
let common = engine.lexicon.words.prefix(6000).filter { $0.count >= 4 && !$0.contains("'") }
var elapsed = 0.0
for w in common {
    let typo = slip(w, &rng)
    if typo == w || engine.isKnown(typo) { continue }
    total += 1
    let t0 = Date()
    let fix = engine.autocorrection(for: typo, context: [])
    let sugg = engine.suggestions(typed: typo, context: [])
    elapsed += Date().timeIntervalSince(t0)
    if sugg.contains(where: { $0.text.lowercased() == w }) { inTop3 += 1 }
    if let fix {
        if fix.lowercased() == w { right += 1 } else { wrong += 1; if wrongSamples.count < 25 { wrongSamples.append("\(typo)->\(fix) (\(w))") } }
    } else {
        untouched += 1
        if missSamples.count < 25 { missSamples.append("\(typo) (\(w))") }
    }
}
func pct(_ a: Int, _ b: Int) -> String { String(format: "%.1f%%", 100 * Double(a) / Double(max(b, 1))) }
print("synthetic slips: \(total)  fixed \(pct(right, total))  wrong \(pct(wrong, total))  left \(pct(untouched, total))  in top 3 \(pct(inTop3, total))")
print(String(format: "  %.2f ms per word (autocorrect + suggestions)", elapsed / Double(total) * 1000))
print("  wrong:", wrongSamples.joined(separator: ", "))
print("  left:", missSamples.joined(separator: ", "))

// 3. Common real-world misspellings.
let pairs: [(String, String)] = [
    ("teh", "the"), ("adn", "and"), ("taht", "that"), ("thier", "their"), ("recieve", "receive"),
    ("definately", "definitely"), ("seperate", "separate"), ("occured", "occurred"), ("untill", "until"),
    ("wierd", "weird"), ("becuase", "because"), ("beleive", "believe"), ("freind", "friend"),
    ("tommorow", "tomorrow"), ("accomodate", "accommodate"), ("goverment", "government"),
    ("neccessary", "necessary"), ("wich", "which"), ("alot", "a lot"), ("dont", "don't"), ("im", "I'm"),
    ("ive", "I've"), ("youre", "you're"), ("doesnt", "doesn't"), ("didnt", "didn't"), ("cant", "can't"),
    ("wouldnt", "wouldn't"), ("thankyou", "thank you"), ("hte", "the"), ("waht", "what"), ("jsut", "just"),
    ("knwo", "know"), ("abotu", "about"), ("woudl", "would"), ("peopel", "people"), ("realy", "really"),
    ("probaly", "probably"), ("diffrent", "different"), ("intresting", "interesting"), ("tomorow", "tomorrow"),
    ("calender", "calendar"), ("experiance", "experience"), ("happend", "happened"), ("basicly", "basically"),
    ("begining", "beginning"), ("buisness", "business"), ("enviroment", "environment"), ("existance", "existence"),
    ("foward", "forward"), ("grammer", "grammar"), ("immediatly", "immediately"), ("independant", "independent"),
    ("knowlege", "knowledge"), ("occassion", "occasion"), ("posession", "possession"), ("recomend", "recommend"),
    ("refered", "referred"), ("succesful", "successful"), ("suprise", "surprise"), ("truely", "truly"),
    ("writting", "writing"), ("i", "I"), ("somthing", "something"), ("togehter", "together"), ("litle", "little"),
]
var ok = 0
var failed: [String] = []
for (typo, want) in pairs {
    let got = engine.autocorrection(for: typo, context: [])
    if got == want { ok += 1 } else {
        failed.append("\(typo)->\(got ?? "-") [\(engine.suggestions(typed: typo, context: []).map { $0.text }.joined(separator: "|"))]")
    }
}
print("misspellings fixed: \(ok)/\(pairs.count)")
print("  not fixed:", failed.joined(separator: ", "))

// 4. Suggestions and predictions.
for (ctx, typed) in [(["thank"], ""), (["<s>", "i"], ""), (["how", "are"], ""), (["looking", "forward"], ""), (["<s>"], ""), (["i", "don't"], ""), (["see", "you"], ""), (["let", "me"], ""), (["<s>", "i"], "wan"), (["going", "to"], "b"), ([], "tomor"), (["i"], "wou"), ([], "recie"), (["the"], "wor"), ([], "helo"), ([], "lond")] {
    let list = typed.isEmpty ? engine.predictions(context: ctx) : engine.suggestions(typed: typed, context: ctx).map { $0.text + ($0.isAutocorrect ? "*" : "") }
    print("  \(ctx.joined(separator: " ")) | \(typed) -> \(list)")
}
