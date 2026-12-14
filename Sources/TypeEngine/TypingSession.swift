#if os(WASI)
import FoundationEssentials // keeps the web build small; nothing here needs more
#else
import Foundation
#endif

/// A change to make in the focused text field, expressed relative to the caret.
public struct Edit: Equatable {
    /// Characters to delete before the caret.
    public let deleteCount: Int
    /// Text to type afterwards.
    public let insert: String
    /// Whether the key that triggered this edit should still be delivered after it.
    public let repostKey: Bool

    public init(deleteCount: Int, insert: String, repostKey: Bool) {
        self.deleteCount = deleteCount
        self.insert = insert
        self.repostKey = repostKey
    }

    /// The same change, made with as few keys as it takes. `old` is the text being replaced: the letters it
    /// shares with the new text at the start are left where they are, so "ger" becomes "get" by retyping one
    /// letter. In an app that draws slowly, a whole word deleted and typed again is seen half done.
    public func sparing(_ old: String) -> Edit {
        guard old.count == deleteCount else { return self }
        let shared = zip(old, insert).prefix { $0 == $1 }.count
        return Edit(deleteCount: deleteCount - shared, insert: String(insert.dropFirst(shared)), repostKey: repostKey)
    }
}

/// Follows what is being typed, one key at a time, and decides when to correct or suggest.
/// It only models the text immediately before the caret; anything that moves the caret must call `reset()`.
public final class TypingSession {
    public let engine: Engine

    public private(set) var word = ""
    public private(set) var context: [String] = []
    public private(set) var suggestions: [Suggestion] = []
    /// True when we no longer know what is before the caret and should re-read it before the next key.
    public private(set) var needsSeed = true

    public var autocorrectEnabled = true
    public var suggestionsEnabled = true
    public var predictionsEnabled = true
    /// Whether suggestions would be shown as they are found. When they would not (the default: they appear only
    /// when asked for), completions and predictions are not worked out at all; `eager` still gets them.
    public var suggestionsVisible = true { didSet { if suggestionsVisible != oldValue { stale = true } } }
    /// Show every reasonable option rather than only the confident ones (the user asked to see them).
    public var eager = false { didSet { if eager != oldValue { stale = true } } }
    /// Capitalise the first word of a sentence.
    public var capitalizeSentences = true
    /// Whether the very first word in a field counts as a sentence start (not in single-line fields).
    public var capitalizeFieldStart = true
    /// Fix two-word slips ("could of", "a apple", "the the") and stray spaces before commas.
    public var grammarEnabled = true
    public var doubleSpacePeriod = true
    /// A slipped second space has just been dropped; the next key clears this.
    private var extraSpaceDropped = false
    /// Set when a second space has just been typed after this word: the caller may turn it into ". "
    /// once it has confirmed the field really ends with the word and two spaces.
    public private(set) var doubleSpaceCandidate: String?
    /// When false, nothing typed is added to the user's learned words.
    public var learningEnabled = true
    /// Text shortcuts: a key typed on its own ("`;addr`") and followed by a space or punctuation is replaced
    /// by its text. Keys are matched exactly, case included.
    public var shortcuts: [String: String] = [:]
    /// False in single-line fields, where a newline in a shortcut's text could submit the form.
    public var multiline = true
    /// A chat composer can accept multiple lines yet treat Return as Send.
    public var returnSubmits = false

    /// The current token contains something that is not prose (digits, @, /, a dot inside it...). Hands off.
    private var dirty = false
    private var afterSpace = false
    /// The previous word exactly as it stands in the text, while only spaces separate it from the caret.
    private var prevRaw: String?
    private var spaceRun = 0
    private var atFieldStart = false
    private var lastWasPeriod = false
    private var suppressed = false
    private var autoSpacePending = false
    private var pendingFix: String?
    private var analysed = false
    private var stale = false
    /// When true, suggestions are only computed by `updateSuggestions()`, keeping key handling instant.
    public var lazySuggestions = false
    private var lastCorrection: (original: String, replacement: String, delimiter: String, shortcut: Bool)?
    /// Everything typed since the last whitespace, punctuation included, for matching shortcut keys.
    private var rawToken = "" {
        didSet {
            // How much of it came from keys pressed here. One more character is a key; one fewer is Backspace;
            // anything else is the session putting back what was typed before (an undo of its own change).
            if rawToken.isEmpty { rawTyped = 0 }
            else if rawToken.count == oldValue.count + 1, rawToken.hasPrefix(oldValue) { rawTyped += 1 }
            else if rawToken.count < oldValue.count, oldValue.hasPrefix(rawToken) {
                // Backspace takes typed characters off the end first: what is left of them, never more.
                rawTyped = max(0, rawTyped - (oldValue.count - rawToken.count))
            }
            else { rawTyped = rawToken.count }
        }
    }
    /// The number of characters of `rawToken` typed here. A shortcut is expanded only when all of its key was:
    /// text that was already in the field (a page can put it there) never sets one off.
    private var rawTyped = 0
    /// A finished word typed here that the user has gone back into with Backspace, and the word typed here just
    /// before it (or the start of a sentence). If they turn "kalendr" into "calendar" and finish it, that repair
    /// is learned. Dropped at the next whitespace or punctuation, on deleting past the word's start, and whenever
    /// the caret or focus moves.
    private var reworked: (typed: String, prev: String)?
    /// A fix that has just been undone, while it is not yet clear what the user meant by that: whether they leave
    /// the word as they typed it (a rejection), put the fix back themselves, or were only deleting on their way
    /// to writing something else. See "What the user does with a fix" in Engine.swift.
    private struct Undone {
        let typed: String
        let replacement: String
        /// A word of `typed` that has a repair the user taught, which the fix may have used ("an kalendr").
        let own: String?
        /// The caret is back in the word (they deleted the space after it), and letters of it have changed.
        /// The words before it, and whether putting it back counted it as a word they use.
        var left: [String] = []
        var learned = false
        var reopened = false
        var edited = false
        /// The field is about to be read again after that Backspace: a `reset()` on the way decides nothing.
        var awaitingSeed = false
    }
    private var undone: Undone?
    /// The app's own undo or redo key was pressed while a fix (or its undoing) was the last thing done: the next
    /// reading of the field shows which of the two now stands there.
    private var appUndoWatch: (typed: String, replacement: String, wasUndone: Bool)?
    /// The fix the app's undo key last acted on, while nothing has been typed since (undo, redo, undo...).
    private var appUndoRecent: (typed: String, replacement: String)?
    /// The word that was finished by a semicolon, while the next word is being typed right after it.
    private var semicolonStem: String?
    private var semicolonTail = ""
    /// The key that finished it: a semicolon, or a comma (which sits below the apostrophe's row and is hit for it too).
    private var semicolonKey: Character = ";"
    /// The word before that key as it was typed (it may have been corrected at the key), and the words before
    /// it then (a full stop starts the sentence afresh).
    private var semicolonTyped = ""
    private var semicolonContext: [String] = []
    /// Set when a correction changed the text inside the current token; cleared at the next whitespace.
    private var rawTokenBroken = false

