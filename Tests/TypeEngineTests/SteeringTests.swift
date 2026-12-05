import XCTest
@testable import TypeEngine

final class SteeringTests: XCTestCase {
    func testBalancedIsTheEngineAsShipped() {
        XCTAssertEqual(Steering.balanced.thresholds, Steering.Thresholds())
    }

    func testANameReadsBackAndAnythingElseIsBalanced() {
        XCTAssertEqual(Steering.all.count, 49)
        XCTAssertEqual(Set(Steering.all.map(\.name)).count, 49)
        for s in Steering.all { XCTAssertEqual(Steering(name: s.name), s) }
        for odd in [nil, "", "t4w0", "t0", "T1W1", "t1w1 ", "t01w1", "../../x"] {
            XCTAssertEqual(Steering(name: odd), .balanced, "\(odd ?? "nil")")
        }
        // Out of range is the nearest end, never a square that is not there.
        XCTAssertEqual(Steering(typos: 99, words: -99), Steering(typos: 3, words: -3))
        XCTAssertEqual(Steering(typos: Int.max, words: Int.min), Steering(typos: 3, words: -3))
    }

    func testSteeringSetsTheEngineAndBalancedPutsItBack() {
        let engine = try! Engine(lexicon: TypingTests.shared.lexicon, dataDirectory: TypingTests.dataDir)
        defer { engine.steer(.balanced) }
        engine.steer(Steering(typos: -3, words: 3))   // careful with typos, bold with wrong words: both at once
        XCTAssertEqual(engine.margin, 5)
        XCTAssertEqual(Engine.acceptRescue, 0.97)
        XCTAssertEqual(Engine.sentenceRescue, 0.78)
        XCTAssertEqual(engine.retroMarginKnown, 8)
        engine.steer(.balanced)
        XCTAssertEqual(engine.margin, 1.4)
        XCTAssertEqual(engine.retroMarginKnown, 10)
        XCTAssertEqual(Engine.acceptRescue, 0.9)
        XCTAssertEqual(Engine.acceptVeto, 0.5)
        XCTAssertEqual(Engine.lookBackRescue, 0.85)
        XCTAssertEqual(Engine.sentenceRescue, 0.94)
    }

    // MARK: - Leaning by use

    func testItStaysWhereItIsUntilFixesAreKeptThenWalksToTheTarget() {
        var lean = Lean(target: Steering(typos: 2, words: -1), pace: .aggressive)
        XCTAssertEqual(lean.position, .balanced)   // pulling the map changes nothing yet
        XCTAssertEqual(lean.stepsToGo, 3)
        for _ in 0..<29 { lean.fixMade() }
        XCTAssertEqual(lean.position, .balanced)
        lean.fixMade()
        XCTAssertEqual(lean.position, Steering(typos: 1, words: 0))   // the one with further to go first
        for _ in 0..<1000 { lean.fixMade() }
        XCTAssertEqual(lean.position, lean.target)   // and no further
        XCTAssertEqual(lean.stepsToGo, 0)
    }

    func testAChillLeanTakesLongerThanAnAggressiveOne() {
        let target = Steering(typos: 0, words: 3)
        var chill = Lean(target: target, pace: .chill), fast = Lean(target: target, pace: .aggressive)
        for _ in 0..<100 { chill.fixMade(); fast.fixMade() }
        XCTAssertEqual(chill.position, .balanced)
        XCTAssertEqual(fast.position, target)
    }

    func testUndoingFixesPullsABoldLeanBack() {
        var lean = Lean(target: Steering(typos: 3, words: 0), position: Steering(typos: 2, words: 0), pace: .standard, points: 5)
        lean.fixUndone()   // 5 - 10: a step back, into the middle of the count
        XCTAssertEqual(lean.position, Steering(typos: 1, words: 0))
        XCTAssertEqual(lean.points, 40)
        // Someone who undoes one fix in five never gets anywhere at this pace, and ends up balanced.
        for _ in 0..<200 { for _ in 0..<4 { lean.fixMade() }; lean.fixUndone() }
        XCTAssertEqual(lean.position, .balanced)
        // It only ever steps back as far as balanced, never into careful.
        for _ in 0..<50 { lean.fixUndone() }
        XCTAssertEqual(lean.position, .balanced)
    }

