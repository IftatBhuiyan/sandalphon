import XCTest
@testable import TypeEngine

/// What the user does with a fix, in every form it takes: one event decides nothing for good, the way the word
/// is left does. Each test is one sequence of keys; "B" is Backspace.
final class UserRepairTests: XCTestCase {
    static let dataDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Data")
    static let shared = try! Engine(dataDirectory: dataDir)
    let B = "\u{8}"

    /// A session with nothing learned and a clock the test moves.
    final class Desk {
        let engine: Engine
        let session: TypingSession
        var text = ""
        var now: TimeInterval = 1000
        init() {
            engine = try! Engine(lexicon: UserRepairTests.shared.lexicon, dataDirectory: UserRepairTests.dataDir)
            session = TypingSession(engine: engine)
            session.capitalizeSentences = false
            session.seed(textBeforeCaret: "")
            engine.clock = { [unowned self] in self.now }
        }
        @discardableResult func type(_ keys: String) -> String {
            for ch in keys { session.type(ch, into: &text) }
            return text
        }
        /// The same slip typed somewhere new: what it becomes.
        func again(_ slip: String = "teh") -> String {
            session.reset()
            text = ""
            session.seed(textBeforeCaret: "")
            return type(slip + " ")
        }
        /// The caret went elsewhere (a click, an arrow key, a paste): the app resets and reads the field again.
        func moveCaret(to text: String) {
            session.reset()
            self.text = text
            session.seed(textBeforeCaret: text)
        }
        /// Command-Z or Command-Shift-Z reached the app, and the field then shows `text` before the caret.
        func appUndo(showing text: String) {
            session.appUndo()
            moveCaret(to: text)
        }
        func later(_ seconds: TimeInterval = Engine.holdTime + 1) { now += seconds }
        var kept: Bool { engine.user.keep.contains("teh") }
        var rejections: Int { engine.user.rejected["teh"] ?? 0 }
    }

    func testForgetEverythingRightAfterAnUndoKeepsNothing() {
        // The app forgets, saves, then resets the session: the undo still pending must not write the word back.
        let d = Desk()
        d.type("teh " + B)
        d.session.forgetEverything()
        d.engine.user.clear()
        _ = d.engine.user.takeUnsaved()
        d.session.reset()
        XCTAssertEqual(d.rejections, 0)
        XCTAssertNil(d.engine.user.takeUnsaved(), "nothing left to save")
        XCTAssertEqual(d.again(), "the ", "nothing held either")
    }

    func testTheAppsUndoTakesBackTheUseOfTheFix() {
        // "the" typed once, then a fix to "the" that the app's own undo takes back: still one use, not saved.
        let d = Desk()
        d.type("the ")
        d.again()
        d.appUndo(showing: "teh ")
        d.type("cat ")
        XCTAssertEqual(d.engine.user.count("the"), 1)
        XCTAssertNil(d.engine.user.persisted().words["the"])
    }

    func testADroppedSecondSpaceDoesNotCountAsLettingTheFixStand() {
        // Rejected once; later fixed again, a second space (dropped) and then the undo: the second rejection.
        let d = Desk()
        d.type("teh " + B + "cat ")
        d.later()
        d.again()
        XCTAssertEqual(d.type(" "), "the ", "the second space is dropped")
        XCTAssertEqual(d.type(B + "cat "), "teh cat ")
        XCTAssertTrue(d.kept, "undone on two occasions")
    }

    func testAnotherWordTypedOverAHeldOneIsNotTheFixPutBack() {
        // Rejected once and held; Backspace over it and type something else entirely: still one rejection.
        let d = Desk()
        d.type("teh " + B + "cat ")
        d.moveCaret(to: "")
        d.type("teh " + B + B + B + B + "dog ")
        XCTAssertEqual(d.rejections, 1)
    }

    func testOneUndoIsNotForGood() {
        // Fixed, undone with Backspace, typed on: left alone for now, fixed again later, never "kept" by that.
        let d = Desk()
        XCTAssertEqual(d.type("teh " + B + "cat "), "teh cat ")
        XCTAssertEqual(d.again(), "teh ", "not made again straight after an undo")
        XCTAssertEqual(d.rejections, 1)
        XCTAssertFalse(d.kept)
        d.later()
        XCTAssertEqual(d.again(), "the ", "one undo does not teach 'never'")
        // ...and that fix, left standing, clears the old undo: rejecting once and then never again is forgotten.
        d.type("cat ")
        XCTAssertEqual(d.rejections, 0)
    }