    // Recent corrections, newest last, kept in memory only and never more than `historyLimit`.
    public struct Correction: Identifiable, Equatable {
        public let id: Int
        /// What stood there before the correction, and what it became.
        public let original: String
        public let replacement: String
        /// What was typed, for "don't correct this again".
        let typed: String
        /// Where the replacement starts in the current run, or nil once the caret has moved and it can no
        /// longer be found safely.
        var start: Int?
        /// Whether it can still be found where it stands (see also `canRevertInPlace`).
        public var inPlace: Bool { start != nil }
        /// The same entry, marked as no longer changeable in place.
        public func detached() -> Correction {
            var c = self
            c.start = nil
            return c
        }
    }
    public private(set) var history: [Correction] = []
    /// Bumped whenever `history` changes, so a host can tell cheaply when to refresh a copy.
    public private(set) var historyVersion = 0
    public static let historyLimit = 10
    /// How far back from the caret a correction can still be changed in place. Everything from the word to the
    /// caret is checked against the field first, and Accessibility only reports about 160 characters.
    public static let revertReach = 150
    private var nextCorrectionID = 1

    // Second thoughts: everything typed since the caret last moved, exactly as it stands in the field, and
    // where each finished word sits in it, so an earlier word can be revised once later words are known.
    private struct Span {
        var start: Int
        var text: String
        let typed: String
        let left: [String]
        /// Whether it was the first word in the field, and what stood before it in its token as typed (a quote,
        /// say; nil if that is not known), for when it is opened again.
        let fieldStart: Bool
        let lead: String?
        var looks = 0
    }
    private var doc = ""
    private var spans: [Span] = []
    private var wordStart: Int?
    private var retroDue = false
    private var retroPending: (index: Int, text: String)?
    private var retroConfirmed = false
    /// Go back and fix an earlier word when what was typed after it shows it was wrong.
    public var retroEnabled = true

    private static let closers: Set<Character> = [",", ".", "!", "?", ";", ":", ")", "]", "}", "\"", "\u{201D}", "\u{2026}"]
    private static let openers: Set<Character> = ["(", "[", "{", "\"", "\u{201C}", "\u{2018}", "'"]
    private static let sentenceEnders: Set<Character> = [".", "!", "?", "\n", "\r"]
    private static let abbreviations: Set<String> = ["mr", "mrs", "ms", "dr", "st", "jr", "sr", "vs", "etc", "eg", "ie", "inc", "ltd",
                                                     "co", "no", "approx", "fig", "prof", "gen", "sgt", "est", "dept", "apt"]

    public init(engine: Engine) {
        self.engine = engine
    }

    // MARK: - Classification

    public enum KeyKind { case word, delimiter, other }

    /// How a typed character should be fed to the session.
    public func kind(of ch: Character) -> KeyKind {
        if ch.isLetter { return .word }
        if ch == "'" || ch == "\u{2019}" { return word.isEmpty ? .other : .word }
        if ch == " " || ch.isNewline || ch == "\t" { return .delimiter }
        // (A straight quote opens when nothing precedes it, except right after "don;t", where it closes.)
        if TypingSession.closers.contains(ch) { return word.isEmpty && semicolonTail.isEmpty && ch == "\"" ? .other : .delimiter }
        return .other
    }

    // MARK: - Events

    /// Caret moved, focus changed, or a shortcut ran: forget everything.
    public func reset() {
        // An undone fix left behind as it was is a rejection; one they had begun to rewrite says nothing.
        if let u = undone, !u.awaitingSeed {
            if u.reopened && u.edited { dropUndone(restored: false) } else { settleUndone() }
        }
        resetState()
    }

    /// Everything learned was just erased: forget this session too, without settling a pending undo, which
    /// would write the word whose fix was undone straight back.
    public func forgetEverything() {
        undone = nil
        appUndoWatch = nil
        appUndoRecent = nil
        engine.forgetSession()
        // The list of recent corrections holds words they typed: gone too, so none can be learned back from it.
        history = []
        historyVersion += 1
        resetState()
    }

    private func lastWord(_ text: String) -> String { normalize(String(text.split(separator: " ").last ?? "")) }

    /// A fix was undone (by Backspace here, or by the app's own undo). It is not made again for now; what the
    /// undo meant is decided by what they do next.
    private func noteUndone(typed: String, replacement: String, count: Bool = true) {
        settleUndone()
        let last = String(typed.split(separator: " ").last ?? "")
        let own = last != typed && engine.hasOwnFix(last) ? last : nil
        if count {
            engine.undone(word: typed)
            if let own { engine.undone(word: own) }
        }
        if learningEnabled { undone = Undone(typed: typed, replacement: replacement, own: own) }
    }

    /// The undo stands.
    private func settleUndone() {
        guard let u = undone else { return }
        undone = nil
        engine.rejected(word: u.typed)
        if let own = u.own { engine.rejected(word: own) }
    }

    /// The undo does not stand: they put the fix back (`restored`), or it was no judgement of the fix at all.
    private func dropUndone(restored: Bool) {
        guard let u = undone else { return }
        undone = nil
        for word in [u.typed, u.own].compactMap({ $0 }) {
            if restored { engine.restored(word: word) } else { engine.dismissed(word: word) }
        }
    }

    /// They typed on. An undone fix left as it was is a rejection; a fix left standing is accepted.
    private func movedOn() {
        appUndoRecent = nil
        if let u = undone, !u.reopened { settleUndone() }
        if let lc = lastCorrection, !lc.shortcut, learningEnabled { engine.accepted(word: lc.original) }
    }

    /// Command-Z or Command-Shift-Z is about to reach the app. If a fix was the last thing done here, the app may
    /// undo it (or redo it); the next reading of the field tells. Call before `reset()`.
    public func appUndo() {
        if let u = undone {
            appUndoWatch = (u.typed, u.replacement, true)
            undone = nil   // decided when the field has been read
        } else if let lc = lastCorrection, !lc.shortcut, lc.replacement.lowercased() != lc.original.lowercased() {
            appUndoWatch = (lc.original, lc.replacement, false)
        } else if let recent = appUndoRecent {
            appUndoWatch = (recent.typed, recent.replacement, false)
        } else if let id = latestRevertible, let entry = history.first(where: { $0.id == id }) {
            appUndoWatch = (entry.original, entry.replacement, false)
        }
    }

