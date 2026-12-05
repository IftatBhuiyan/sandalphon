/// Whether what Accessibility says a field holds can be believed.
///
/// Some editors take keys in one place and show text in another: Google Docs sends every key to a hidden helper
/// field it empties straight away, and draws the document itself. Read there, the field never ends with what was
/// just typed, which on its own looks like the text changing under us, and correcting would stop after every key.
/// A field that answers the same thing again and again while keys go into it is not following the typing; its
/// text is then taken as unknown, and corrections go on from the keys alone, as in an app that shows nothing.
public struct FieldTrust {
    /// Reads in a row, each after a key, that came back the same and without the key.
    static let enough = 2

    private var field: Int?
    private var lastText: String?
    private var frozen = 0
    /// The field that answers but does not follow the typing, once one has been seen.
    public private(set) var unreadable: Int?

    public init() {}

    /// Whether reads of `field` can be believed.
    public func trusts(_ field: Int?) -> Bool { field == nil || field != unreadable }

    /// A read of `field` after a key, which showed `text` before the caret where the keys typed did not stand.
    public mutating func mismatch(field: Int, text: String) {
        if field != self.field {
            self.field = field
            lastText = nil
            frozen = 0
        }
        // Text that keeps changing is a field we are simply out of step with (another app wrote to it): that
        // is a reason to stop, not to go on blind.
        frozen = text == lastText ? frozen + 1 : 1
        lastText = text
        if frozen >= Self.enough { unreadable = field }
    }

    /// A read of `field` that showed exactly what was typed: it can be believed after all.
    public mutating func matched(field: Int) {
        if field == self.field { frozen = 0; lastText = nil }
        if field == unreadable { unreadable = nil }
    }

    /// Focus went to another field.
    public mutating func moved(to field: Int?) {
        guard field != self.field else { return }
        self.field = field
        lastText = nil
        frozen = 0
        if field != unreadable { unreadable = nil }
    }
}
