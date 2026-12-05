import Foundation

/// What one leaning does, as measured (`scripts/skill-map.sh`).
public struct SkillFigures: Equatable, Sendable {
    /// Of 100 misspelled words that can be fixed, how many are.
    public var typos: Double
    /// Of 100 real words typed in place of another, how many are caught.
    public var wrongWords: Double
    /// Of 100 words with two or more slips in them, how many are fixed.
    public var messyWords: Double
    /// Words changed to something that was not meant, per 1,000 words typed.
    public var wrongChanges: Double
    /// Of 100 first names the dictionary does not know, typed without a capital, how many are changed.
    public var namesChanged: Double
    /// Of 100 rare words the dictionary does not know, how many are changed.
    public var rareChanged: Double

    public init(typos: Double, wrongWords: Double, messyWords: Double, wrongChanges: Double, namesChanged: Double, rareChanged: Double) {
        self.typos = typos; self.wrongWords = wrongWords; self.messyWords = messyWords
        self.wrongChanges = wrongChanges; self.namesChanged = namesChanged; self.rareChanged = rareChanged
    }
}

/// The skill map: six things Sandalphon can be good at, and how good each leaning is at each.
///
/// Every number is one we measured on public typing research before the release and shipped with the app. The
/// map is not about the person using it: nothing they type is counted, kept or needed to draw it.
public enum SkillMap {
    /// In the order they go round the map: the three ways of fixing more, then the three ways of touching less.
    public enum Skill: String, CaseIterable, Sendable {
        case typos, messyWords, wrongWords, handsOff, rareWords, names
    }

    public static func figures(for steering: Steering) -> SkillFigures? { figures[steering.name] }

    /// A skill as a number where more is better, whatever way round it was measured.
    static func score(_ skill: Skill, _ f: SkillFigures) -> Double {
        switch skill {
        case .typos: return f.typos
        case .messyWords: return f.messyWords
        case .wrongWords: return f.wrongWords
        case .handsOff: return -f.wrongChanges
        case .rareWords: return -f.rareChanged
        case .names: return -f.namesChanged
        }
    }

    /// Where a leaning stands on a skill among all the leanings: 0 for the weakest of them, 1 for the strongest.
    /// The map is drawn from this, so its shape shows how the leanings compare with each other; the figures
    /// themselves are what the user reads when pointing at a skill.
    public static func reach(_ skill: Skill, _ steering: Steering) -> Double {
        guard let mine = figures(for: steering) else { return 0.5 }
        let all = figures.values.map { score(skill, $0) }
        guard let low = all.min(), let high = all.max(), high > low else { return 0.5 }
        return (score(skill, mine) - low) / (high - low)
    }
}