    /// After the app's undo or redo: which of the two words now stands before the caret.
    private func resolveAppUndo(_ text: String?) {
        guard let watch = appUndoWatch else { return }
        appUndoWatch = nil
        appUndoRecent = (watch.typed, watch.replacement)
        func dismiss() {
            guard watch.wasUndone else { return }
            engine.dismissed(word: watch.typed)
        }
        guard let text else { return dismiss() }
        let shown = String(text.reversed().drop { $0.isWhitespace || TypingSession.closers.contains($0) }.reversed())
            .replacingOccurrences(of: "\u{2019}", with: "'")
        func ends(with word: String) -> Bool {
            guard shown.hasSuffix(word) else { return false }
            let before = shown.dropLast(word.count).last
            return before == nil || !(before!.isLetter || before! == "'")
        }
        let original = ends(with: watch.typed), fixed = ends(with: watch.replacement)
        if original, !fixed || watch.typed.count > watch.replacement.count {
            // The app took the fix back. Not made again for now; what they type next says whether it stands.
            noteUndone(typed: watch.typed, replacement: watch.replacement, count: !watch.wasUndone)
            // The fix was learned as a use of the word it put in; that use was never theirs. (The words before
            // it are gone by now, so only the word itself is taken back: a phrase is saved only with its words.)
            if !watch.wasUndone, learningEnabled {
                for w in watch.replacement.split(separator: " ") { engine.unlearn(word: String(w), context: []) }
            }
            if undone != nil, !dirty, normalize(word) == lastWord(watch.typed) { undone?.reopened = true }
            refresh()   // what was worked out for the word before it was held no longer applies
        } else if fixed, watch.wasUndone {
            // Redo: the fix is back, by their own choice.
            engine.restored(word: watch.typed)
        } else {
            dismiss()
        }
    }

    private func resetState() {
        reworked = nil
        word = ""
        wordFromField = false
        extraSpaceDropped = false
        context = []
        suggestions = []
        dirty = false
        afterSpace = false
        suppressed = false
        autoSpacePending = false
        lastCorrection = nil
        rawToken = ""
        semicolonStem = nil
        semicolonTail = ""
        rawTokenBroken = false
        prevRaw = nil
        spaceRun = 0
        atFieldStart = false
        lastWasPeriod = false
        doubleSpaceCandidate = nil
        clearRun()
        needsSeed = true
    }

    /// Re-establishes state from the text before the caret, or (nil) from nothing at all,
    /// in which case the session stays hands-off until the next whitespace.
    public func seed(textBeforeCaret: String?) {
        let typed = rawToken, typedCount = rawTyped   // what the keys here typed, for shortcut keys
        // (An undone fix whose word they have just stepped back into is carried across this reading.)
        if undone?.awaitingSeed == true { resetState() } else { reset() }
        needsSeed = false
        defer {
            if var u = undone, u.awaitingSeed {
                u.awaitingSeed = false
                u.reopened = true
                // Still the word as they typed it, caret right after it: wait and see. Anything else: it stood.
                if textBeforeCaret == nil || dirty || normalize(word) != lastWord(u.typed) {
                    undone = u
                    settleUndone()
                } else {
                    // The word is open again, so its use is taken back; whatever is finished here is counted then.
                    if u.learned {
                        var before = u.left
                        for part in u.typed.split(separator: " ") {
                            engine.unlearn(word: String(part), context: before)
                            before.append(normalize(String(part)))
                        }
                        u.learned = false
                    }
                    undone = u
                }
            }
            resolveAppUndo(textBeforeCaret)
        }
        guard let text = textBeforeCaret else {
            dirty = true
            return
        }
        let tail = String(text.suffix(160)).replacingOccurrences(of: "\u{2019}", with: "'")
        var token = Substring(tail)
        var before = Substring("")
        if let i = tail.lastIndex(where: { $0.isWhitespace }) {
            token = tail[tail.index(after: i)...]
            before = tail[..<i]
        }
        rawToken = token.count <= 64 ? String(token) : ""
        // Read from the field: only what the keys here are known to have typed counts as typed.
        rawTyped = rawToken == typed ? typedCount : 0
        rawTokenBroken = false
        while let f = token.first, TypingSession.openers.contains(f) { token = token.dropFirst() }
        if token.isEmpty {
            dirty = false
        } else if token.count < 30 && token.allSatisfy({ $0.isLetter || $0 == "'" }) {
            word = String(token)
            wordFromField = true
        } else {
            dirty = true
        }
        var atStart = tail.count < 160
        atFieldStart = atStart
        if let cut = before.lastIndex(where: { TypingSession.sentenceEnders.contains($0) }) {
            // Only a full stop that closes a real word starts a sentence ("3.5" and "e.g." do not).
            let ender = before[cut]
            let lead = before[..<cut]
            let closesWord = ender != "." || (lead.last?.isLetter == true
                && !TypingSession.abbreviations.contains(normalize(String(lead.split(whereSeparator: { !$0.isLetter }).last ?? ""))))
            before = before[before.index(after: cut)...]
            atStart = closesWord
            atFieldStart = false
        }
        let words = before.split(whereSeparator: { !($0.isLetter || $0 == "'") }).map { normalize(String($0)) }
        context = (atStart ? [Lexicon.startToken] : []) + words
        if context.count > 3 { context.removeFirst(context.count - 3) }
        refresh()
    }

    /// A letter or in-word apostrophe (`.word`), or any other non-delimiter character (`.other`).
    public func character(_ ch: Character) {
        movedOn()
        if undone?.reopened == true { undone?.edited = true }
        wordFromField = false
        lastCorrection = nil
        extraSpaceDropped = false
        if !rawTokenBroken, rawToken.count < 64 { rawToken.append(ch) }
        autoSpacePending = false
        afterSpace = false
        doubleSpaceCandidate = nil
        lastWasPeriod = false
        if kind(of: ch) == .word {
            if semicolonStem != nil, ch.isLetter, semicolonTail.count < 6 { semicolonTail.append(ch) } else { semicolonStem = nil }
            if word.isEmpty {
                if spaceRun != 1 { prevRaw = nil }
                spaceRun = 0
                wordStart = dirty ? nil : doc.count
            }
            if !dirty { word.append(ch) } else if context == [Lexicon.startToken] { context = [] }
        } else {
            reworked = nil   // "(calendar" is something new, not a repair
            semicolonStem = nil
            semicolonTail = ""
            if context == [Lexicon.startToken], !(word.isEmpty && !dirty && TypingSession.openers.contains(ch)) { context = [] }
            prevRaw = nil
            spaceRun = 0
            if !(word.isEmpty && !dirty && TypingSession.openers.contains(ch)) {
                dirty = true
                word = ""
            }
        }
        doc.append(ch)
        refresh()
    }

