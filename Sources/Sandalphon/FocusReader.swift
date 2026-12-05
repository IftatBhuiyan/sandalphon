import AppKit
import ApplicationServices
import TypeEngine

/// What the Accessibility API says about the focused text field.
struct FocusInfo {
    var role: String?
    var subrole: String?
    /// Up to 160 characters before the caret, or nil if the app does not expose its text.
    var textBefore: String?
    var selectionLength = 0
    /// The selected text, when there is a selection.
    var selectedText: String?
    /// Caret rectangle in Cocoa screen coordinates.
    var caret: CGRect?
    /// Frame of the focused element in Cocoa screen coordinates.
    var frame: CGRect?
    /// The app that owns the field, when it is not the frontmost app (a panel such as a password manager's
    /// quick-access window can take keys without becoming frontmost).
    var ownerBundleID: String?
    /// The field itself, to tell when focus has moved to another one without a click or a key.
    var element: AXUIElement?

    var isSecure: Bool { subrole == "AXSecureTextField" || role == "AXSecureTextField" }
    /// Browser address bars and search boxes: queries and URLs, not prose.
    var isAddressBar = false
    var isSearch: Bool { subrole == "AXSearchField" || isAddressBar }
    /// Single-line fields use Tab to move between fields, so Tab must not accept suggestions there.
    var isSingleLine: Bool { role == "AXTextField" || role == "AXComboBox" }
    /// The web page the field is in, as host and path ("docs.google.com/document/d/..."), looked up only for a
    /// field that reads as empty.
    var webPage: String?
}

/// Reads the focused field through Accessibility. Every call is cross-process and can be slow,
/// so this is only ever used off the keystroke path.
final class FocusReader {
    private let system = AXUIElementCreateSystemWide()
    private var frontPID: pid_t = 0

    init() {
        AXUIElementSetMessagingTimeout(system, 0.2)
    }

    /// Electron apps keep their accessibility tree off until asked.
    func prepare(pid: pid_t) {
        frontPID = pid
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    private func attribute(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success ? value : nil
    }

    private func parameterized(_ el: AXUIElement, _ name: String, _ param: CFTypeRef) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyParameterizedAttributeValue(el, name as CFString, param, &value) == .success ? value : nil
    }

    private func rangeValue(_ location: Int, _ length: Int) -> AXValue? {
        var r = CFRange(location: location, length: length)
        return AXValueCreate(.cfRange, &r)
    }

