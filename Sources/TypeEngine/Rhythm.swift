#if os(WASI)
import FoundationEssentials // keeps the web build small; nothing here needs more
#else
import Foundation
#endif

/// What the rhythm of typing says about a missing letter. When a key is meant but not struck (the finger
/// brushed it, or the hand skipped ahead), the time it would have taken is still spent: the gap before the next
/// key is long. Measured on real typing, a letter is about five times as likely to be missing across a gap of
/// twice the typist's usual one as across a gap of the usual length.
///
/// The numbers are likelihood ratios by gap (Data/rhythm.txt). Here they are turned once into amounts taken off
/// the cost of a missing letter in `KeyboardModel`, so using them is one array read per step of the search.
///
/// A gap is always a ratio: the time since the key before went down, divided by the typist's usual (median)
/// time between keys. Nothing here knows or keeps any actual time.
struct Rhythm {
    /// Upper edges of the gap bands; a last band takes everything above.
    private(set) var edges: [Float] = []
    /// Per band, how much cheaper a missing letter is when the gap across it falls in that band. Never negative:
    /// a key typed at the ordinary pace, or faster, costs exactly what it does without timing.
    private(set) var pause: [Float] = []

    /// - Parameters:
    ///   - table: lines of "gap below, likelihood ratio"; `#` starts a comment.
    ///   - nats: how many nats one unit of edit cost is worth (`Engine.alpha`).
    init?(table: String, nats: Float) {
        var ratios: [Float] = []
        for line in table.split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: " ")
            guard parts.count == 2, let ratio = Float(parts[1]), ratio > 0 else { continue }
            edges.append(Float(parts[0]) ?? .infinity)
            ratios.append(ratio)
        }
        guard edges.count >= 2 else { return nil }
        edges.removeLast()
        // Relative to a key typed at the ordinary pace (a gap equal to the usual one).
        let usual = ratios[band(1)]
        pause = ratios.map { max(log($0 / usual) / nats, 0) }
    }

    @inline(__always) func band(_ ratio: Float) -> Int {
        var i = 0
        while i < edges.count && ratio >= edges[i] { i += 1 }
        return i
    }

    /// Whether a gap is long enough to say anything.
    func tells(_ ratio: Float) -> Bool { pause[band(ratio)] > 0 }
}

/// Turns the times of key presses into gaps the engine can use: each one a ratio to the typist's usual gap, which
/// is the median of the last fifty. It keeps those fifty gaps and the time of the last key, nothing else, and
/// only in memory.
public struct KeyRhythm {
    /// How many gaps the usual one is taken over, and how many are needed before it means anything.
    public static let window = 50, least = 8
    /// A gap longer than this (seconds) is a stop to think, not part of the rhythm.
    public static let longest = 2.0

    private var order: [Float] = []    // the last gaps, oldest first from `oldest` on
    private var sorted: [Float] = []   // the same gaps, smallest first
    private var oldest = 0
    private var last: Double?

    public init() {
        order.reserveCapacity(KeyRhythm.window)
        sorted.reserveCapacity(KeyRhythm.window)
    }

    /// The caret moved or the field changed: what follows is a new run of typing.
    public mutating func reset() {
        order.removeAll(keepingCapacity: true)
        sorted.removeAll(keepingCapacity: true)
        oldest = 0
        last = nil
    }

    /// Some other key came between (Backspace, a shortcut): the next gap is not one between two typed characters.
    public mutating func interrupt() { last = nil }

    /// A character key went down at `time` (seconds on any steady clock). Returns the gap before it as a ratio to
    /// the usual gap, or 0 when that is not known yet.
    public mutating func key(at time: Double) -> Float {
        defer { last = time }
        guard let last, time > last, time - last <= KeyRhythm.longest else { return 0 }
        let gap = Float(time - last)
        let usual = sorted.count >= KeyRhythm.least ? sorted[sorted.count / 2] : 0
        // Remember this gap in place of the oldest. Both arrays stay within the room reserved for them.
        if order.count == KeyRhythm.window {
            if let i = sorted.firstIndex(of: order[oldest]) { sorted.remove(at: i) }
            order[oldest] = gap
            oldest = (oldest + 1) % KeyRhythm.window
        } else {
            order.append(gap)
        }
        var at = sorted.count
        while at > 0 && sorted[at - 1] > gap { at -= 1 }
        sorted.insert(gap, at: at)
        return usual > 0 ? max(gap / usual, 0.01) : 0
    }
}