    /// Space, newline or closing punctuation. A non-nil result must be applied instead of the key itself.
    public func delimiter(_ ch: Character) -> Edit? {
        // Never replace a send key with a correction and a synthetic Return. The next
        // keystroke belongs to a new draft, even if the composer still has focus.
        if returnSubmits, ch.isNewline {
            reset()
            return nil
        }
        // A second space after a word that hardly ever ends a sentence ("want to  keep") is a slip of the thumb.
        // It is dropped before anything else is touched, so the session stays exactly as it was after the
        // first space (Backspace still undoes a correction, "to  to" is still seen as a repeat). Once only:
        // a third press goes through.
        if ch == " ", word.isEmpty, !dirty, spaceRun == 1, !extraSpaceDropped, doubleSpacePeriod, autocorrectEnabled,
           let prev = prevRaw, engine.rarelyEndsSentence(prev) {
            extraSpaceDropped = true
            return Edit(deleteCount: 0, insert: "", repostKey: false)
        }
        // A repair ends here, whether or not a word was finished to complete it.
        let repairing = reworked
        reworked = nil
        movedOn()
        if let u = undone, u.reopened {
            // They stepped back into the word whose fix was undone, and now finish a word there.
            let now = normalize(word)
            if dirty || word.isEmpty { dropUndone(restored: false) }
            else if now == lastWord(u.typed) {                                      // as they typed it: it stands
                settleUndone()
                wordFromField = false   // and is a word they use, typed here
            }
            else if now == lastWord(u.replacement) { dropUndone(restored: true) }  // the fix, by their own hand
            else { dropUndone(restored: false) }                                   // something else: judged afresh
        }
        let stemBeforeSemicolon = semicolonStem, lettersAfter = semicolonTail
        semicolonStem = nil   // set again below if this delimiter is itself a semicolon
        semicolonTail = ""
        let droppedBefore = extraSpaceDropped
        extraSpaceDropped = false
        var edit: Edit?
        let isSpace = ch == " " || ch == "\t"
        doubleSpaceCandidate = nil
        if let e = expandShortcut(before: ch) { return e }
        // (Kept only if every character of it was typed here: what a field supplied is never given back as typed.)
        let lead = rawTokenBroken || rawTyped != rawToken.count || !rawToken.hasSuffix(word) ? nil : String(rawToken.dropLast(word.count))
        if ch.isWhitespace {
            rawToken = ""
            rawTokenBroken = false
        } else if !rawTokenBroken, rawToken.count < 64 { rawToken.append(ch) }

        // "word " + "." after an accepted suggestion becomes "word."; so does a stray space before a comma.
        let afterAccept = autoSpacePending && [".", ",", "!", "?", ";", ":"].contains(ch)
        let strayComma = grammarEnabled && autocorrectEnabled && ch == "," && spaceRun == 1 && prevRaw != nil
        if word.isEmpty && (afterAccept || strayComma) {
            autoSpacePending = false
            lastCorrection = nil
            afterSpace = false
            dirty = true
            prevRaw = nil
            spaceRun = 0
            lastWasPeriod = ch == "."
            if ch == "." || ch == "!" || ch == "?" { context = [Lexicon.startToken] }
            suggestions = []
            docRemove(1)
            doc.append(ch)
            return Edit(deleteCount: 1, insert: "", repostKey: true)
        }
        autoSpacePending = false
        lastCorrection = nil

        var committed: String?
        // The semicolon sits next to the apostrophe and is often hit in its place: "don;t", "i;m". When the word
        // before a semicolon and the letters typed straight after it, joined by an apostrophe, make a known
        // word, that is what was meant: so is a known word and its "s" ("amy;s"), and the same with a comma
        // ("don,t"). (Not if the user has undone it before.)
        let key = String(semicolonKey)
        // (And not in a list written without spaces, "red,s,blue": there the key is what it says.)
        let keySlip = word.isEmpty && dirty && autocorrectEnabled && !lettersAfter.isEmpty && String(ch) != key
        var mendedSlip: String?
        if keySlip, let stem = stemBeforeSemicolon, !engine.leftAlone(normalize(stem + key + lettersAfter)) {
            if semicolonKey != ".", engine.lexicon.contains(normalize(stem + "'" + lettersAfter))
                || (lettersAfter == "s" && stem.count >= 3 && !stem.hasSuffix("s") && engine.isKnown(normalize(stem))
                    // (unless the key was a slip for the letter beside it: "fee;s" is "feels", "see,s" is "seems")
                    && !engine.isKnown(normalize(stem + (semicolonKey == ";" ? "l" : "m") + "s"))) {
                mendedSlip = stem + "'" + lettersAfter
            } else {
                mendedSlip = keyInsideWord(stem: semicolonTyped, key: semicolonKey, tail: lettersAfter)
            }
        }
        if let stem = stemBeforeSemicolon, let slip = mendedSlip {
            let typed = stem + key + lettersAfter
            context = semicolonContext
            if !context.isEmpty { context.removeLast() } // the stem, counted as a word at the semicolon
            let mended = engine.autocorrection(for: slip, context: context) ?? slip
            docRemove(typed.count)
            record(original: typed, replacement: mended, typed: typed, start: doc.count)
            doc += mended
            edit = Edit(deleteCount: typed.count, insert: mended, repostKey: true).sparing(typed)
            if !ch.isNewline { lastCorrection = (typed, mended, String(ch), false) }
            // The stem was learned as a word at the semicolon; it is the whole word that was typed.
            // (A stem that was only read from the field was not learned, so there is nothing of it to take back.)
            if learningEnabled {
                if lastCommitFromField { engine.learn(word: mended, context: context) }
                else { engine.relearn(from: stem, to: mended, context: context) }
            }
            lastCommitFromField = false
            context.append(normalize(mended))
            if context.count > 3 { context.removeFirst(context.count - 3) }
            committed = mended
            dirty = false
            // The text no longer matches the keys typed, so nothing up to the next space can be a shortcut.
            rawToken = ""
            rawTokenBroken = !ch.isWhitespace
        } else if !word.isEmpty && !dirty {
            var final = word
            var heldBack = false
            if autocorrectEnabled {
                // Spelling: normally already worked out while the word was being typed.
                // Before a semicolon, a stem that only exists with an apostrophe ("couldn", "didn") is left alone:
                // the semicolon may be a slip for the apostrophe, settled when the next word is finished.
                let awaitsApostrophe = (ch == ";" || ch == ",") && engine.startsContraction(word) && !engine.isKnown(normalize(word))
                if !awaitsApostrophe {
                    let fix = analysed ? pendingFix : engine.autocorrection(for: word, context: context)
                    // On Return, which may send the text, a fix the user taught it could not be undone: leave
                    // those out.
                    let safe = ch.isNewline ? engine.autocorrection(for: word, context: context, ownFixes: false) : fix
                    heldBack = safe != fix
                    if let safe { final = safe }
                }
                // Capital at the start of a sentence.
                if capitalizeSentences, context == [Lexicon.startToken], !(atFieldStart && !capitalizeFieldStart),
                   let first = final.first, first.isLowercase, final.dropFirst().allSatisfy({ !$0.isUppercase }) {
                    final = first.uppercased() + final.dropFirst()
                }
            }
            var original = word
            var deleteCount = word.count
            var replacedPrevious = false
            if autocorrectEnabled, grammarEnabled, let prev = prevRaw, let fixed = engine.pairFix(prev: prev, word: final) {
                original = prev + " " + word
                deleteCount = prev.count + 1 + word.count
                final = fixed
                replacedPrevious = true
            }
            if final != word || replacedPrevious {
                edit = Edit(deleteCount: deleteCount, insert: final, repostKey: true)
                // (Not for a two-word fix: what stands between the two words in the field may be a tab.)
                if !replacedPrevious { edit = edit?.sparing(original) }
                // The text before the caret no longer matches the keys typed, so nothing up to the next space
                // can be a shortcut ("dont,x" after "dont" became "don't").
                if !ch.isWhitespace {
                    rawToken = ""
                    rawTokenBroken = true
                }
                if !ch.isNewline { lastCorrection = (original, final, String(ch), false) }
            }
            let left = Array(context.suffix(2))
            if edit != nil {
                docRemove(deleteCount)
                // A capital at the start of a sentence is not worth listing among corrections.
                let onlyCapital = !replacedPrevious && final.lowercased() == word.lowercased()
                    && final.dropFirst() == word.dropFirst()
                if !onlyCapital {
                    record(original: original, replacement: final, typed: replacedPrevious ? original : word,
                           start: replacedPrevious || wordStart != nil ? doc.count : nil)
                }
                doc += final
            }
            if !replacedPrevious, let start = wordStart, !final.contains(" "), start + final.count == doc.count {
                spans.append(Span(start: start, text: final, typed: word, left: left, fieldStart: atFieldStart, lead: lead))
                retroDue = true
            }
            if replacedPrevious, !context.isEmpty { context.removeLast() }
            // The user's own repair of a word they had typed: learn it, unless we made the change ourselves.
            if let r = repairing, learningEnabled, final.lowercased() == word.lowercased(), !replacedPrevious {
                engine.learnOwnFix(typed: r.typed, word: word, after: r.prev)
            }
            commit(final)
            // A word left standing only because its fix was held back is not one the user chose to keep.
            if heldBack, learningEnabled, !replacedPrevious { engine.unlearn(word: final, context: left) }
            committed = final
            atFieldStart = false
        }

        // Remembered only for the very next word, typed straight after the semicolon.
        // (After a fix of two words, "a apple" -> "an apple", only the last of them is the stem.)
        let stemCommitted = committed.flatMap { $0.split(separator: " ").last.map(String.init) }
        semicolonStem = ch == ";" || ch == "," || ch == "." ? stemCommitted : nil
        semicolonKey = ch
        semicolonTyped = word.isEmpty ? stemCommitted ?? "" : word
        semicolonContext = context

        word = ""
        wordStart = nil
        doc.append(ch)
        if doc.count > 400 { clearRun() }
        suppressed = false
        dirty = !(isSpace || ch.isNewline)
        afterSpace = isSpace
        if isSpace {
            if let committed {
                prevRaw = committed.split(separator: " ").last.map(String.init)
                spaceRun = 1
            } else if spaceRun >= 1 {
                spaceRun += 1
                if spaceRun == 2, !droppedBefore, doubleSpacePeriod, autocorrectEnabled, let prev = prevRaw { doubleSpaceCandidate = prev }
            } else {
                prevRaw = nil
            }
        } else {
            prevRaw = nil
            spaceRun = 0
        }

        // Where does a new sentence begin? After ! and ?, and after a full stop that closes a real word:
        // not an abbreviation, an initial, a number, a domain or an ellipsis.
        if ch == "!" || ch == "?" || ch.isNewline {
            context = [Lexicon.startToken]
        } else if ch == "." {
            if let w = committed, w.count >= 2, !lastWasPeriod, !TypingSession.abbreviations.contains(normalize(w)) {
                context = [Lexicon.startToken]
            } else {
                context = []
            }
        }
        if !isSpace { lastWasPeriod = ch == "." }

        if ch.isNewline {
            // Return often submits or clears the field; look again before trusting anything.
            suggestions = []
            needsSeed = true
        } else {
            refresh()
        }
        return edit
    }

