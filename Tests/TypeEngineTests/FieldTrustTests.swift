import XCTest
@testable import TypeEngine

/// Google Docs takes keys in a hidden field it empties at once: reads there never show what was typed.
final class FieldTrustTests: XCTestCase {
    let docs = "docs.google.com/document/d/abc/edit"

    func testTheDocsHelperIsTakenAsUnknown() {
        var t = FieldTrust()
        t.read(field: 1, text: "")
        t.mismatch(field: 1, text: "", page: docs)      // first word: nothing there
        XCTAssertTrue(t.trusts(1))
        t.mismatch(field: 1, text: "\u{200B}", page: docs) // next word: still nothing
        XCTAssertFalse(t.trusts(1))                     // corrections go on from the keys alone
        XCTAssertTrue(t.trusts(2))
    }

    func testAFullFormFieldIsNotTakenForIt() {
        // A field that stops taking keys still shows its text: hands off, as before, never blind.
        var t = FieldTrust()
        for _ in 0..<5 { t.mismatch(field: 1, text: "great vid", page: "example.com") }
        XCTAssertTrue(t.trusts(1))
    }

    func testAnEmptyHelperOnAnotherPageIsNotTakenForIt() {
        var t = FieldTrust()
        for _ in 0..<5 { t.mismatch(field: 1, text: "", page: "example.com") }
        XCTAssertTrue(t.trusts(1))
        for _ in 0..<5 { t.mismatch(field: 1, text: "", page: nil) }
        XCTAssertTrue(t.trusts(1))
        for _ in 0..<5 { t.mismatch(field: 1, text: "", page: "docs.google.com.evil.example/document/") }
        XCTAssertTrue(t.trusts(1))
        // Sheets and Slides come from the same host, and are left as before.
        for _ in 0..<5 { t.mismatch(field: 1, text: "", page: "docs.google.com/presentation/d/abc/edit") }
        XCTAssertTrue(t.trusts(1))
    }

    func testAReadWithTextRestoresTrust() {
        var t = FieldTrust()
        t.mismatch(field: 1, text: "", page: docs)
        t.mismatch(field: 1, text: "", page: docs)
        XCTAssertFalse(t.trusts(1))
        t.read(field: 1, text: "  ")
        XCTAssertFalse(t.trusts(1), "still nothing in it")
        t.read(field: 1, text: "hello")
        XCTAssertTrue(t.trusts(1), "the field shows text after all")
    }

    func testAnotherFieldStartsAfresh() {
        var t = FieldTrust()
        t.mismatch(field: 1, text: "", page: docs)
        t.mismatch(field: 1, text: "", page: docs)
        t.read(field: 2, text: "")
        XCTAssertTrue(t.trusts(1))
        t.mismatch(field: 2, text: "", page: docs)
        XCTAssertTrue(t.trusts(2), "one read is not enough")
        t.read(field: 2, text: "")                      // the same field again: the count stands
        t.mismatch(field: 2, text: "", page: docs)
        XCTAssertFalse(t.trusts(2))
    }
}
