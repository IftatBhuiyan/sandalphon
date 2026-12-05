import Foundation

/// Where Sandalphon stands on the two things that can be leaned: how bold it is with misspelled words at the
/// moment they are typed, and how bold with real words that look wrong once the next words are there. Each runs
/// from -3 (careful: only the surest fixes) through 0 (as shipped) to 3 (bold).
///
/// No setting is best at everything: bolder fixes more and changes more words that were right. So the two are
/// not loose numbers but a grid of 7 by 7 fixed sets of thresholds, and every one of the 49 was measured on
/// real typing before it shipped (`SkillMap.figures`, made by `scripts/skill-map.sh`). Whatever is stored, the
/// engine can only ever stand on a square of the grid that was measured.
///
/// The user does not put it on a square. They pull the map to the shape they want (`Lean.target`), and the
/// engine walks there as it is used: a step when its fixes are kept, a step back when they are undone.
public struct Steering: Hashable, Sendable {
    /// The furthest either way.
    public static let reach = 3

    /// Bold or careful with misspelled words as they are typed.
    public let typos: Int
    /// Bold or careful with real words that may have been meant as another.
    public let words: Int

    /// Values out of range are brought to the nearest end.
    public init(typos: Int, words: Int) {
        self.typos = min(max(typos, -Steering.reach), Steering.reach)
        self.words = min(max(words, -Steering.reach), Steering.reach)
    }

    public static let balanced = Steering(typos: 0, words: 0)

    /// Every square of the grid.
    public static let all: [Steering] = (-reach...reach).flatMap { t in (-reach...reach).map { Steering(typos: t, words: $0) } }

    /// A short name for the figures and the benchmark tool ("t2w-1"); `init(name:)` reads it back.
    public var name: String { "t\(typos)w\(words)" }

    /// Anything that is not the name of a square is balanced.
    public init(name: String?) {
        self = Steering.all.first { $0.name == name } ?? .balanced
    }

    /// How many steps of one square lie between two places.
    public func steps(to other: Steering) -> Int { abs(other.typos - typos) + abs(other.words - words) }

    /// The thresholds a square stands for. See the comments on the properties of `Engine` they are copied to.
    struct Thresholds: Equatable {
        var margin: Float = 1.4
        var acceptRescue: Float = 0.9
        var acceptVeto: Float = 0.5
        var lookBackRescue: Float = 0.85
        var sentenceRescue: Float = 0.94
        var retroMarginKnown: Float = 10
    }

    /// Found by sweeping the benchmark: each set buys the most of what it is for at the least cost elsewhere.
    var thresholds: Thresholds {
        var t = Thresholds()
        switch typos {
        case 1: t.acceptRescue = 0.85; t.margin = 1.2
        case 2: t.acceptRescue = 0.75; t.margin = 1.1
        case 3: t.acceptRescue = 0.6; t.margin = 0.8; t.acceptVeto = 0.4
        case -1: t.acceptRescue = 0.93; t.margin = 2
        case -2: t.acceptRescue = 0.95; t.margin = 3.5; t.acceptVeto = 0.6
        case -3: t.acceptRescue = 0.97; t.margin = 5; t.acceptVeto = 0.7
        default: break
        }
        switch words {
        case 1: t.sentenceRescue = 0.9
        case 2: t.sentenceRescue = 0.85; t.lookBackRescue = 0.8
        case 3: t.sentenceRescue = 0.78; t.lookBackRescue = 0.7; t.retroMarginKnown = 8
        case -1: t.sentenceRescue = 0.96; t.lookBackRescue = 0.92; t.retroMarginKnown = 12
        case -2: t.sentenceRescue = 0.97; t.lookBackRescue = 0.95; t.retroMarginKnown = 14
        case -3: t.sentenceRescue = 0.98; t.lookBackRescue = 0.98; t.retroMarginKnown = 18
        default: break
        }
        return t
    }
}