    /// A key beside a letter, or one hit on the way to the next, inside a word: "p;ease", "probab;y",
    /// "email.s", "befor.e". The word without it, or with the letter beside it, when that is a word of some
    /// length the typed halves are not.
    private func keyInsideWord(stem: String, key: Character, tail: String) -> String? {
        guard stem.allSatisfy(\.isLetter), tail.allSatisfy(\.isLowercase) else { return nil }
        // A file or folder name: "merge.d", "main.c", "notes.m".
        if key == ".", tail.count == 1, "dhcmoar".contains(tail) { return nil }
        let lowStem = normalize(stem)
        // Two words with the space missing ("it;then", "some.one") are left as they are.
        if engine.isKnown(lowStem), tail.count >= 2, engine.isKnown(tail) { return nil }
        let beside: [Character: String] = [";": "lp", ",": "mk", ".": "l"]
        var best: (word: String, p: Float)?
        for letter in [""] + (beside[key] ?? "").map(String.init) {
            let whole = stem + letter + tail
            let low = normalize(whole)
            guard low.count >= 5, engine.lexicon.contains(low) else { continue }
            let p = engine.probability(low, context: [])
            if best == nil || p > best!.p { best = (whole, p) }
        }
        if let best { return best.word }
        // Otherwise a slip in the word as well: what it would be corrected to without the key.
        let joined = stem + tail
        guard joined.count >= 5, !engine.isKnown(normalize(joined)),
              let fix = engine.autocorrection(for: joined, context: []), !fix.contains(" ") else { return nil }
        return fix
    }

    /// A shortcut key just finished: replace it with its text, then deliver the key that ended it.
    private func expandShortcut(before ch: Character) -> Edit? {
        guard !shortcuts.isEmpty, !rawToken.isEmpty, rawTyped == rawToken.count, var text = shortcuts[rawToken] else { return nil }
        if !multiline || returnSubmits {
            // Every kind of line break, so nothing in a shortcut can submit a one-line field.
            text = String(text.map { $0.isNewline ? " " : $0 })
        }
        let key = rawToken
        rawToken = ""
        // What follows is the user's own text: start afresh after it.
        clearRun()
        word = ""
        wordStart = nil
        context = []
        prevRaw = nil
        spaceRun = 0
        autoSpacePending = false
        suggestions = []
        dirty = !(ch == " " || ch == "\t" || ch.isNewline)
        afterSpace = ch == " " || ch == "\t"
        lastCorrection = ch.isNewline ? nil : (key, text, String(ch), true)
        if ch.isNewline { needsSeed = true }
        return Edit(deleteCount: key.count, insert: text, repostKey: true)
    }

    /// The caller replaced the two spaces after a word with ". ".
    public func appliedDoubleSpacePeriod() {
        doubleSpaceCandidate = nil
        rawToken = ""
        prevRaw = nil
        spaceRun = 0
        context = [Lexicon.startToken]
        afterSpace = true
        dirty = false
        lastCorrection = nil
        docRemove(2)
        doc += ". "
        refresh()
    }

