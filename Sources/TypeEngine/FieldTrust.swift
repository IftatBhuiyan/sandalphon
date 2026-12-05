/// Whether what Accessibility says a field holds can be believed.
///
/// Google Docs sends every key to a hidden helper field it empties straight away, and draws the document itself.
/// Read there, the field never ends with what was just typed, which on its own looks like the text changing under
/// us, and correcting would stop after every key. That helper, and only that one, is taken as unreadable once it
/// has read as empty after a key twice in a row: corrections then go on from the keys alone, as in an app that
/// shows nothing. Any other field that does not show the typing (a form field that is full, an empty helper of
/// some other page) keeps the old rule: hands off until the next word.
public struct FieldTrust {
    /// Reads in a row, each after a key, that came back empty.
    static let enough = 2
    /// Pages whose editors take keys in an empty helper field: Google Docs documents (not Sheets or Slides,
    /// which are served from the same host).
    static let helperPages = ["docs.google.com/document/"]

    private var field: Int?
    private var blanks = 0
    /// The field that answers but does not follow the typing, once one has been seen.
    public private(set) var unreadable: Int?

    public init() {}

    /// Nothing but spaces and invisible marks.
    public static func isBlank(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { $0.properties.isWhitespace || $0 == "\u{200B}" || $0 == "\u{FEFF}" }
    }

    /// `page` is host and path, "docs.google.com/document/d/...".
    static func isHelperPage(_ page: String?) -> Bool {
        guard let page else { return false }
        return helperPages.contains { page.hasPrefix($0) }
    }

    /// Whether reads of `field` can be believed.
    public func trusts(_ field: Int?) -> Bool { field == nil || field != unreadable }

    /// Focus is in `field` (a number that changes whenever the field does), and a read of it showed `text`. A
    /// read with anything in it means the field shows text after all.
    public mutating func read(field: Int, text: String?) {
        moved(to: field)
        if let text, !Self.isBlank(text) {
            blanks = 0
            if unreadable == field { unreadable = nil }
        }
    }

    /// A read of `field` after a key, which showed `text` before the caret where the keys typed did not stand.
    /// `page` is the web page the field is on (host and path), if it is on one.
    public mutating func mismatch(field: Int, text: String, page: String?) {
        moved(to: field)
        guard Self.isBlank(text), Self.isHelperPage(page) else { blanks = 0; return }
        blanks += 1
        if blanks >= Self.enough { unreadable = field }
    }

    /// A read of `field` that showed exactly what was typed.
    public mutating func matched(field: Int) {
        moved(to: field)
        blanks = 0
        if unreadable == field { unreadable = nil }
    }

    /// Focus went to another field.
    public mutating func moved(to field: Int?) {
        guard field != self.field else { return }
        self.field = field
        blanks = 0
        unreadable = nil
    }
}
