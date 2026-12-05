import XCTest
@testable import TypeEngine

/// Google Docs takes keys in a hidden field it empties at once: reads there never show what was typed.
final class FieldTrustTests: XCTestCase {
    func testAFieldThatNeverShowsTheTypingIsTakenAsUnknown() {
        var t = FieldTrust()
        t.moved(to: 7)
        t.mismatch(field: 7, text: "")       // first word: nothing there
        XCTAssertTrue(t.trusts(7))
        t.mismatch(field: 7, text: "")       // next word: still nothing
        XCTAssertFalse(t.trusts(7))           // corrections go on from the keys alone
        XCTAssertTrue(t.trusts(8))
    }

    func testTextThatKeepsChangingIsNotTakenForIt() {
        // Another app writing into the field, or reads that lag a key behind: hands off, as before.
        var t = FieldTrust()
        for text in ["he", "hel", "hell", "hello"] { t.mismatch(field: 7, text: text) }
        XCTAssertTrue(t.trusts(7))
    }

    func testAReadThatMatchesRestoresTrust() {
        var t = FieldTrust()
        t.mismatch(field: 7, text: "")
        t.mismatch(field: 7, text: "")
        XCTAssertFalse(t.trusts(7))
        t.matched(field: 7)
        XCTAssertTrue(t.trusts(7))
        // A match in between breaks the run.
        t.mismatch(field: 7, text: "x")
        t.matched(field: 7)
        t.mismatch(field: 7, text: "x")
        XCTAssertTrue(t.trusts(7))
    }

    func testAnotherFieldStartsAfresh() {
        var t = FieldTrust()
        t.mismatch(field: 7, text: "")
        t.mismatch(field: 7, text: "")
        t.moved(to: 9)
        XCTAssertTrue(t.trusts(7))
        t.mismatch(field: 9, text: "")
        XCTAssertTrue(t.trusts(9))           // one read is not enough
        t.moved(to: 9)                        // the same field again: the count stands
        t.mismatch(field: 9, text: "")
        XCTAssertFalse(t.trusts(9))
    }
}