/// The shape the user pulled the map to, and how far Sandalphon has got towards it.
///
/// It leans by use. Each fix it makes is a point; a full count of points is one step of the grid towards the
/// target. A fix the user undoes says it has gone far enough: where it is bolder than shipped, or about to be,
/// an undo costs points, and enough of them take a step back towards balanced, from where it tries again. So
/// it settles where the user is comfortable, which may be short of the target. Heading for careful, an undo is
/// a reason to hurry instead. The pace sets how many points a step takes and how much an undo weighs.
///
/// This is all that is kept of it: two places on the grid, a pace and a count of points. No word, and no time.
public struct Lean: Equatable, Sendable {
    public enum Pace: String, CaseIterable, Sendable {
        case chill, standard, aggressive

        /// Fixes kept for one step.
        public var stepPoints: Int {
            switch self {
            case .chill: return 200
            case .standard: return 80
            case .aggressive: return 30
            }
        }

        /// What one undone fix weighs, in fixes.
        var undoPoints: Int {
            switch self {
            case .chill: return 20
            case .standard: return 10
            case .aggressive: return 5
            }
        }
    }

    /// Where the user wants it.
    public private(set) var target: Steering
    /// Where it is: the square the engine should be on now.
    public private(set) var position: Steering
    public private(set) var pace: Pace
    public private(set) var points: Int

    /// Values read from storage are brought into range, so nothing stored can name a square that is not there.
    public init(target: Steering = .balanced, position: Steering = .balanced, pace: Pace = .standard, points: Int = 0) {
        self.target = target
        self.position = position
        self.pace = pace
        self.points = min(max(points, 0), pace.stepPoints)
    }

    /// Steps of the grid still to go.
    public var stepsToGo: Int { position.steps(to: target) }

    /// How full the count towards the next step is, 0 to 1.
    public var fill: Double { Double(points) / Double(pace.stepPoints) }

    /// The user's choice. It walks to a new target from where it is; a new pace keeps the place.
    public mutating func choose(target: Steering, pace: Pace) {
        self = Lean(target: target, position: position, pace: pace, points: points)
    }

    /// Back to balanced, keeping the target and pace, to lean afresh.
    public mutating func startOver() { self = Lean(target: target, pace: pace) }

    /// Sandalphon made a fix.
    public mutating func fixMade() { add(1) }

    /// The user undid one.
    public mutating func fixUndone() { add(bold ? -pace.undoPoints : pace.undoPoints) }

    /// Bolder than shipped somewhere, or about to be.
    private var bold: Bool {
        position.typos > 0 || position.words > 0 || target.typos > position.typos || target.words > position.words
    }

    private mutating func add(_ n: Int) {
        guard target != .balanced || position != .balanced else { return }
        points += n
        if points >= pace.stepPoints {
            if position != target { position = stepped(); points = 0 } else { points = pace.stepPoints }
        } else if points < 0 {
            // A step back lands in the middle of the count, so one more undo does not take another.
            if let back = retreated() { position = back; points = pace.stepPoints / 2 } else { points = 0 }
        }
    }

    /// One square nearer the target, along whichever of the two has further to go.
    private func stepped() -> Steering {
        let t = target.typos - position.typos, w = target.words - position.words
        return abs(t) >= abs(w) ? Steering(typos: position.typos + t.signum(), words: position.words)
                                : Steering(typos: position.typos, words: position.words + w.signum())
    }

    /// One square back towards balanced along whichever is boldest, or nil where nothing is bolder than shipped.
    private func retreated() -> Steering? {
        guard position.typos > 0 || position.words > 0 else { return nil }
        return position.words >= position.typos ? Steering(typos: position.typos, words: position.words - 1)
                                                : Steering(typos: position.typos - 1, words: position.words)
    }
}

extension Engine {
    /// Puts the engine on a square of the grid. Call on the thread the engine lives on; takes effect from the
    /// next word.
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