    func testTwoUndosOnSeparateOccasionsAreForGood() {
        let d = Desk()
        d.type("teh " + B + "cat ")
        d.later()
        XCTAssertEqual(d.again(), "the ")
        d.type(B + "cat ")
        XCTAssertTrue(d.kept, "rejected twice: kept as typed")
        d.later(100_000)
        XCTAssertEqual(d.again(), "teh ")
        // What is saved: the word, as before; nothing else of the to-and-fro.
        XCTAssertTrue(d.engine.user.persisted().keep.contains("teh"))
    }

    func testUndoThenTheRightWordByHandIsNoRejection() {
        // The first Backspace after a fix undoes it; they were on their way to deleting the word and typing it again.
        let d = Desk()
        XCTAssertEqual(d.type("teh " + B + B + B + B + B + "the "), "the ")
        XCTAssertEqual(d.rejections, 0)
        XCTAssertEqual(d.again(), "the ", "they wanted the fix: it is made next time")
        XCTAssertEqual(d.engine.user.count("teh"), 0, "the slip is not counted as a word of theirs")
    }

    func testUndoThenAnotherSlipIsJudgedAfresh() {
        let d = Desk()
        XCTAssertEqual(d.type("teh " + B + B + B + B + B + "hte "), "the ")
        XCTAssertEqual(d.rejections, 0)
        XCTAssertEqual(d.again(), "the ")
    }

    func testUndoThenTheSameSpellingAgainStands() {
        // They stepped back into the word, changed a letter and typed the same thing: they mean it.
        let d = Desk()
        XCTAssertEqual(d.type("teh " + B + B + B + "h "), "teh ", "not corrected a second time under their hands")
        XCTAssertEqual(d.rejections, 1)
        XCTAssertEqual(d.again(), "teh ")
        // Only the space deleted and typed again: the same.
        let e = Desk()
        XCTAssertEqual(e.type("teh " + B + B + " "), "teh ")
        XCTAssertEqual(e.rejections, 1)
    }

    func testUndoThenDeletingItAllSaysNothing() {
        let d = Desk()
        XCTAssertEqual(d.type("teh " + B + B + B + B + B + B + "dog "), "dog ")
        XCTAssertEqual(d.rejections, 0)
        XCTAssertEqual(d.again(), "the ")
    }

    func testBackAndForthStopsForTheSession() {
        // Fixed, undone, put back by hand; fixed again, undone again: stop touching this word until restarted.
        let d = Desk()
        d.type("teh " + B + B + B + B + B + "the ")
        XCTAssertEqual(d.type("cat teh "), "the cat the ")
        d.type(B + "cat ")
        XCTAssertEqual(d.rejections, 1, "the whole to-and-fro is one rejection, not two")
        XCTAssertFalse(d.kept)
        d.later(100_000)
        XCTAssertEqual(d.again(), "teh ", "never fight: left alone for the rest of the session")
        XCTAssertTrue(d.engine.isHeld("teh"))
    }

    func testChangedBackFromTheMenuCountsLikeAnyUndo() {
        let d = Desk()
        d.type("teh cat ")
        XCTAssertNotNil(d.session.revert())
        XCTAssertEqual(d.rejections, 1)
        XCTAssertFalse(d.kept)
        XCTAssertEqual(d.again(), "teh ")
        d.later()
        XCTAssertEqual(d.again(), "the ")
        XCTAssertNotNil(d.session.revert())
        XCTAssertTrue(d.kept)
    }

    func testUndoThenAHandRepairLaterTakesTheUndoBack() {
        // An accidental undo, typed on. The next time the slip is left alone, and they repair it by hand:
        // that is them saying the fix was right.
        let d = Desk()
        d.type("teh " + B + "cat ")
        XCTAssertEqual(d.rejections, 1)
        XCTAssertEqual(d.type("teh "), "teh cat teh ")
        XCTAssertEqual(d.type(B + B + B + "he "), "teh cat the ")
        XCTAssertEqual(d.rejections, 0)
        XCTAssertEqual(d.again(), "the ")
    }

