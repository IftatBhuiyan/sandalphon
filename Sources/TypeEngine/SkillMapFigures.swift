// Written by scripts/skill-map.sh: do not edit by hand. Each leaning a user can choose, measured on the
// development half of the real-typing benchmark (136M Keystrokes dataset, Dhakal et al., CHI 2018) with the
// reader of sentences, and on two lists of words the dictionary does not know. See docs/BENCHMARKS.md.

extension SkillMap {
    public static let figures: [String: SkillFigures] = [
        "balanced": SkillFigures(typos: 79.6, wrongWords: 19.5, messyWords: 18.7, wrongChanges: 1.14, namesChanged: 12.2, rareChanged: 6.0),
        "typos-chill": SkillFigures(typos: 80.5, wrongWords: 19.5, messyWords: 19.4, wrongChanges: 1.17, namesChanged: 13.0, rareChanged: 6.9),
        "typos-standard": SkillFigures(typos: 81.5, wrongWords: 19.6, messyWords: 20.7, wrongChanges: 1.37, namesChanged: 13.8, rareChanged: 7.9),
        "typos-aggressive": SkillFigures(typos: 82.7, wrongWords: 19.6, messyWords: 21.7, wrongChanges: 1.63, namesChanged: 19.5, rareChanged: 11.2),
        "wrongWords-chill": SkillFigures(typos: 79.6, wrongWords: 21.4, messyWords: 18.9, wrongChanges: 1.31, namesChanged: 12.2, rareChanged: 6.0),
        "wrongWords-standard": SkillFigures(typos: 79.6, wrongWords: 23.2, messyWords: 19.1, wrongChanges: 1.48, namesChanged: 12.2, rareChanged: 6.0),
        "wrongWords-aggressive": SkillFigures(typos: 79.6, wrongWords: 24.7, messyWords: 19.1, wrongChanges: 2.07, namesChanged: 12.2, rareChanged: 6.0),
        "handsOff-chill": SkillFigures(typos: 78.5, wrongWords: 16.8, messyWords: 18, wrongChanges: 1.1, namesChanged: 10.0, rareChanged: 5.3),
        "handsOff-standard": SkillFigures(typos: 76.2, wrongWords: 14.9, messyWords: 16.6, wrongChanges: 1.05, namesChanged: 6.8, rareChanged: 3.5),
        "handsOff-aggressive": SkillFigures(typos: 72.9, wrongWords: 12.1, messyWords: 15, wrongChanges: 1, namesChanged: 3.2, rareChanged: 1.7),
    ]
}