    /// Backspace. A non-nil result undoes the last autocorrection and must be applied instead of the key.
    public func backspace() -> Edit? {
        semicolonStem = nil   // whatever was before the semicolon may be about to change
        semicolonTail = ""
        autoSpacePending = false
        afterSpace = false
        prevRaw = nil
        spaceRun = 0
        doubleSpaceCandidate = nil
        if let lc = lastCorrection, word.isEmpty, lc.shortcut {
            // Put the shortcut's key back as typed. It is not a word, so nothing is learned from it.
            lastCorrection = nil
            clearRun()
            context = []
            dirty = true
            rawToken = lc.delimiter.first?.isWhitespace == true ? "" : lc.original + lc.delimiter
            rawTyped = 0   // put back by an undo, not typed afresh: no shortcut key is made of it
            return Edit(deleteCount: lc.replacement.count + lc.delimiter.count,
                        insert: lc.original + lc.delimiter, repostKey: false).sparing(lc.replacement + lc.delimiter)
        }
        if let lc = lastCorrection, word.isEmpty {
            lastCorrection = nil
            // Undoing a mere capital says nothing about the spelling, so the word is not frozen as typed.
            let onlyCapital = lc.replacement.lowercased() == lc.original.lowercased()
            // One undo decides nothing for good (it may be a slip of the hand, or the first Backspace of many):
            // the fix is not made again for now, and what they do next says what the undo meant.
            let fromField = lastCommitFromField
            if let i = history.lastIndex(where: { $0.replacement == lc.replacement && $0.original == lc.original }) {
                history.remove(at: i)
                historyVersion &+= 1
            }
            let parts = lc.replacement.split(separator: " ").count
            context.removeLast(min(parts, context.count))
            // What was put there is no longer in the text, so its use is taken back; that covers the same word
            // again, only without its capital, which would otherwise be counted twice.
            if learningEnabled, !lastCommitFromField {
                var before = context
                for part in lc.replacement.split(separator: " ") {
                    engine.unlearn(word: String(part), context: before)
                    before.append(normalize(String(part)))
                }
            }
            // A word that was only read from the field stays unlearned when its correction is undone.
            wordFromField = lastCommitFromField
            let left = context
            // (Counted before the word is held: what stands after an undo is a use of it, like any other.)
            commit(lc.original)
            if !onlyCapital {
                noteUndone(typed: lc.original, replacement: lc.replacement)
                undone?.left = left
                undone?.learned = learningEnabled && !fromField
            }
            dirty = lc.delimiter != " "
            afterSpace = lc.delimiter == " "
            // Only the capital changes, so the word stays where it is, open to Backspace like any other.
            var same = spans.last
            if !onlyCapital || same?.text != lc.replacement
                || (same.map { $0.start + $0.text.count + lc.delimiter.count } ?? -1) != doc.count { same = nil }
            docRemove(lc.replacement.count + lc.delimiter.count)
            doc += lc.original + lc.delimiter
            if var span = same {
                span.text = lc.original
                spans.append(span)
            }
            refresh()
            return Edit(deleteCount: lc.replacement.count + lc.delimiter.count,
                        insert: lc.original + lc.delimiter, repostKey: false).sparing(lc.replacement + lc.delimiter)
        }
        lastCorrection = nil
        if var u = undone {
            if !u.reopened {
                // Deleting the space after the word whose fix was undone: stepping back into it.
                u.reopened = true
                u.awaitingSeed = true
                undone = u
            } else if word.isEmpty {
                dropUndone(restored: false)   // deleted the whole word and more: they were clearing, not judging
            } else {
                u.edited = true
                undone = u
            }
        }
        if !rawToken.isEmpty { rawToken.removeLast() }
        if word.isEmpty { reworked = nil }   // deleting past the start of the word: not a repair of it
        if !word.isEmpty {
            word.removeLast()
            docRemove(1)
            refresh()
        } else if !dirty, let last = spans.last, last.start + last.text.count + 1 == doc.count, doc.last == " " {
            // Backspacing over the space after a finished word, to go back into it. The session knows exactly
            // what stands there, so it carries on without having to ask the app: the word is open again.
            docRemove(1)
            spans.removeLast()
            word = last.text
            wordStart = last.start
            atFieldStart = last.fieldStart
            // What now stands before the caret, as typed, for matching shortcut keys.
            rawToken = last.lead.map { $0 + last.text } ?? ""
            rawTokenBroken = last.lead == nil
            if context.last == normalize(last.text) { context.removeLast() }
            // It was not what they meant: take back the use, as it was counted.
            if learningEnabled { engine.unlearn(word: last.text, context: last.left) }
            // A repair of it is learned only after a word typed here just before it, or at a sentence start:
            // nothing that was already in the field is kept.
            if last.left.last == Lexicon.startToken {
                reworked = (last.text, Lexicon.startToken)
            } else if let before = spans.last, before.start + before.text.count + 1 == last.start,
                      doc.dropFirst(before.start + before.text.count).first == " ",
                      normalize(before.text) == last.left.last {
                reworked = (last.text, normalize(before.text))
            }
            retroPending = nil
            retroConfirmed = false
            refresh()
            return nil
        } else {
            suggestions = []
            clearRun()
            needsSeed = true
        }
        return nil
    }

    /// Inserts suggestion `index` in place of the current word.
    public func accept(_ index: Int) -> Edit? {
        updateSuggestions()
        guard suggestions.indices.contains(index) else { return nil }
        let text = suggestions[index].text
        let edit = Edit(deleteCount: word.count, insert: text + " ", repostKey: false)
        rawToken = ""
        reworked = nil
        extraSpaceDropped = false
        commit(text)
        docRemove(word.count)
        doc += text + " "
        wordStart = nil
        word = ""
        dirty = false
        suppressed = false
        lastCorrection = nil
        autoSpacePending = true
        afterSpace = true
        prevRaw = text.split(separator: " ").last.map(String.init)
        spaceRun = 1
        atFieldStart = false
        refresh()
        return edit
    }

    /// Hide suggestions until the current word is finished.
    public func dismiss() {
        suppressed = true
        suggestions = []
    }

    // MARK: - Second thoughts

    /// A change to a word further back: move left `back` characters, replace, and come back.
    /// A change to text that is no longer right before the caret: `back` characters before it, replace
    /// `deleteCount` characters with `insert`. `tail` is the text between the change and the caret.
    public struct RetroFix: Equatable {
        public let back: Int
        public let deleteCount: Int
        public let insert: String
        public let tail: String
        /// How many letters at the start of the old text and of `insert` are the same, and so need not be typed again.
        public var shared = 0

        /// Whether the change can be made by deleting back to it and typing the rest again, so the caret
        /// never has to travel. Only for a short stretch of plain text on one line: typing anything else
        /// again could do something (a line break sends a message, "@" opens a picker). Apostrophes are left
        /// out because the app may have curled them, and typing a straight one back would change the text.
        public var canRewriteTail: Bool {
            tail.count == back && back <= 48 && !tail.contains("  ")
                && tail.allSatisfy { $0.isLetter || $0.isNumber || " ,.!?;-".contains($0) }
        }
    }

    /// Counts only, for diagnostics.

    /// When a revision is waiting, the text the field must end with for it to be safe to apply.
    public var pendingRetroTail: String? {
        retroPending != nil && !retroConfirmed ? String(doc.suffix(100)) : nil
    }

    /// A revision has been checked against the field and waits for the next key.
    public var retroIsConfirmed: Bool { retroConfirmed && retroPending != nil }

    /// The caller compared `pendingRetroTail` with the real field.
    public func confirmRetro(matches: Bool) {
        if matches {
            retroConfirmed = retroPending != nil
        } else {
            clearRun() // the field is not what we think it is: revise nothing
        }
    }