    func testHeadingForCarefulAnUndoHurriesIt() {
        var lean = Lean(target: Steering(typos: -2, words: -2), pace: .standard)
        for _ in 0..<8 { lean.fixUndone() }
        XCTAssertEqual(lean.stepsToGo, 3)
    }

    func testBalancedWithNothingToLeanTowardsNeverMoves() {
        var lean = Lean()
        for _ in 0..<500 { lean.fixMade(); lean.fixUndone() }
        XCTAssertEqual(lean, Lean())
    }

    func testANewTargetIsWalkedToFromWhereItIsAndANewPaceKeepsThePlace() {
        var lean = Lean(target: Steering(typos: 3, words: 0), position: Steering(typos: 2, words: 0), pace: .chill, points: 150)
        lean.choose(target: Steering(typos: 3, words: 0), pace: .aggressive)
        XCTAssertEqual(lean.position, Steering(typos: 2, words: 0))
        XCTAssertEqual(lean.points, 30)   // no more than a step at the new pace holds
        lean.choose(target: Steering(typos: -1, words: 2), pace: .aggressive)
        XCTAssertEqual(lean.position, Steering(typos: 2, words: 0))   // not thrown back: it walks from here
        for _ in 0..<1000 { lean.fixMade() }
        XCTAssertEqual(lean.position, Steering(typos: -1, words: 2))
        lean.startOver()
        XCTAssertEqual(lean, Lean(target: Steering(typos: -1, words: 2), pace: .aggressive))
    }

    func testEveryPlaceItCanStandWasMeasured() {
        // Whatever is stored and however it moves, it is on a square of the grid.
        var lean = Lean(target: Steering(typos: 400, words: -400), position: Steering(typos: -9, words: 77), pace: .aggressive, points: 1_000_000)
        XCTAssertEqual(lean.points, 30)
        for i in 0..<2000 {
            if i % 7 == 0 { lean.fixUndone() } else { lean.fixMade() }
            XCTAssertNotNil(SkillMap.figures(for: lean.position))
        }
    }

    // MARK: - The map

    /// The map can only be drawn, and the engine only put on a square, if the square was measured.
    func testEverySquareWasMeasured() {
        XCTAssertEqual(Set(SkillMap.figures.keys), Set(Steering.all.map(\.name)))
    }

    /// What the map tells the user: no shape reaches every rim. If a square ever measures at least as good as
    /// every other at everything, it should be the default and there is nothing to choose.
    func testNoSquareIsBestAtEverything() {
        for s in Steering.all {
            XCTAssertTrue(SkillMap.Skill.allCases.contains { SkillMap.reach($0, s) < 1 }, "\(s.name) reaches every rim")
        }
        // And leaning away from balanced always costs something as well as gaining something.
        for s in Steering.all where s != .balanced {
            let moves = SkillMap.Skill.allCases.map { SkillMap.reach($0, s) - SkillMap.reach($0, .balanced) }
            XCTAssertTrue(moves.contains { $0 > 0 }, "\(s.name) gains nothing")
            XCTAssertTrue(moves.contains { $0 < 0 }, "\(s.name) costs nothing")
        }
    }

    /// Bolder with typos fixes more typos, bolder with wrong words catches more of them, and careful with both
    /// makes fewer wrong changes: pulling a corner moves it the way it was pulled.
    func testPullingACornerMovesItThatWay() {
        func reach(_ skill: SkillMap.Skill, _ t: Int, _ w: Int) -> Double { SkillMap.reach(skill, Steering(typos: t, words: w)) }
        XCTAssertGreaterThan(reach(.typos, 3, 0), reach(.typos, 0, 0))
        XCTAssertGreaterThan(reach(.typos, 0, 0), reach(.typos, -3, 0))
        XCTAssertGreaterThan(reach(.wrongWords, 0, 3), reach(.wrongWords, 0, 0))
        XCTAssertGreaterThan(reach(.wrongWords, 0, 0), reach(.wrongWords, 0, -3))
        XCTAssertGreaterThan(reach(.handsOff, -3, -3), reach(.handsOff, 0, 0))
        XCTAssertGreaterThan(reach(.handsOff, 0, 0), reach(.handsOff, 3, 3))
        XCTAssertGreaterThan(reach(.names, -3, 0), reach(.names, 3, 0))
    }
}
