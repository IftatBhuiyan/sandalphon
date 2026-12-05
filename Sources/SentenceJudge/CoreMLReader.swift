import CoreML
import Foundation
import TypeEngine

/// A small language model that reads the sentence: for one word of it, how much that word looks typed in place
/// of another ("can you resent me the file"). It runs on the Mac itself, only at look-back, and nothing it is
/// shown leaves the process. The model is `judge.mlmodelc` (made by scripts/train_sentence_judge.py) with its
/// word pieces in `judge_vocab.txt`.
public final class CoreMLReader: SentenceReader {
    private let model: MLModel
    private let pieces: [String: Int32]
    private let cls: Int32, sep: Int32, unknown: Int32
    private var recent: [String: Float] = [:]
    private static let length = 64

    public init?(directory: URL) {
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly // a few milliseconds a sentence, and the same answer on every Mac
        // The app carries the model compiled; from a checkout it is compiled here, into a temporary folder.
        var compiled = directory.appendingPathComponent("judge.mlmodelc")
        if !FileManager.default.fileExists(atPath: compiled.path) {
            guard let made = try? MLModel.compileModel(at: directory.appendingPathComponent("judge.mlpackage")) else { return nil }
            compiled = made
        }
        guard let model = try? MLModel(contentsOf: compiled, configuration: config),
              let text = try? String(contentsOf: directory.appendingPathComponent("judge_vocab.txt"), encoding: .utf8) else { return nil }
        var pieces: [String: Int32] = [:]
        for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() where !line.isEmpty {
            pieces[String(line)] = Int32(i)
        }
        guard let cls = pieces["[CLS]"], let sep = pieces["[SEP]"], let unknown = pieces["[UNK]"] else { return nil }
        self.model = model
        self.pieces = pieces
        (self.cls, self.sep, self.unknown) = (cls, sep, unknown)
    }

    /// One word as the model's word pieces: lower case, letters and digits kept together, any other character
    /// by itself, then the longest pieces the list holds ("resent" -> "res", "##ent").
    func split(_ word: String) -> [Int32] {
        var out: [Int32] = []
        var chunks: [[Character]] = [], run: [Character] = []
        for ch in word.lowercased() {
            if ch.isLetter || ch.isNumber { run.append(ch) } else {
                if !run.isEmpty { chunks.append(run); run = [] }
                if !ch.isWhitespace { chunks.append([ch]) }
            }
        }
        if !run.isEmpty { chunks.append(run) }
        for chunk in chunks {
            var start = 0, found: [Int32] = []
            while start < chunk.count {
                var end = chunk.count, id: Int32?
                while end > start {
                    let piece = (start > 0 ? "##" : "") + String(chunk[start..<end])
                    if let p = pieces[piece] { id = p; break }
                    end -= 1
                }
                guard let id else { found = [unknown]; break }
                found.append(id)
                start = end
            }
            out += found
        }
        return out
    }

    public func doubt(words: [String], at index: Int) -> Float? {
        guard words.indices.contains(index) else { return nil }
        var split = words.map(self.split)
        var index = index
        // Too long for the model: the start of the sentence goes first.
        while split.reduce(0, { $0 + $1.count }) + 2 > CoreMLReader.length, index > 0 { split.removeFirst(); index -= 1 }
        while split.reduce(0, { $0 + $1.count }) + 2 > CoreMLReader.length, split.count > index + 1 { split.removeLast() }
        guard split.reduce(0, { $0 + $1.count }) + 2 <= CoreMLReader.length, !split[index].isEmpty else { return nil }
        let key = split.map { $0.map(String.init).joined(separator: ",") }.joined(separator: " ") + "@\(index)"
        if let known = recent[key] { return known }
        guard let ids = try? MLMultiArray(shape: [1, NSNumber(value: CoreMLReader.length)], dataType: .int32),
              let mask = try? MLMultiArray(shape: [1, NSNumber(value: CoreMLReader.length)], dataType: .int32) else { return nil }
        var flat: [Int32] = [cls], from = 0, to = 0
        for (k, word) in split.enumerated() {
            if k == index { from = flat.count; to = flat.count + word.count }
            flat += word
        }
        flat.append(sep)
        for k in 0..<CoreMLReader.length {
            ids[k] = NSNumber(value: k < flat.count ? flat[k] : 0)
            mask[k] = NSNumber(value: k < flat.count ? 1 : 0)
        }
        guard let input = try? MLDictionaryFeatureProvider(dictionary: ["ids": ids, "mask": mask]),
              let out = try? model.prediction(from: input).featureValue(for: "logits")?.multiArrayValue else { return nil }
        let value = (from..<to).map { out[$0].floatValue }.max() ?? 0
        if recent.count > 4096 { recent.removeAll(keepingCapacity: true) }
        recent[key] = value
        return value
    }
}