    /// Hands over a confirmed revision and updates the session as if it had been applied.
    public func takeRetro() -> RetroFix? {
        guard retroConfirmed, let pending = retroPending, spans.indices.contains(pending.index) else { return nil }
        retroPending = nil
        retroConfirmed = false
        let span = spans[pending.index]
        let end = span.start + span.text.count
        let back = doc.count - end
        guard back >= 0, back <= 60 else { return nil }
        let chars = Array(doc)
        doc = String(chars[..<span.start]) + pending.text + String(chars[end...])
        if learningEnabled { engine.relearn(from: span.text, to: pending.text, context: span.left) }
        let delta = pending.text.count - span.text.count
        shiftHistory(after: span.start, by: delta, replacing: span.start)
        // Undoing this puts back what stood before (possibly an earlier fix), so that is what is remembered.
        record(original: span.text, replacement: pending.text, typed: span.text, start: span.start)
        spans[pending.index].text = pending.text
        spans[pending.index].looks = 9
        for i in spans.indices where i > pending.index { spans[i].start += delta }
        if let start = wordStart { wordStart = start + delta }
        // Keep the running context in step if the word is still part of it.
        let after = spans.count - 1 - pending.index
        let slot = context.count - 1 - after
        if after < 2, context.indices.contains(slot), context[slot] == normalize(span.text) {
            context[slot] = normalize(pending.text)
        }
        if after == 0, spaceRun == 1 { prevRaw = pending.text }
        return RetroFix(back: back, deleteCount: span.text.count, insert: pending.text, tail: String(chars[end...]),
                        shared: zip(span.text, pending.text).prefix { $0 == $1 }.count)
    }

    /// The words of the sentence that stand before `start`, as they are in the field, for the reader of sentences.
    private func sentence(before start: Int, in chars: [Character]) -> [String] {
        var from = min(start, chars.count)
        while from > 0, start - from < 300, !".!?\n".contains(chars[from - 1]) { from -= 1 }
        // (Plain Swift, not CharacterSet: the browser build has no Foundation character sets.)
        func bare(_ word: Substring) -> String {
            var w = word
            while let c = w.first, c.isPunctuation, c != "'" { w.removeFirst() }
            while let c = w.last, c.isPunctuation, c != "'" { w.removeLast() }
            return String(w)
        }
        return String(chars[from..<min(start, chars.count)]).split(whereSeparator: \.isWhitespace)
            .map(bare).filter { !$0.isEmpty }
    }

    /// Re-examines the last few finished words in the light of what followed them.
    private func planRetro() {
        guard retroEnabled, autocorrectEnabled, retroPending == nil, spans.count >= 2 else { return }
        let chars = Array(doc)
        // Words that directly follow span `i`, separated by single spaces.
        func following(_ i: Int) -> [String] {
            var out: [String] = []
            var k = i
            while out.count < 2, k + 1 < spans.count {
                let end = spans[k].start + spans[k].text.count
                guard spans[k + 1].start == end + 1, end < chars.count, chars[end] == " " else { break }
                out.append(normalize(spans[k + 1].text))
                k += 1
            }
            return out
        }
        for i in stride(from: spans.count - 2, through: max(0, spans.count - 3), by: -1) {
            let span = spans[i]
            let right = following(i)
            guard span.looks < right.count, !right.isEmpty, doc.count - (span.start + span.text.count) <= 60 else { continue }
            spans[i].looks = right.count
            if let better = engine.reconsider(typed: span.typed, current: span.text, left: span.left, right: right,
                                              before: engine.reader == nil ? nil : sentence(before: span.start, in: chars)),
               better != span.text {
                retroPending = (i, better)
                retroConfirmed = false
                return
            }
        }
    }

    private func record(original: String, replacement: String, typed: String, start: Int?) {
        // An earlier correction inside the text this one replaced ("teh the" -> "the") can no longer be changed
        // back in place: its words are gone.
        if let start {
            // Positions here are already those after the change, so only the new text's own range counts.
            let end = start + replacement.count
            for i in history.indices {
                guard let s = history[i].start else { continue }
                if s < end, start < s + history[i].replacement.count { history[i] = history[i].detached() }
            }
        }
        history.append(Correction(id: nextCorrectionID, original: original, replacement: replacement, typed: typed, start: start))
        nextCorrectionID += 1
        if history.count > TypingSession.historyLimit { history.removeFirst(history.count - TypingSession.historyLimit) }
        historyVersion &+= 1
    }

    /// Text in the run changed at `position` by `delta` characters: move the records after it.
    private func shiftHistory(after position: Int, by delta: Int, replacing changedStart: Int?) {
        guard delta != 0 || changedStart != nil else { return }
        var changed = false
        for i in history.indices {
            guard let start = history[i].start else { continue }
            if start == changedStart { history[i].start = nil; changed = true }
            else if start > position { history[i].start = start + delta; changed = true }
        }
        if changed { historyVersion &+= 1 }
    }

    /// Whether correction `id` can still be changed back where it stands: found, and near enough to the caret.
    public func canRevertInPlace(_ id: Int) -> Bool { revertTail(id) != nil }

    /// Whether `entry` still stands, unchanged and close enough to the caret, in `chars` (the run's text).
    private func inReach(_ entry: Correction, _ chars: [Character]) -> Bool {
        guard let start = entry.start, chars.count - start <= TypingSession.revertReach else { return false }
        let end = start + entry.replacement.count
        return end <= chars.count && chars[start..<end].elementsEqual(entry.replacement)
    }

    /// The corrections that can still be changed back in place, worked out in one pass over the text.
    public func revertibleIDs() -> Set<Int> {
        guard !history.isEmpty else { return [] }
        let chars = Array(doc)
        return Set(history.filter { inReach($0, chars) }.map(\.id))
    }

    /// What the field must end with for correction `id` to be changed back safely: everything from the start of
    /// the corrected text to the caret. Nil when the correction cannot be changed back in place.
    public func revertTail(_ id: Int) -> String? {
        guard let entry = history.first(where: { $0.id == id }), let start = entry.start else { return nil }
        let chars = Array(doc)
        guard inReach(entry, chars) else { return nil }
        return String(chars[start...])
    }

    /// The most recent correction that can be changed back in place.
    public var latestRevertible: Int? { history.last { revertTail($0.id) != nil }?.id }