    func testTheAppsOwnUndoAndRedo() {
        // Command-Z takes the fix back in the field. Typing the space again must not simply make it again.
        let d = Desk()
        XCTAssertEqual(d.type("teh "), "the ")
        d.appUndo(showing: "teh")
        XCTAssertEqual(d.type(" cat "), "teh cat ")
        XCTAssertEqual(d.rejections, 1)
        // Command-Z then Command-Shift-Z: the fix is back by their own choice, and nothing is held against it.
        let e = Desk()
        e.type("teh ")
        e.appUndo(showing: "teh ")
        e.appUndo(showing: "the ")
        XCTAssertEqual(e.type("cat "), "the cat ")
        XCTAssertEqual(e.rejections, 0)
        XCTAssertEqual(e.again(), "the ")
        // Command-Z that undid something else (the fix still stands in the field): nothing happens.
        let f = Desk()
        f.type("teh ")
        f.appUndo(showing: "the ")
        XCTAssertEqual(f.type("cat "), "the cat ")
        XCTAssertEqual(f.rejections, 0)
        XCTAssertEqual(f.again(), "the ")
        // Undo, redo, undo, typed on: back and forth, so it is left alone, counted once.
        let g = Desk()
        g.type("teh ")
        g.appUndo(showing: "teh ")
        g.appUndo(showing: "the ")
        g.appUndo(showing: "teh ")
        XCTAssertEqual(g.type("cat "), "teh cat ")
        XCTAssertEqual(g.rejections, 1)
        g.later(100_000)
        XCTAssertEqual(g.again(), "teh ")
    }

    func testCaretMovesPasteAndOvertyping() {
        // An undo left behind when the caret goes elsewhere stands as one rejection.
        let d = Desk()
        d.type("teh " + B)
        d.moveCaret(to: "Something else entirely. ")
        XCTAssertEqual(d.rejections, 1)
        // Stepped back into the word, began to change it, then the caret left: nothing is concluded.
        let e = Desk()
        e.type("teh " + B + B + B)
        e.moveCaret(to: "Something else entirely. ")
        XCTAssertEqual(e.rejections, 0)
        XCTAssertEqual(e.again(), "the ")
        // Pasted or selected-and-overtyped text is the field's, not a repair: nothing is learned from it.
        let f = Desk()
        f.type("kalendr ")
        f.moveCaret(to: "calendar")          // "kalendr" selected and overtyped with a paste
        f.type(" ")
        XCTAssertNil(f.engine.user.fixes["kalendr"])
        XCTAssertEqual(f.engine.user.count("calendar"), 0)
        // The field cannot be read after the Backspace: the undo stands, and nothing crashes.
        let g = Desk()
        g.type("teh " + B)
        _ = g.session.backspace()
        g.session.seed(textBeforeCaret: nil)
        XCTAssertEqual(g.rejections, 1)
    }

    func testARepairTheyTaughtSurvivesOneUndo() {
        // Taught twice, made for them, undone once: still theirs. Undone on a second occasion: forgotten for good.
        let d = Desk()
        let teach = "the kalendr " + String(repeating: B, count: 8) + "calendar "
        d.type(teach)
        d.moveCaret(to: "")
        d.type(teach)
        d.moveCaret(to: "")
        XCTAssertEqual(d.type("the kalendr "), "the calendar ")
        d.type(B + "is ")
        XCTAssertNotNil(d.engine.user.fixes["kalendr"], "one undo does not unteach it")
        XCTAssertFalse(d.engine.user.keep.contains("kalendr"))
        d.later()
        d.moveCaret(to: "")
        XCTAssertEqual(d.type("the kalendr "), "the calendar ")
        d.type(B + "is ")
        XCTAssertNil(d.engine.user.fixes["kalendr"])
        XCTAssertTrue(d.engine.user.keep.contains("kalendr"))
    }

    func testACapitalUndoneSaysNothingAboutSpelling() {
        let d = Desk()
        d.session.capitalizeSentences = true
        d.moveCaret(to: "")
        XCTAssertEqual(d.type("hello " + B), "hello ")
        d.type("there ")
        XCTAssertTrue(d.engine.user.rejected.isEmpty)
        XCTAssertFalse(d.engine.isHeld("hello"))
    }

    func testWhatIsSavedAndReadBack() throws {
        let d = Desk()
        d.type("teh " + B + "cat ")
        let saved = d.engine.user.persisted()
        XCTAssertEqual(saved.rejected, ["teh": 1])
        let data = try JSONEncoder().encode(saved)
        let back = try JSONDecoder().decode(UserModel.self, from: data)
        XCTAssertEqual(back.rejected, ["teh": 1])
        // A file from before this was added has no such field.
        let old = try JSONDecoder().decode(UserModel.self, from: Data(#"{"words":{},"bigrams":{},"trigrams":{},"keep":["teh"],"casing":{},"total":0}"#.utf8))
        XCTAssertTrue(old.rejected.isEmpty)
        d.engine.user.clear()
        XCTAssertTrue(d.engine.user.rejected.isEmpty)
    }
}
