import XCTest
@testable import TypeEngine

final class RhythmTests: XCTestCase {
    func session() -> TypingSession {
        let session = TypingSession(engine: try! Engine(lexicon: TypingTests.shared.lexicon, dataDirectory: TypingTests.dataDir))
        session.capitalizeSentences = false
        return session
    }

    /// Types `text` with every key at the typist's usual pace, except for a gap of `pause` times the usual one
    /// before the first key of `after`.
    func type(_ text: String, pause: Float = 1, before after: String = "", session given: TypingSession? = nil) -> String {
        let session = given ?? session()
        let slow = after.isEmpty ? nil : text.range(of: after).map { text.distance(from: text.startIndex, to: $0.lowerBound) }
        var buffer = ""
        session.seed(textBeforeCaret: "")
        for (i, ch) in text.enumerated() { session.type(ch, into: &buffer, gap: i == 0 ? 0 : i == slow ? pause : 1) }
        return buffer
    }

    func testAPauseWhereALetterIsMissingSettlesTheWord() {
        // With little context to go on, "macine" and "counry" are not certain enough to change outright, so
        // they are left as typed. (With the learned key costs, "shoked" and "unsual", the examples here before,
        // are settled without timing.)
        XCTAssertEqual(session().simulate(typing: "it was macine for us "), "it was macine for us ")
        XCTAssertEqual(session().simulate(typing: "it was counry for us "), "it was counry for us ")
        // A pause just where the letter should have been says which.
        XCTAssertEqual(type("it was macine for us ", pause: 2.5, before: "ine"), "it was machine for us ")
        XCTAssertEqual(type("it was counry for us ", pause: 2.5, before: "ry for"), "it was country for us ")
    }

    func testTypingAtAnEvenPaceChangesNothing() {
        // With every key at the usual pace, or with a pause that explains nothing, the result is the same as with
        // no timing at all.
        for text in ["he was more shoked and sad ", "teh quick brown fox ", "i dont knwo waht you mean ",
                     "we met james in kyoto ", "ask priyanka about zyvoria ", "it is universaly known ", "i think form here it is fine "] {
            let plain = session().simulate(typing: text)
            XCTAssertEqual(type(text), plain, text)
            XCTAssertEqual(type(text, pause: 0.2, before: String(text.dropFirst(3).prefix(4))), plain, text)
        }
        // A pause in a word that is spelled right changes nothing either.
        XCTAssertEqual(type("ask priyanka about the hovercraft ", pause: 4, before: "yanka"), "ask priyanka about the hovercraft ")
        XCTAssertEqual(type("ask priyanka about the hovercraft ", pause: 4, before: "craft"), "ask priyanka about the hovercraft ")
    }

    func testAPauseSaysNothingAboutAnApostrophe() {
        // Stopping after "didn" is not a sign that "'t" went missing: that is a habit, not a slip.
        let plain = session().simulate(typing: "i didn see it ")
        XCTAssertEqual(type("i didn see it ", pause: 5, before: " see"), plain)
    }

    func testWithoutTheTableTimingIsIgnored() throws {
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("sandalphon-rhythm-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }
        let bare = TypingSession(engine: try Engine(lexicon: TypingTests.shared.lexicon, dataDirectory: empty))
        bare.capitalizeSentences = false
        XCTAssertFalse(bare.engine.usesRhythm)
        XCTAssertEqual(type("he was more shoked and sad ", pause: 2.5, before: "ked", session: bare), "he was more shoked and sad ")
    }

    func testTheTableOnlyEverMakesAMissingLetterCheaper() throws {
        let table = try String(contentsOf: TypingTests.dataDir.appendingPathComponent("rhythm.txt"), encoding: .utf8)
        let rhythm = try XCTUnwrap(Rhythm(table: table, nats: 6))
        for gap: Float in [0.05, 0.3, 0.6, 0.9, 1.0, 1.1] {
            XCTAssertEqual(rhythm.pause[rhythm.band(gap)], 0, "\(gap)")
            XCTAssertFalse(rhythm.tells(gap))
        }
        var last: Float = 0
        for gap: Float in [1.6, 2.5, 4, 40] {
            let off = rhythm.pause[rhythm.band(gap)]
            XCTAssertGreaterThan(off, 0)
            XCTAssertGreaterThanOrEqual(off, last)
            XCTAssertLessThan(off, 0.45)
            last = off
        }
        XCTAssertNil(Rhythm(table: "# nothing here\n", nats: 6))
    }

    func testKeyRhythmGivesGapsAsARatioToTheUsualOne() {
        var rhythm = KeyRhythm()
        var now = 100.0
        // Nothing is known until enough gaps have been seen.
        XCTAssertEqual(rhythm.key(at: now), 0)
        for _ in 0..<KeyRhythm.least {
            now += 0.2
            XCTAssertEqual(rhythm.key(at: now), 0)
        }
        now += 0.2
        XCTAssertEqual(rhythm.key(at: now), 1, accuracy: 0.001)
        now += 0.5
        XCTAssertEqual(rhythm.key(at: now), 2.5, accuracy: 0.001)
        now += 0.05
        XCTAssertEqual(rhythm.key(at: now), 0.25, accuracy: 0.001)
        // After another kind of key, the next gap is not one between two characters.
        rhythm.interrupt()
        now += 0.2
        XCTAssertEqual(rhythm.key(at: now), 0)
        now += 0.4
        XCTAssertEqual(rhythm.key(at: now), 2, accuracy: 0.001)
        // A stop to think is not part of the rhythm, and does not shift the usual gap.
        now += 30
        XCTAssertEqual(rhythm.key(at: now), 0)
        now += 0.2
        XCTAssertEqual(rhythm.key(at: now), 1, accuracy: 0.001)
        // The usual gap follows the typist: after fifty quicker keys it is the quicker pace.
        for _ in 0..<KeyRhythm.window { now += 0.1; _ = rhythm.key(at: now) }
        now += 0.1
        XCTAssertEqual(rhythm.key(at: now), 1, accuracy: 0.001)
        rhythm.reset()
        now += 0.1
        XCTAssertEqual(rhythm.key(at: now), 0)
        now += 0.1
        XCTAssertEqual(rhythm.key(at: now), 0)
    }
}