    /// Changes correction `id` (or, for nil, the most recent one that can be) back to what stood there before,
    /// and remembers not to make it again. Returns how to edit the field, or nil if it cannot be done in place,
    /// in which case the word is still remembered.
    public func revert(_ id: Int? = nil) -> RetroFix? {
        semicolonStem = nil
        semicolonTail = ""
        prevRaw = nil         // the word before the caret may be the one being changed back
        spaceRun = 0
        let found: Int?
        if let id { found = history.firstIndex { $0.id == id } } else { found = latestRevertible.flatMap { id in history.firstIndex { $0.id == id } } }
        guard let index = found else { return nil }
        let inReach = revertTail(history[index].id) != nil
        let entry = history[index]
        // Changed back from the menu or with the key: an undo they then leave behind, so it stands at once.
        // (Once what stands there has been counted, as below.)
        defer {
            noteUndone(typed: entry.typed, replacement: entry.replacement)
            settleUndone()
        }
        history.remove(at: index)
        historyVersion &+= 1
        if lastCorrection?.replacement == entry.replacement { lastCorrection = nil }
        guard inReach, let start = entry.start else { return nil }
        let chars = Array(doc)
        let end = start + entry.replacement.count
        doc = String(chars[..<start]) + entry.original + String(chars[end...])
        let delta = entry.original.count - entry.replacement.count
        // Keep the look-back bookkeeping in step: the word there is now the original, as typed.
        if let i = spans.firstIndex(where: { $0.start == start }) {
            let old = spans[i].text
            // What stands there now is what was typed: count that, where the replacement was counted.
            if learningEnabled, !entry.original.contains(" ") {
                engine.relearn(from: old, to: entry.original, context: spans[i].left)
            }
            spans[i].text = entry.original
            spans[i].looks = 9
            let after = spans.count - 1 - i
            let slot = context.count - 1 - after
            if after < 2, !entry.original.contains(" "), context.indices.contains(slot), context[slot] == normalize(old) {
                context[slot] = normalize(entry.original)
            }
            if after == 0, spaceRun == 1 { prevRaw = entry.original }
        }
        for i in spans.indices where spans[i].start > start { spans[i].start += delta }
        if let ws = wordStart, ws > start { wordStart = ws + delta }
        if let pending = retroPending, spans.indices.contains(pending.index), spans[pending.index].start >= start {
            retroPending = nil
            retroConfirmed = false
        }
        shiftHistory(after: start, by: delta, replacing: nil)
        let back = doc.count - (start + entry.original.count)
        return RetroFix(back: back, deleteCount: entry.replacement.count, insert: entry.original, tail: String(doc.suffix(back)),
                        shared: zip(entry.replacement, entry.original).prefix { $0 == $1 }.count)
    }

    private func clearRun() {
        if history.contains(where: { $0.inPlace }) {
            for i in history.indices { history[i].start = nil }
            historyVersion &+= 1
        }
        doc = ""
        spans = []
        wordStart = nil
        retroDue = false
        retroPending = nil
        retroConfirmed = false
    }

    /// The last `n` characters were deleted from the field.
    private func docRemove(_ n: Int) {
        guard n > 0 else { return }
        if n > doc.count {
            clearRun() // reached back past where this run began
            return
        }
        doc.removeLast(n)
        while let last = spans.last, last.start + last.text.count > doc.count { spans.removeLast() }
        if let pending = retroPending, pending.index >= spans.count {
            retroPending = nil
            retroConfirmed = false
        }
    }

    // MARK: - Internals

    /// The word in progress is as it was read from the field: no letter of it was typed here, so finishing it
    /// (a space after a word someone else wrote) is not this person using the word.
    private var wordFromField = false
    /// Whether the word committed last was such a word.
    private var lastCommitFromField = false

    private func commit(_ text: String) {
        for part in text.split(separator: " ") {
            if learningEnabled, !wordFromField { engine.learn(word: String(part), context: context) }
            context.append(normalize(String(part)))
        }
        lastCommitFromField = wordFromField
        wordFromField = false
        if context.count > 3 { context.removeFirst(context.count - 3) }
    }

    private func refresh() {
        analysed = false
        pendingFix = nil
        if lazySuggestions {
            stale = true
        } else {
            updateSuggestions()
        }
    }

    /// Computes suggestions for the current state. Returns true if anything was recomputed.
    @discardableResult
    public func updateSuggestions() -> Bool {
        guard stale || !lazySuggestions else { return false }
        stale = false
        if retroDue {
            retroDue = false
            planRetro()
        }
        guard !dirty else {
            suggestions = []
            return true
        }
        let wanted = suggestionsEnabled && !suppressed && (suggestionsVisible || eager)
        if word.isEmpty {
            suggestions = wanted && predictionsEnabled && afterSpace
                ? engine.predictions(context: context).map { Suggestion(text: $0, isAutocorrect: false) }
                : []
        } else {
            analysed = true
            if !wanted {
                // Nothing will be shown, so only the correction is needed (the same decision analyze makes).
                pendingFix = engine.autocorrection(for: word, context: context)
                suggestions = []
            } else {
                let result = engine.analyze(typed: word, context: context, eager: eager)
                pendingFix = result.autocorrection
                suggestions = autocorrectEnabled ? result.suggestions
                    : result.suggestions.map { Suggestion(text: $0.text, isAutocorrect: false) }
            }
        }
        return true
    }

    /// Applies a pending revision of an earlier word to `buffer`, the way the app does just before the next key.
    /// Returns whether the text changed. Exposed for hosts that keep the text themselves (the web demo).
    @discardableResult
    public func applyPendingRetro(to buffer: inout String) -> Bool {
        if needsSeed { seed(textBeforeCaret: buffer) }
        if let tail = pendingRetroTail { confirmRetro(matches: buffer.hasSuffix(tail)) }
        guard let fix = takeRetro() else { return false }
        var chars = Array(buffer)
        let end = chars.count - fix.back
        guard end - fix.deleteCount >= 0, end <= chars.count else { return false }
        if fix.canRewriteTail {
            // As the app does it: delete back to the word and type the rest again.
            buffer = String(chars[..<(end - fix.deleteCount)]) + fix.insert + fix.tail
        } else {
            chars.replaceSubrange((end - fix.deleteCount)..<end, with: Array(fix.insert))
            buffer = String(chars)
        }
        return true
    }

    /// Feeds one key to the session and applies the result to `buffer`, which holds the text before the caret.
    /// "\u{8}" is backspace and "\t" accepts the first suggestion.
    public func type(_ ch: Character, into buffer: inout String) {
        applyPendingRetro(to: &buffer)
        func apply(_ e: Edit) {
            buffer.removeLast(min(e.deleteCount, buffer.count))
            buffer += e.insert
        }
        if ch == "\u{8}" {
            if let e = backspace() { apply(e) } else if !buffer.isEmpty { buffer.removeLast() }
        } else if ch == "\t" && (updateSuggestions() || true) && !suggestions.isEmpty {
            if let e = accept(0) { apply(e) }
        } else if kind(of: ch) == .delimiter {
            if let e = delimiter(ch) {
                apply(e)
                if e.repostKey { buffer.append(ch) }
            } else {
                buffer.append(ch)
                if let cand = doubleSpaceCandidate, buffer.hasSuffix(cand + "  ") {
                    buffer.removeLast(2)
                    buffer += ". "
                    appliedDoubleSpacePeriod()
                }
            }
        } else {
            character(ch)
            buffer.append(ch)
        }
    }

    /// Types `text` through the session against an in-memory buffer and returns the resulting text.
    /// "\u{8}" is backspace and "\t" accepts the first suggestion. Used by tests and the eval tool.
    public func simulate(typing text: String) -> String {
        var buffer = ""
        seed(textBeforeCaret: "")
        for ch in text { type(ch, into: &buffer) }
        return buffer
    }
}