    private func rect(_ value: CFTypeRef?) -> CGRect? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var r = CGRect.zero
        guard AXValueGetValue(value as! AXValue, .cgRect, &r) else { return nil }
        return r
    }

    /// Accessibility uses a top-left origin on the primary display; AppKit uses bottom-left.
    private func flipped(_ r: CGRect) -> CGRect {
        // The primary display's height; CoreGraphics, unlike NSScreen, is safe off the main thread.
        let height = CGDisplayBounds(CGMainDisplayID()).height
        return CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height)
    }

    /// Web content (Safari, Chrome, Electron) reports the caret through text markers rather than ranges.
    private func markerCaret(_ el: AXUIElement) -> CGRect? {
        guard let markers = attribute(el, "AXSelectedTextMarkerRange"),
              let b = rect(parameterized(el, "AXBoundsForTextMarkerRange", markers)), b.height > 1 else { return nil }
        return flipped(b.width > 2 ? b : CGRect(x: b.maxX, y: b.minY, width: 1, height: b.height))
    }

    /// Where on screen `word` stands, when it ends about `back` characters before the caret. A few more keys
    /// may have been typed since `back` was counted, so nearby positions are tried and the text is checked.
    /// Nil if the app does not report positions (most web content) or the word is not found there.
    /// Only in `field`, the one the change was made in: if focus has gone elsewhere, nothing there is read.
    func bounds(of word: String, followedBy tail: String, endingBack back: Int, in field: AXUIElement) -> (rect: CGRect, font: NSFont?)? {
        var found = attribute(system, kAXFocusedUIElementAttribute as String)
        if found == nil, frontPID != 0 {
            found = attribute(AXUIElementCreateApplication(frontPID), kAXFocusedUIElementAttribute as String)
        }
        guard let focused = found, CFGetTypeID(focused) == AXUIElementGetTypeID(), CFEqual(focused, field) else { return nil }
        let el = focused as! AXUIElement
        var kind = FocusInfo()
        kind.role = attribute(el, kAXRoleAttribute as String) as? String
        kind.subrole = attribute(el, kAXSubroleAttribute as String) as? String
        guard !kind.isSecure else { return nil }
        guard let sel = attribute(el, kAXSelectedTextRangeAttribute as String), CFGetTypeID(sel) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(sel as! AXValue, .cfRange, &range), range.length == 0 else { return nil }
        let length = (word as NSString).length
        let expected = word + tail, expectedLength = (expected as NSString).length
        for extra in 0...3 {
            // The word must be followed by exactly what was typed after it, or it is some other "to".
            // Accessibility counts in UTF-16 units, so the tail is measured that way too.
            let behind = tail.count == back ? (tail as NSString).length : back
            let start = range.location - behind - extra - length
            guard start >= 0, let whole = rangeValue(start, expectedLength), let r = rangeValue(start, length),
                  (parameterized(el, kAXStringForRangeParameterizedAttribute as String, whole) as? String)?
                      .replacingOccurrences(of: "\u{2019}", with: "'") == expected.replacingOccurrences(of: "\u{2019}", with: "'") else { continue }
            guard let b = rect(parameterized(el, kAXBoundsForRangeParameterizedAttribute as String, r)), b.height > 1 else { return nil }
            // Native text views report the font; web content usually does not.
            var font: NSFont?
            if let styled = parameterized(el, kAXAttributedStringForRangeParameterizedAttribute as String, r) as? NSAttributedString,
               styled.length > 0,
               let info = styled.attribute(NSAttributedString.Key("AXFont"), at: 0, effectiveRange: nil) as? [String: Any],
               let name = info["AXFontName"] as? String, let size = (info["AXFontSize"] as? NSNumber)?.doubleValue, size > 4 {
                font = NSFont(name: name, size: size)
            }
            return (flipped(b), font)
        }
        return nil
    }

    /// Whether focus is in `field` at this moment. Asked on the key thread just before text that was checked
    /// against that field is typed again, so it waits a twentieth of a second at most; no answer counts as no.
    /// (A switch to another app is seen separately, and drops the change before it gets here.)
    static func focusIs(_ field: AXUIElement) -> Bool {
        var pid: pid_t = 0
        guard AXUIElementGetPid(field, &pid) == .success else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.05)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return false }
        return CFEqual(value, field)
    }

    private var lastPage: (element: AXUIElement, page: String?)?

    /// The page around `el`: the nearest web area above it that has a web address (a frame of its own, such as
    /// the one Google Docs takes keys in, is "about:blank" and belongs to the page around it). Remembered for the
    /// focused field, so it is looked up once, not after every key.
    private func webPage(above el: AXUIElement) -> String? {
        if let last = lastPage, CFEqual(last.element, el) { return last.page }
        let page = findPage(above: el)
        lastPage = (el, page)
        return page
    }

    private func findPage(above el: AXUIElement) -> String? {
        var node: AXUIElement? = el
        for _ in 0..<40 {
            guard let current = node else { return nil }
            if attribute(current, kAXRoleAttribute as String) as? String == "AXWebArea" {
                let value = attribute(current, kAXURLAttribute as String)
                let url = (value as? URL) ?? (value as? String).flatMap(URL.init(string:))
                if let url, url.scheme == "https" || url.scheme == "http", let host = url.host?.lowercased() {
                    return host + url.path
                }
            }
            guard let parent = attribute(current, kAXParentAttribute as String), CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
            node = (parent as! AXUIElement)
        }
        return nil
    }

    func read() -> FocusInfo? {
        // The system-wide lookup sometimes fails (Chrome, or while a system dialog is up); asking the
        // frontmost app directly still works.
        var found = attribute(system, kAXFocusedUIElementAttribute as String)
        if found == nil, frontPID != 0 {
            found = attribute(AXUIElementCreateApplication(frontPID), kAXFocusedUIElementAttribute as String)
        }
        guard let focused = found, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let el = focused as! AXUIElement
        var info = FocusInfo()
        info.element = el
        var owner: pid_t = 0
        if AXUIElementGetPid(el, &owner) == .success, owner != frontPID {
            info.ownerBundleID = NSRunningApplication(processIdentifier: owner)?.bundleIdentifier
        }
        info.role = attribute(el, kAXRoleAttribute as String) as? String
        info.subrole = attribute(el, kAXSubroleAttribute as String) as? String
        if info.isSecure { return info }
        if info.role == "AXTextField" || info.role == "AXComboBox" {
            let labels = [kAXIdentifierAttribute, kAXDescriptionAttribute, kAXRoleDescriptionAttribute, kAXTitleAttribute]
                .compactMap { attribute(el, $0 as String) as? String }.joined(separator: " ").lowercased()
            info.isAddressBar = labels.contains("address") || labels.contains("search") || labels.contains("url")
        }

        if let pos = attribute(el, kAXPositionAttribute as String), let size = attribute(el, kAXSizeAttribute as String),
           CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() {
            var p = CGPoint.zero, s = CGSize.zero
            AXValueGetValue(pos as! AXValue, .cgPoint, &p)
            AXValueGetValue(size as! AXValue, .cgSize, &s)
            info.frame = flipped(CGRect(origin: p, size: s))
        }

        guard let sel = attribute(el, kAXSelectedTextRangeAttribute as String),
              CFGetTypeID(sel) == AXValueGetTypeID() else {
            info.caret = markerCaret(el)
            return info
        }
        var range = CFRange()
        guard AXValueGetValue(sel as! AXValue, .cfRange, &range), range.location >= 0 else {
            info.caret = markerCaret(el)
            return info
        }
        info.selectionLength = range.length
        if range.length > 0 {
            info.selectedText = attribute(el, kAXSelectedTextAttribute as String) as? String
            if let r = rangeValue(range.location, range.length),
               let b = rect(parameterized(el, kAXBoundsForRangeParameterizedAttribute as String, r)), b.height > 1 {
                info.caret = flipped(b)
            } else {
                info.caret = markerCaret(el)
            }
            return info
        }

        let take = min(range.location, 160)
        if take == 0 {
            info.textBefore = ""
        } else if let r = rangeValue(range.location - take, take),
                  let s = parameterized(el, kAXStringForRangeParameterizedAttribute as String, r) as? String {
            info.textBefore = s
        } else if let count = attribute(el, kAXNumberOfCharactersAttribute as String) as? Int, count < 20_000,
                  let value = attribute(el, kAXValueAttribute as String) as? String {
            let ns = value as NSString
            if range.location <= ns.length {
                info.textBefore = ns.substring(with: NSRange(location: range.location - take, length: take))
            }
        }

        // A web field that reads as empty: which page is it on? (Google Docs takes keys in an empty helper field.)
        if let text = info.textBefore, FieldTrust.isBlank(text) { info.webPage = webPage(above: el) }

        // The character before the caret gives the most reliable line box; a zero-length range is the fallback
        // (and the only option at the start of a line).
        let lineStart = info.textBefore?.last?.isNewline ?? true
        if !lineStart, range.location > 0, let r = rangeValue(range.location - 1, 1),
           let b = rect(parameterized(el, kAXBoundsForRangeParameterizedAttribute as String, r)), b.height > 1 {
            info.caret = flipped(CGRect(x: b.maxX, y: b.minY, width: 1, height: b.height))
        } else if let r = rangeValue(range.location, 0),
                  let b = rect(parameterized(el, kAXBoundsForRangeParameterizedAttribute as String, r)), b.height > 1 {
            info.caret = flipped(b)
        }
        if info.caret == nil { info.caret = markerCaret(el) }
        return info
    }
}
