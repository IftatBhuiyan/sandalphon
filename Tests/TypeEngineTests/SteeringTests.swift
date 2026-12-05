import XCTest
@testable import TypeEngine

final class SteeringTests: XCTestCase {
    func testBalancedIsTheEngineAsShipped() {
        XCTAssertEqual(Steering.balanced.thresholds, Steering.Thresholds())
    }

    func testAStoredNameReadsBackAndAnythingElseIsBalanced() {
        XCTAssertEqual(Steering.all.count, 10)
        XCTAssertEqual(Set(Steering.all.map(\.name)).count, 10)
        for s in Steering.all { XCTAssertEqual(Steering(name: s.name), s) }
        for odd in [nil, "", "aggressive", "typos-AGGRESSIVE", "balanced-chill", "typos-aggressive ", "../../x"] {
            XCTAssertEqual(Steering(name: odd), .balanced, "\(odd ?? "nil")")
        }
        // Balanced has one form, whatever strength it is asked for with.
        XCTAssertEqual(Steering(direction: .balanced, strength: .aggressive), .balanced)
    }

    func testSteeringSetsTheEngineAndBalancedPutsItBack() {
        let engine = try! Engine(lexicon: TypingTests.shared.lexicon, dataDirectory: TypingTests.dataDir)
        defer { engine.steer(.balanced) }
        engine.steer(Steering(direction: .handsOff, strength: .aggressive))
        XCTAssertEqual(engine.margin, 5)
        XCTAssertEqual(Engine.acceptRescue, 0.97)
        engine.steer(.balanced)
        XCTAssertEqual(engine.margin, 1.4)
        XCTAssertEqual(engine.retroMarginKnown, 10)
        XCTAssertEqual(Engine.acceptRescue, 0.9)
        XCTAssertEqual(Engine.acceptVeto, 0.5)
        XCTAssertEqual(Engine.lookBackRescue, 0.85)
        XCTAssertEqual(Engine.sentenceRescue, 0.94)
    }

    /// The map can only be drawn, and a leaning only chosen, if it was measured.
    func testEveryLeaningWasMeasured() {
        XCTAssertEqual(Set(SkillMap.figures.keys), Set(Steering.all.map(\.name)))
    }

    /// What the map tells the user: leaning one way costs something somewhere. If a set of thresholds ever
    /// measures better than Balanced at everything, it should be the default and not a choice.
    func testNoLeaningIsBestAtEverything() {
        for s in Steering.all where s != .balanced {
            let moves = SkillMap.Skill.allCases.map { SkillMap.reach($0, s) - SkillMap.reach($0, .balanced) }
            XCTAssertTrue(moves.contains { $0 > 0 }, "\(s.name) gains nothing")
            XCTAssertTrue(moves.contains { $0 < 0 }, "\(s.name) costs nothing")
        }
    }

    /// Going further the same way goes further on the skill it is for.
    func testAStrongerLeanReachesFurther() {
        let aim: [(Steering.Direction, SkillMap.Skill)] = [(.typos, .typos), (.wrongWords, .wrongWords), (.handsOff, .handsOff), (.handsOff, .names)]
        for (direction, skill) in aim {
            let reach = Steering.Strength.allCases.map { SkillMap.reach(skill, Steering(direction: direction, strength: $0)) }
            XCTAssertGreaterThan(reach[0], SkillMap.reach(skill, .balanced), "\(direction) chill")
            XCTAssertGreaterThan(reach[1], reach[0], "\(direction) standard")
            XCTAssertGreaterThan(reach[2], reach[1], "\(direction) aggressive")
        }
    }
}
