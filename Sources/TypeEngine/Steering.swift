import Foundation

/// Which way the user leans Sandalphon, and how far.
///
/// No setting is best at everything: a correction engine that fixes more also changes more words that were
/// right. So instead of loose numbers the user picks one of a few leanings, each a fixed set of thresholds that
/// was measured on real typing before it shipped (`SkillMap.figures`, made by `scripts/skill-map.sh`). A leaning
/// is a choice among those sets and nothing else: whatever is stored for it, the engine can only ever run with
/// thresholds that were measured.
public struct Steering: Hashable, Sendable {
    public enum Direction: String, CaseIterable, Sendable {
        /// As shipped: the thresholds the release scorecard is measured with.
        case balanced
        /// More misspelled words fixed at the moment they are typed, at the price of more wrong changes.
        case typos
        /// More real words that were meant as another ("form" for "from") fixed once the next words are there.
        case wrongWords
        /// Fewer words touched at all: fewer wrong changes, and fewer fixes.
        case handsOff
    }

    public enum Strength: String, CaseIterable, Sendable {
        case chill, standard, aggressive
    }

    public var direction: Direction
    public var strength: Strength

    public init(direction: Direction, strength: Strength) {
        self.direction = direction
        // Balanced has no strength; keeping one value for it means two stored settings cannot name the same thing.
        self.strength = direction == .balanced ? .standard : strength
    }

    public static let balanced = Steering(direction: .balanced, strength: .standard)

    /// Every leaning there is: balanced, then each direction at each strength.
    public static let all: [Steering] = [.balanced] + Direction.allCases.filter { $0 != .balanced }.flatMap { d in
        Strength.allCases.map { Steering(direction: d, strength: $0) }
    }

    /// A short name for files and settings ("typos-aggressive"); `init(name:)` reads it back.
    public var name: String { direction == .balanced ? "balanced" : "\(direction.rawValue)-\(strength.rawValue)" }

    /// Reads a stored name. Anything that is not one of `all` is balanced, so a damaged or tampered setting
    /// cannot put the engine in a state nobody measured.
    public init(name: String?) {
        self = Steering.all.first { $0.name == name } ?? .balanced
    }

    /// The thresholds a leaning stands for. See the comments on the properties of `Engine` they are copied to.
    struct Thresholds: Equatable {
        var margin: Float = 1.4
        var acceptRescue: Float = 0.9
        var acceptVeto: Float = 0.5
        var lookBackRescue: Float = 0.85
        var sentenceRescue: Float = 0.94
        var retroMarginKnown: Float = 10
    }

    var thresholds: Thresholds {
        var t = Thresholds()
        switch (direction, strength) {
        case (.balanced, _): break
        case (.typos, .chill): t.acceptRescue = 0.85; t.margin = 1.2
        case (.typos, .standard): t.acceptRescue = 0.75; t.margin = 1.1
        case (.typos, .aggressive): t.acceptRescue = 0.6; t.margin = 0.8; t.acceptVeto = 0.4
        case (.wrongWords, .chill): t.sentenceRescue = 0.9
        case (.wrongWords, .standard): t.sentenceRescue = 0.85; t.lookBackRescue = 0.8
        case (.wrongWords, .aggressive): t.sentenceRescue = 0.78; t.lookBackRescue = 0.7; t.retroMarginKnown = 8
        case (.handsOff, .chill):
            t.margin = 2; t.acceptRescue = 0.93; t.lookBackRescue = 0.92; t.sentenceRescue = 0.96; t.retroMarginKnown = 12
        case (.handsOff, .standard):
            t.margin = 3.5; t.acceptRescue = 0.95; t.acceptVeto = 0.6
            t.lookBackRescue = 0.95; t.sentenceRescue = 0.97; t.retroMarginKnown = 14
        case (.handsOff, .aggressive):
            t.margin = 5; t.acceptRescue = 0.97; t.acceptVeto = 0.7
            t.lookBackRescue = 0.98; t.sentenceRescue = 0.98; t.retroMarginKnown = 18
        }
        return t
    }
}

extension Engine {
    /// Leans the engine one way. Call on the thread the engine lives on; takes effect from the next word.
    public func steer(_ steering: Steering) {
        let t = steering.thresholds
        margin = t.margin
        retroMarginKnown = t.retroMarginKnown
        Engine.acceptRescue = t.acceptRescue
        Engine.acceptVeto = t.acceptVeto
        Engine.lookBackRescue = t.lookBackRescue
        Engine.sentenceRescue = t.sentenceRescue
    }
}
