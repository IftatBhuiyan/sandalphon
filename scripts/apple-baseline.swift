// What macOS's own spelling checker makes of the real-typing benchmark, for comparison (docs/BENCHMARKS.md).
//
//   swiftc -O scripts/apple-baseline.swift -o /tmp/apple-baseline
//   /tmp/apple-baseline correction < bench.tsv > apple.tsv     # what autocorrect would change by itself
//   /tmp/apple-baseline guess < bench.tsv > apple-guess.tsv    # every word flagged as misspelt takes the first guess
//   sandalphon-eval --real apple.tsv --as-given
//
// Reads "meant<TAB>typed" lines and writes "meant<TAB>typed<TAB>corrected". Each word is checked as it would be when
// the space after it is typed: with the corrected words before it, and nothing after.
import AppKit

let mode = CommandLine.arguments.dropFirst().first ?? "correction"
let checker = NSSpellChecker.shared
let tag = NSSpellChecker.uniqueSpellDocumentTag()
checker.automaticallyIdentifiesLanguages = false
_ = checker.setLanguage("en")
while let line = readLine() {
    let halves = line.split(separator: "\t")
    guard halves.count == 2 else { continue }
    var out = ""
    for word in halves[1].split(separator: " ") {
        let text = out + word
        let range = NSRange(location: (out as NSString).length, length: (String(word) as NSString).length)
        var fix: String?
        if mode == "correction" {
            fix = checker.correction(forWordRange: range, in: text, language: "en", inSpellDocumentWithTag: tag)
        } else if checker.checkSpelling(of: String(word), startingAt: 0).length > 0 {
            fix = checker.guesses(forWordRange: range, in: text, language: "en", inSpellDocumentWithTag: tag)?.first
        }
        out += (fix ?? String(word)) + " "
    }
    print("\(halves[0])\t\(halves[1])\t\(out.trimmingCharacters(in: .whitespaces))")
}
