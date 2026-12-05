import AppKit
import Carbon.HIToolbox
import TypeEngine

/// User-facing switches, shared between the menu (main thread) and the key thread.
/// When the suggestion bar is allowed to appear.
enum SuggestMode: Int {
    case never = 0, onDemand = 1, whileTyping = 2
}

struct Settings {
    var enabled = true
    var autocorrect = true
    /// Quiet by default: nothing appears unless the user asks with the shortcut.
    var mode = SuggestMode.onDemand
    var predictions = true
    var tabAccepts = true
    var capitalizeSentences = true
    var capitalizeNames = true
    var grammar = true
    var doubleSpacePeriod = true
    var retro = true
    /// Light sweeps through the letters of a word changed behind the caret.
    var shimmer = true
    /// The shape the user pulled the map to, and how eagerly to get there (the Style page). How far it has
    /// got is the controller's to keep.
    var target = Steering.balanced
    var pace = Lean.Pace.standard
    var excluded: Set<String> = Settings.defaultExcluded

    /// Terminals, code editors and password managers: prose correction does more harm than good there.
    static let defaultExcluded: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "net.kovidgoyal.kitty",
        "org.alacritty", "dev.warp.Warp-Stable", "com.apple.dt.Xcode", "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92", "dev.zed.Zed", "com.sublimetext.4", "com.panic.Nova",
        "co.zeit.hyper", "org.tabby", "com.vscodium", "com.exafunction.windsurf",
        "com.1password.1password", "com.apple.keychainaccess", "com.apple.Spotlight",
    ]

    func isExcluded(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return excluded.contains(bundleID) || bundleID.hasPrefix("com.jetbrains.")
    }
}

/// Owns the keyboard event tap and everything that reacts to a keystroke.
///
/// Threading: the tap, the `TypingSession` and the engine all live on one dedicated high-priority thread.
/// A key is handled with in-memory work only and released immediately; suggestions are computed after the
/// key has been passed on, Accessibility is queried on a separate queue, and the panel is drawn on main.
final class Controller {
    private static let marker: Int64 = 0x53414E44 // tags events we post ourselves

    private var thread: Thread?
    private var runLoop: CFRunLoop?
    private var tap: CFMachPort?
    private var session: TypingSession?
    private var settings = Settings()
    private var appExcluded = false
    private var handsOff = false          // secure or search field, or a field of an excluded app
    private var lastFocusCheck: TimeInterval = 0
    private var field: AXUIElement?        // the field the session's text belongs to
    private var trust = FieldTrust()       // whether reads of that field follow the typing (not in Google Docs)
    private var fieldSerial = 0            // changes whenever the field does
    /// The field a look-back fix was checked against; the fix goes in only while focus is still there.
    private var retroField: AXUIElement?
    private var excludedOwner = false      // the focused field belongs to an excluded app (a panel)
    private var singleLine = false
    private var shortcuts: [String: String] = [:]
    /// Receives a copy of the recent corrections (main thread) whenever they change. Memory only.
    var onHistory: (([TypingSession.Correction]) -> Void)?
    /// How far Sandalphon has leaned the way the user chose. It moves here, on the key thread, as fixes are made
    /// and undone; `onLean` receives a copy (main thread) to show and to save. Counts only, never a word.
    private var lean = Lean()
    private var fixesCounted = (made: 0, undone: 0)
    var onLean: ((Lean) -> Void)?
    private var historyVersionSent = -1
    /// We started typing without knowing what is in the field; keep trying to find out between keys.
    private var blind = false
    private var blindTyped = ""            // the keys typed since the session lost track of the field
    private var staleRetries = 0
    private var generation: UInt64 = 0
    private var lastKey = Date.distantPast
    /// The user pressed the shortcut: show suggestions until this word is finished.
    private var requested = false
    /// Alternatives for a selected word; picking one types over the selection.
    private var selectionItems: [Suggestion]?
    private let source = CGEventSource(stateID: .combinedSessionState)

    private let reader = FocusReader()
    private let translator = KeyTranslator()
    private let axQueue = DispatchQueue(label: "sandalphon.ax", qos: .userInitiated)
    private let panel: SuggestionPanel
    private let panelLock = NSLock()
    private var panelShown = false
    private var userModelURL: URL?
    private let saveQueue = DispatchQueue(label: "app.sandalphon.save", qos: .utility)

    init(panel: SuggestionPanel) {
        self.panel = panel
        panel.onPick = { [weak self] i in self?.onKeyThread { self?.accept(i, viaClick: true) } }
    }

    // MARK: - Lifecycle (main thread)

    /// Creates the event tap. Returns false if macOS has not granted Accessibility yet.
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            let controller = Unmanaged<Controller>.fromOpaque(refcon!).takeUnretainedValue()
            return controller.handle(type: type, event: event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        tap = port
        let ready = DispatchSemaphore(value: 0)
        let t = Thread { [weak self] in
            self?.runLoop = CFRunLoopGetCurrent()
            let src = CFMachPortCreateRunLoopSource(nil, port, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            ready.signal()
            CFRunLoopRun()
        }
        t.name = "sandalphon.keys"
        t.qualityOfService = .userInteractive
        t.start()
        thread = t
        ready.wait()
        return true
    }

    func install(engine: Engine, userModelURL: URL) {
        onKeyThread {
            let s = TypingSession(engine: engine)
            s.lazySuggestions = true
            s.shortcuts = self.shortcuts
            self.session = s
            self.userModelURL = userModelURL
            self.applySettings()
        }
    }

    func update(shortcuts: [String: String]) {
        onKeyThread {
            self.shortcuts = shortcuts
            self.session?.shortcuts = shortcuts
        }
    }

    func update(settings: Settings) {
        onKeyThread {
            self.settings = settings
            self.applySettings()
            self.caretMoved()
        }
    }

    func frontmostChanged(bundleID: String?, pid: pid_t) {
        axQueue.async { self.reader.prepare(pid: pid) }
        onKeyThread {
            self.appExcluded = self.settings.isExcluded(bundleID)
            self.caretMoved()
        }
    }

    /// A click somewhere: the caret may be anywhere now.
    func mouseDown() {
        onKeyThread { self.caretMoved() }
    }

    /// Writes what has been learned, but only while the keyboard is idle so a save never delays a key.
    /// Saves what has been learned, if it changed and typing has paused (or `force`). The copy is taken on the
    /// key thread and written on another, so a key pressed meanwhile never waits for the disk. `done` runs
    /// once the file is written (or there was nothing to write).
    func saveIfIdle(force: Bool = false, done: (() -> Void)? = nil) {
        guard runLoop != nil else { done?(); return }
        onKeyThread {
            var copy: UserModel?
            if self.session != nil, force || Date().timeIntervalSince(self.lastKey) > 4 {
                copy = self.session?.engine.user.takeUnsaved()
            }
            let url = self.userModelURL
            // Always through the queue, so `done` also waits for any earlier write still under way.
            self.saveQueue.async {
                if let copy, let url, !copy.write(to: url) {
                    self.onKeyThread { self.session?.engine.user.markUnsaved() }   // tried again at the next save
                }
                done?()
            }
        }
    }

    /// Number of distinct words learned so far, delivered on the main thread.
    func learnedCount(_ completion: @escaping (Int) -> Void) {
        guard runLoop != nil else { return completion(0) }
        onKeyThread {
            let n = self.session?.engine.user.words.count ?? 0
            DispatchQueue.main.async { completion(n) }
        }
    }

    /// Forgets everything learned, in memory and on disk. `done` (main thread) says whether the file is really
    /// gone or empty: if the disk refused both the write and the removal, the old file is still there.
    func forgetLearned(done: @escaping (Bool) -> Void) {
        guard runLoop != nil else { return done(false) }
        onKeyThread {
            guard let url = self.userModelURL, let s = self.session else { return DispatchQueue.main.async { done(false) } }
            s.forgetEverything()
            s.engine.user.clear()
            // How far it has leaned came from their typing too.
            self.lean.startOver()
            s.engine.steer(self.lean.position)
            self.reportLean()
            let empty = s.engine.user.takeUnsaved()
            self.caretMoved()   // also takes the recent corrections off the menu
            // On the same queue as every other write, so an older copy can never land after this one.
            self.saveQueue.async {
                var gone = empty?.write(to: url) ?? !FileManager.default.fileExists(atPath: url.path)
                if !gone { gone = unlink(url.path) == 0 || errno == ENOENT }
                if !gone { self.onKeyThread { self.session?.engine.user.markUnsaved() } }
                DispatchQueue.main.async { done(gone) }
            }
        }
    }

    private func onKeyThread(_ block: @escaping () -> Void) {
        guard let runLoop else { return }
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue, block)
        CFRunLoopWakeUp(runLoop)
    }

    // MARK: - Key thread

    private func applySettings() {
        session?.autocorrectEnabled = settings.autocorrect
        session?.suggestionsEnabled = settings.mode != .never
        session?.suggestionsVisible = settings.mode == .whileTyping
        session?.predictionsEnabled = settings.predictions
        session?.capitalizeSentences = settings.capitalizeSentences
        session?.grammarEnabled = settings.grammar
        session?.doubleSpacePeriod = settings.doubleSpacePeriod
        session?.retroEnabled = settings.retro
        session?.engine.capitalizeNames = settings.capitalizeNames
        let before = lean
        lean.choose(target: settings.target, pace: settings.pace)
        session?.engine.steer(lean.position)
        if lean != before { reportLean() }
    }

    private var active: Bool { settings.enabled && !appExcluded && session != nil }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        if Debug.enabled, type == .keyDown, event.getIntegerValueField(.eventSourceUserData) != Controller.marker {
            // Where a key came from, never which key: enough to tell a keyboard from software that types.
            var n = 0
            var buffer = [UniChar](repeating: 0, count: 64)
            event.keyboardGetUnicodeString(maxStringLength: 64, actualStringLength: &n, unicodeString: &buffer)
            Debug.log("key zeroCode=\(event.getIntegerValueField(.keyboardEventKeycode) == 0) textLength=\(n) "
                + "source=\(event.getIntegerValueField(.eventSourceStateID)) pid=\(event.getIntegerValueField(.eventSourceUnixProcessID)) "
                + "keyboardType=\(event.getIntegerValueField(.keyboardEventKeyboardType)) active=\(active) handsOff=\(handsOff)")
        }
        guard type == .keyDown, event.getIntegerValueField(.eventSourceUserData) != Controller.marker,
              active, let session else { return pass }
        generation &+= 1
        lastKey = Date()
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags

        // Option-Escape, the classic macOS "complete this word" key, asks for suggestions.
        if code == kVK_Escape, flags.contains(.maskAlternate), !flags.contains(.maskCommand), settings.mode != .never {
            summon()
            return nil
        }
        if selectionItems != nil {
            let picking = code == kVK_Tab || code == kVK_Escape || code == kVK_Return ||
                (flags.contains(.maskControl) && [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3].contains(code))
            if !picking { endSelectionMode() }
        }

        // Control-Option-Z changes the most recent correction back, wherever the caret has got to since.
        if code == kVK_ANSI_Z, flags.contains(.maskControl), flags.contains(.maskAlternate), !flags.contains(.maskCommand),
           !flags.contains(.maskShift) {
            guard session.latestRevertible != nil else { return pass }
            undoCorrection(nil)
            return nil
        }
        if flags.contains(.maskCommand) || flags.contains(.maskControl) {
            if flags.contains(.maskControl), !flags.contains(.maskCommand), isPanelShown,
               let i = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3].firstIndex(of: code), i < currentItems.count {
                accept(i, viaClick: false)
                return nil
            }
            // The app's own undo or redo may take back a fix just made, or put it back: the session looks at
            // what stands there when the field is next read, so the fix is not simply made again.
            if code == kVK_ANSI_Z, flags.contains(.maskCommand) { session.appUndo() }
            caretMoved()
            return pass
        }

        switch code {
        case kVK_Tab:
            if settings.tabAccepts, !singleLine || requested, isPanelShown, !flags.contains(.maskShift) {
                session.updateSuggestions()
                if !currentItems.isEmpty {
                    accept(0, viaClick: false)
                    return nil
                }
            }
            caretMoved()
            return pass
        case kVK_Escape:
            if isPanelShown {
                if selectionItems != nil { endSelectionMode() } else { session.dismiss() }
                requested = false
                session.eager = false
                publish()
                return nil
            }
            // Esc can take the caret elsewhere (out of a header in Google Docs, out of a text box in Slides), and
            // where the field cannot be read nothing else would notice.
            caretMoved()
            return pass
        case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow, kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown,
             kVK_ForwardDelete:
            caretMoved()
            return pass
        case kVK_Delete:
            // What was typed while out of touch no longer stands as typed: any read of the field will do.
            blindTyped = ""
            staleRetries = 0
            if flags.contains(.maskAlternate) {
                caretMoved()
                return pass
            }
            if let edit = session.backspace() {
                inject(edit, then: nil)
                afterKey()
                return nil
            }
            if session.needsSeed { caretMoved() } else { afterKey() }
            return pass
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if selectionItems != nil, isPanelShown {
                accept(0, viaClick: false)
                return nil
            }
            let edit = handsOff ? nil : session.delimiter("\n")
            blindTyped = ""   // Return may submit or clear the field, so nothing typed before it need still be there
            staleRetries = 0
            hidePanel()
            requestSeed()
            if let edit {
                inject(edit, then: event)
                return nil
            }
            return pass
        default:
            break
        }

        // Room for more than one character, so text put in by something else (dictation, a text expander) is
        // seen for what it is rather than cut down to look like a single key.
        var length = 0
        var chars = [UniChar](repeating: 0, count: 32)
        event.keyboardGetUnicodeString(maxStringLength: 32, actualStringLength: &length, unicodeString: &chars)
        guard length > 0 else { return pass } // dead key: the real character comes with the next press
        if length >= 32 { // more text than fits: certainly not one key, and not something we can follow
            caretMoved()
            return pass
        }
        var string = String(utf16CodeUnits: chars, count: length)
        // If the event's text is just what the bare key produces, work out what the key plus its modifiers
        // really types. Text that has nothing to do with the key code was put there on purpose (dictation,
        // text expanders) and is taken as is.
        if let typed = translator.string(keyCode: code, flags: flags),
           string == typed || string == translator.string(keyCode: code, flags: []) {
            string = typed
        }
        guard string.count == 1, let ch = string.first, let scalar = ch.unicodeScalars.first,
              scalar.value >= 0x20, scalar.value != 0x7F, !(0xF700...0xF8FF).contains(scalar.value) else {
            // Several characters in one event (dictation, a text expander): text we cannot follow is going in,
            // so nothing known about the field holds any more, least of all a fix waiting to be applied.
            if string.count > 1 { caretMoved() }
            return pass
        }
        if handsOff {
            // Look again now and then, so typing is picked up as soon as focus leaves the field (a panel
            // dismissed with Esc leaves the same app frontmost and sends no other signal).
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastFocusCheck > 0.25 {
                lastFocusCheck = now
                requestSeed(after: 0.05)
            }
            return pass
        }
        // We never wait for another app here. If the field has not been read yet, stay out of the way
        // until the next space, from which point everything before the caret is known from the keys alone.
        if session.needsSeed {
            session.seed(textBeforeCaret: nil)
            blind = true
            blindTyped = ""
        }
        if blind {
            // What has been typed since we lost track: a read of the field that does not end with it is out of date.
            blindTyped.append(ch)
            if blindTyped.count > 12 { blindTyped.removeFirst() }
            staleRetries = 0 // each key gets its own tries
            requestSeed(after: 0.03)
        }

        // A revision to an earlier word that has been checked against the field goes in now, ahead of this
        // key, so it can never interleave with what is being typed.
        var held = false
        if session.retroIsConfirmed {
            // Checked against one field, typed a moment later: only if focus is still in that field. A page can
            // move focus with no key or click, and the text typed again must never land somewhere else.
            if let checked = retroField, FocusReader.focusIs(checked), let fix = session.takeRetro() {
                inject(fix)
                shimmer(over: fix, in: checked)
                held = true
            } else {
                // Focus is somewhere else (or cannot be told): nothing known about the old field may touch this
                // one, not the fix and not the word in progress. Start afresh and let the key through as it is.
                retroField = nil
                caretMoved()
                return pass
            }
            retroField = nil
        }
        if session.kind(of: ch) == .delimiter {
            requested = false
            session.eager = false
            let edit = session.delimiter(ch)
            if session.doubleSpaceCandidate != nil { checkDoubleSpace() }
            afterKey()
            if let edit {
                inject(edit, then: event)
                return nil
            }
        } else {
            session.character(ch)
            afterKey()
        }
        if held {
            // This key has to arrive after the revision, so send it down the same path.
            inject(Edit(deleteCount: 0, insert: "", repostKey: true), then: event)
            return nil
        }
        return pass
    }

    private var currentItems: [Suggestion] { selectionItems ?? session?.suggestions ?? [] }

    private func accept(_ index: Int, viaClick: Bool) {
        guard let session else { return }
        generation &+= 1
        if let items = selectionItems {
            guard items.indices.contains(index) else { return }
            // Typing over a selection replaces it.
            inject(Edit(deleteCount: 0, insert: items[index].text, repostKey: false), then: nil)
            endSelectionMode()
            caretMoved()
            return
        }
        guard let edit = session.accept(index) else { return }
        requested = false
        session.eager = false
        inject(edit, then: nil)
        afterKey()
    }

    private func endSelectionMode() {
        selectionItems = nil
        requested = false
        hidePanel()
    }

    /// Shows suggestions because the user asked: alternatives for a selected word, otherwise options for
    /// the word at the caret.
    private func summon() {
        generation &+= 1
        let gen = generation
        axQueue.async {
            let info = self.reader.read()
            self.onKeyThread {
                guard gen == self.generation, let session = self.session else { return }
                let info = self.noteField(info)
                if self.handsOff { return }
                let anchor = self.anchor(for: info)
                var items: [Suggestion] = []
                if let selected = info?.selectedText?.trimmingCharacters(in: .whitespacesAndNewlines), !selected.isEmpty {
                    if selected.count <= 24, selected.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "\u{2019}" }) {
                        items = session.engine.alternatives(for: selected, context: [])
                            .map { Suggestion(text: $0, isAutocorrect: false) }
                    }
                    self.selectionItems = items.isEmpty ? nil : items
                } else {
                    if session.needsSeed, info?.selectionLength == 0 { session.seed(textBeforeCaret: info?.textBefore) }
                    session.eager = true
                    session.updateSuggestions()
                    items = session.suggestions
                }
                self.requested = !items.isEmpty
                let tabHint = self.settings.tabAccepts
                self.setShown(!items.isEmpty)
                DispatchQueue.main.async {
                    if items.isEmpty {
                        self.panel.flash("No suggestions", anchor: anchor)
                    } else {
                        self.panel.hide()
                        self.panel.show(items, tabHint: tabHint, anchor: anchor)
                        self.setShown(self.panel.isVisible)
                    }
                }
            }
        }
    }

    private func anchor(for info: FocusInfo?) -> CGRect? {
        // Without a caret position, sit just above the field rather than over the text in it.
        info?.caret ?? info?.frame.map { CGRect(x: $0.minX, y: $0.maxY + 34, width: 1, height: 1) }
    }

    /// Steps back to an earlier word, replaces it, and returns to where the caret was.
    private lazy var shimmerOverlay = ShimmerOverlay() // made and used on the main thread only
    private var shimmerEpoch = 0                       // key thread; moves on whenever the caret may have moved

    /// Shimmers the letters of the word a look-back fix has just changed, where the app reports its position.
    private func shimmer(over fix: TypingSession.RetroFix, in field: AXUIElement) {
        guard settings.shimmer, !fix.insert.isEmpty else { return }
        let epoch = shimmerEpoch
        axQueue.asyncAfter(deadline: .now() + 0.06) {
            guard let found = self.reader.bounds(of: fix.insert, followedBy: fix.tail, endingBack: fix.back, in: field) else { return }
            self.onKeyThread {
                // A click or a switch of app since then: the word is no longer where it was found.
                guard epoch == self.shimmerEpoch else { return }
                DispatchQueue.main.async { self.shimmerOverlay.flash(fix.insert, over: found.rect, font: found.font) }
            }
        }
    }

    /// Changes a word behind the caret. Where it is safe, everything from the word to the caret is deleted
    /// and typed again in one burst, so the caret never visibly travels and nothing typed meanwhile can land
    /// in the wrong place. Otherwise the caret steps back with the arrow keys, makes the change and returns.
    private func inject(_ fix: TypingSession.RetroFix) {
        // Only the letters that differ are typed again ("ger a" to "get a" is three keys back, three forward).
        let delete = fix.deleteCount - fix.shared, insert = String(fix.insert.dropFirst(fix.shared))
        if fix.canRewriteTail {
            inject(Edit(deleteCount: fix.back + delete, insert: insert + fix.tail, repostKey: false), then: nil)
            return
        }
        func tap(_ key: Int, times: Int) {
            for _ in 0..<times {
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: down)
                    e?.flags = []
                    e?.setIntegerValueField(.eventSourceUserData, value: Controller.marker)
                    e?.post(tap: .cgSessionEventTap)
                }
            }
        }
        tap(kVK_LeftArrow, times: fix.back)
        inject(Edit(deleteCount: delete, insert: insert, repostKey: false), then: nil)
        tap(kVK_RightArrow, times: fix.back)
    }

    /// Replaces text before the caret by posting synthetic keys, then optionally re-sends the triggering key.
    private func inject(_ edit: Edit, then original: CGEvent?) {
        // Whatever is injected changes the field, so it no longer ends with the keys as typed.
        if edit.deleteCount > 0 || !edit.insert.isEmpty { blindTyped = "" }
        func post(_ e: CGEvent?) {
            guard let e else { return }
            e.setIntegerValueField(.eventSourceUserData, value: Controller.marker)
            e.post(tap: .cgSessionEventTap)
        }
        for _ in 0..<edit.deleteCount {
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Delete), keyDown: down)
                e?.flags = []
                post(e)
            }
        }
        var units = Array(edit.insert.utf16)
        while !units.isEmpty {
            var chunk = Array(units.prefix(20))
            // Never part a surrogate pair: half a character per event arrives as two broken ones.
            if chunk.count < units.count, let last = chunk.last, UTF16.isLeadSurrogate(last) { chunk.removeLast() }
            units.removeFirst(chunk.count)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                e?.flags = []
                e?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                post(e)
            }
        }
        if edit.repostKey, let original { post(original.copy()) }
    }

    // MARK: - Undo from anywhere

    /// Hands the main thread a copy of the recent corrections if they changed.
    /// Takes the fixes made and undone since the last look into the lean, and moves the engine if that is a step.
    private func advanceLean() {
        guard let session else { return }
        let made = session.fixesMade - fixesCounted.made, undone = session.fixesUndone - fixesCounted.undone
        guard made > 0 || undone > 0 else { return }
        fixesCounted = (session.fixesMade, session.fixesUndone)
        let before = lean
        for _ in 0..<min(made, 50) { lean.fixMade() }
        for _ in 0..<min(undone, 50) { lean.fixUndone() }
        if lean.position != before.position { session.engine.steer(lean.position) }
        if lean != before { reportLean() }
    }

    private func reportLean() {
        let copy = lean
        DispatchQueue.main.async { self.onLean?(copy) }
    }

    /// At launch: carries on from where the lean had got to.
    func restore(lean: Lean) {
        onKeyThread {
            self.lean = lean
            self.session?.engine.steer(lean.position)
        }
    }

    /// Back to balanced, to lean towards the same shape afresh.
    func startLeanOver() {
        onKeyThread {
            self.lean.startOver()
            self.session?.engine.steer(self.lean.position)
            self.reportLean()
        }
    }

    private func publishHistory() {
        advanceLean()
        guard let session, let onHistory else { return }
        // Entries also drop out of reach as typing goes on, so that counts as a change too.
        let reachable = session.revertibleIDs()
        let version = session.historyVersion &* 16 &+ reachable.count
        guard version != historyVersionSent else { return }
        historyVersionSent = version
        // Entries too far back to change in place are offered as "don't correct again" only.
        let copy = session.history.map { c in reachable.contains(c.id) ? c : c.detached() }
        DispatchQueue.main.async { onHistory(copy) }
    }

    /// From the menu: change correction `id` back (or, if it can no longer be found, stop making it).
    func revertFromMenu(_ id: Int) {
        // Let the menu close and the app get its keys back first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            self.onKeyThread { self.undoCorrection(id) }
        }
    }

    /// Changes a correction back in place, but only after checking that the field still ends with exactly
    /// the text the session expects; otherwise nothing is typed.
    private func undoCorrection(_ id: Int?) {
        guard let session else { return }
        guard let entryID = id ?? session.latestRevertible else { return }
        guard let fullTail = session.revertTail(entryID) else {
            _ = session.revert(entryID) // can't be found safely any more: remembered, nothing typed
            publishHistory()
            return
        }
        let tail = fullTail.replacingOccurrences(of: "\u{2019}", with: "'")
        let gen = generation
        axQueue.async {
            let info = self.reader.read()
            self.onKeyThread {
                guard gen == self.generation, let session = self.session else { return }
                let info = self.noteField(info)
                guard !self.handsOff else { return NSSound.beep() }
                let seen = info?.textBefore?.replacingOccurrences(of: "\u{2019}", with: "'")
                    .replacingOccurrences(of: "\u{00A0}", with: " ")
                guard info?.selectionLength == 0, let seen, seen.hasSuffix(tail) else {
                    NSSound.beep() // the field is not what we think it is: change nothing
                    return
                }
                self.generation &+= 1
                if let fix = session.revert(entryID) { self.inject(fix) }
                self.publishHistory()
            }
        }
    }

    /// Two spaces after a word become ". ", but only once the field is confirmed to end that way (macOS
    /// does the same thing itself in some apps, and then there is nothing left for us to do).
    private func checkDoubleSpace() {
        let gen = generation
        axQueue.asyncAfter(deadline: .now() + 0.03) {
            guard gen == self.generation else { return }
            let info = self.reader.read()
            self.onKeyThread {
                guard gen == self.generation else { return }
                let info = self.noteField(info)
                // Browsers store runs of spaces as non-breaking spaces.
                guard !self.handsOff, let session = self.session, let word = session.doubleSpaceCandidate,
                      info?.selectionLength == 0,
                      let text = info?.textBefore?.replacingOccurrences(of: "\u{00A0}", with: " "),
                      text.hasSuffix(word + "  ") else { return }
                self.generation &+= 1
                self.inject(Edit(deleteCount: 2, insert: ". ", repostKey: false), then: nil)
                session.appliedDoubleSpacePeriod()
            }
        }
    }

    /// The caret may have moved: drop what we know and look at the field again shortly.
    private func caretMoved() {
        generation &+= 1
        shimmerEpoch &+= 1
        DispatchQueue.main.async { self.shimmerOverlay.cancel() }
        requested = false
        selectionItems = nil
        blind = false
        blindTyped = ""
        staleRetries = 0
        session?.eager = false
        session?.reset()
        publishHistory()
        hidePanel()
        requestSeed()
    }

    /// Reads the text before the caret in the background. Applied only if no key arrived in the meantime.
    /// Text as compared when asking "does the field end with what was typed": apps curl quotes, turn spaces
    /// into non-breaking ones and capitalise for themselves, and none of that makes a read out of date.
    private static func loose(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\u{2018}", with: "'")
            .replacingOccurrences(of: "\u{201C}", with: "\"").replacingOccurrences(of: "\u{201D}", with: "\"")
    }

    private func requestSeed(after delay: TimeInterval = 0.06) {
        guard active else { return }
        let gen = generation
        axQueue.asyncAfter(deadline: .now() + delay) {
            let info = self.reader.read()
            self.onKeyThread {
                // While hands-off, a newer key must not stop us noticing that focus has moved to a normal field.
                if gen != self.generation, self.handsOff, info != nil {
                    _ = self.noteField(info)
                    if !self.handsOff { self.session?.reset() } // start afresh, reading the field on the next key
                }
                guard gen == self.generation, let session = self.session else { return }
                let info = self.noteField(info)
                if self.handsOff { return }
                let usable = info?.selectionLength == 0 ? info?.textBefore : nil
                if usable == nil && self.blind { return } // still nothing to go on; keep the hands-off state
                // Some apps answer with the field as it was before the last keys landed. Taking that at its word
                // would mean treating text that is already there as not yet typed ("i Want": the capital went to
                // the second word because the first was not in the answer). Ask again shortly instead.
                if self.blind, !self.blindTyped.isEmpty, let text = usable,
                   !Controller.loose(text).hasSuffix(Controller.loose(self.blindTyped)) {
                    if self.staleRetries < 3 {
                        self.staleRetries += 1
                        self.requestSeed(after: 0.12)
                    }
                    return
                }
                self.staleRetries = 0
                session.seed(textBeforeCaret: usable)
                self.blind = usable == nil
                self.blindTyped = ""
                if usable != nil { session.updateSuggestions() }
            }
        }
    }

    /// Notes which field has focus and what kind it is. Returns the read as far as it can be believed: the text
    /// of a field that does not follow the typing is left out.
    private func noteField(_ info: FocusInfo?) -> FocusInfo? {
        // A failed read says nothing about where focus is; inside an excluded app's panel, stay out until a
        // read shows focus has left it.
        // Focus can move to another field with no click, key or app switch (a page or app can do it). What is
        // known about the old field, and every correction made in it, must not be applied to the new one.
        if let element = info?.element {
            if field == nil || !CFEqual(field!, element) { fieldSerial += 1 }
            if let known = field, !CFEqual(known, element) { session?.reset() }
            field = element
            trust.read(field: fieldSerial, text: info?.textBefore)
        }
        if info == nil && excludedOwner { return info }
        excludedOwner = info.map { settings.isExcluded($0.ownerBundleID) } ?? false
        handsOff = excludedOwner || (info.map { $0.isSecure || $0.isSearch } ?? false)
        singleLine = info?.isSingleLine ?? false
        session?.capitalizeFieldStart = !singleLine
        // Line breaks in a shortcut are typed only into a field known to take them.
        session?.multiline = info.map { !$0.isSingleLine } ?? false
        guard var believed = info, info?.element != nil, !trust.trusts(fieldSerial) else { return info }
        believed.textBefore = nil
        believed.selectedText = nil
        return believed
    }

    /// Runs once the key has been released to the app: compute suggestions, then locate the caret and
    /// check that the field really contains what we think was typed.
    private func afterKey() {
        guard let runLoop else { return }
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) { [self] in
            guard let session else { return }
            session.updateSuggestions()
            publish()
            publishHistory()
            verify(generation: generation, attempt: 0)
        }
    }

    private func verify(generation gen: UInt64, attempt: Int) {
        axQueue.asyncAfter(deadline: .now() + (attempt == 0 ? 0.012 : 0.045)) {
            guard gen == self.generation else { return }
            let info = self.reader.read()
            self.onKeyThread {
                guard gen == self.generation, let session = self.session else { return }
                let info = self.noteField(info)
                if self.handsOff {
                    session.seed(textBeforeCaret: nil)
                    self.hidePanel()
                    return
                }
                if let text = info?.textBefore {
                    let seen = text.replacingOccurrences(of: "\u{2019}", with: "'")
                    let expected = session.word.replacingOccurrences(of: "\u{2019}", with: "'")
                    let id = info?.element != nil ? self.fieldSerial : nil
                    if info?.selectionLength != 0 || !seen.hasSuffix(expected) {
                        if attempt == 0 {
                            self.verify(generation: gen, attempt: 1) // the app may just be slow to draw the key
                        } else {
                            // The same answer each time, whatever is typed: the keys go somewhere this field
                            // does not show (Google Docs). Once seen enough, its text is taken as unknown.
                            if let id, info?.selectionLength == 0 { self.trust.mismatch(field: id, text: seen, page: info?.webPage) }
                            Debug.log("mismatch: hands off (selection=\(info?.selectionLength ?? -1))")
                            session.seed(textBeforeCaret: nil)        // not what we expected: hands off
                            self.hidePanel()
                        }
                        return
                    }
                    if let id, !expected.isEmpty { self.trust.matched(field: id) }
                }
                // A revision of an earlier word is only allowed once the field is known to end with exactly
                // what we believe was typed.
                if let tail = session.pendingRetroTail {
                    let seen = info?.textBefore?.replacingOccurrences(of: "\u{2019}", with: "'")
                        .replacingOccurrences(of: "\u{00A0}", with: " ")
                    let matches = seen?.hasSuffix(tail.replacingOccurrences(of: "\u{2019}", with: "'")) ?? false
                    self.retroField = matches ? info?.element : nil
                    session.confirmRetro(matches: matches && self.retroField != nil)
                }
                let anchor = self.anchor(for: info)
                Debug.log("verify role=\(info?.role ?? "-") caret=\(info?.caret.map { "\($0)" } ?? "nil") frame=\(info?.frame.map { "\($0)" } ?? "nil") text=\(info?.textBefore != nil) items=\(session.suggestions.count)")
                if let anchor, !session.suggestions.isEmpty, self.wantsBar {
                    DispatchQueue.main.async { self.panel.move(to: anchor); self.setShown(self.panel.isVisible) }
                }
            }
        }
    }

    // MARK: - Panel

    private var isPanelShown: Bool {
        panelLock.lock(); defer { panelLock.unlock() }
        return panelShown
    }

    private func setShown(_ shown: Bool) {
        panelLock.lock(); panelShown = shown; panelLock.unlock()
    }

    /// The bar only appears while typing if the user chose that; otherwise only after the shortcut.
    private var wantsBar: Bool { settings.mode == .whileTyping || (settings.mode == .onDemand && requested) }

    private func publish() {
        if selectionItems != nil { return }
        let items = wantsBar ? (session?.suggestions ?? []) : []
        let tabHint = settings.tabAccepts && (!singleLine || requested)
        if items.isEmpty { setShown(false) }
        DispatchQueue.main.async {
            self.panel.show(items, tabHint: tabHint, anchor: nil)
            self.setShown(self.panel.isVisible)
        }
    }

    /// The most text the right-click service will correct at once (a few seconds of work).
    static let serviceLimit = 20_000

    /// Corrects every typo in a piece of text (the right-click service). Blocks the caller until done. Returns
    /// nil if the text is too long or the work takes too long, so the selection is left exactly as it was.
    ///
    /// The work runs on the key thread, where the engine lives, in small slices so that keys typed meanwhile
    /// are never held up.
    func fixTypos(in text: String) -> String? {
        guard runLoop != nil, !text.isEmpty, text.count <= Self.serviceLimit else { return nil }
        let job = ServiceJob(text: text)
        func step() {
            guard !job.isCancelled else { return }
            if job.session == nil {
                guard let engine = session?.engine else { return job.finish(nil) }
                let scratch = TypingSession(engine: engine)
                scratch.learningEnabled = false
                scratch.suggestionsEnabled = false
                scratch.seed(textBeforeCaret: "")
                job.session = scratch
            }
            if job.advance(by: 400) { job.finish(String(job.buffer.dropLast())) } else { onKeyThread(step) }
        }
        onKeyThread(step)
        return job.wait(seconds: 10)
    }

    private func hidePanel() {
        setShown(false)
        DispatchQueue.main.async { self.panel.hide() }
    }
}

/// Diagnostics for development. Not in the app people install: only a build made with
/// `scripts/build-app.sh --diagnostics` has it, and there it is switched on with
/// `defaults write app.sandalphon.Sandalphon debugLog -bool true`. Records geometry and state, never the text
/// being typed. Every other build removes a log an older version may have left.
#if !SANDALPHON_DIAGNOSTICS
enum Debug {
    static let enabled = false
    @inline(__always) static func log(_ message: @autoclosure () -> String) {}

    /// Versions up to 1.3 could be told to keep a log of where keys came from and where the caret was.
    static func retire() {
        UserDefaults.standard.removeObject(forKey: "debugLog")
        unlink(FileManager.default.temporaryDirectory.appendingPathComponent("sandalphon-debug.log").path)
    }
}
#else
enum Debug {
    static let enabled = UserDefaults.standard.bool(forKey: "debugLog")
    static func retire() {}
    private static let url = FileManager.default.temporaryDirectory.appendingPathComponent("sandalphon-debug.log")
    private static let queue = DispatchQueue(label: "sandalphon.debug")

    static func log(_ message: @autoclosure () -> String) {
        guard enabled else { return }
        let line = message() + "\n"
        queue.async {
            // Private to the user, and never through a link someone left in its place.
            let fd = open(url.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { return }
            _ = line.withCString { write(fd, $0, strlen($0)) }
            close(fd)
        }
    }
}
#endif

/// One run of the right-click service: its state lives on the key thread, its result is handed to the caller.
private final class ServiceJob {
    private let chars: [Character]
    private var index = 0
    var session: TypingSession?
    var buffer = ""

    private let lock = NSLock()
    private let done = DispatchSemaphore(value: 0)
    private var result: String?
    private var cancelled = false

    init(text: String) { chars = Array(text + " ") }

    var isCancelled: Bool { lock.withLock { cancelled } }

    /// Types up to `count` more characters. Returns true when all of them have been typed. Key thread only.
    func advance(by count: Int) -> Bool {
        guard let session else { return true }
        let end = min(index + count, chars.count)
        while index < end {
            session.type(chars[index], into: &buffer)
            index += 1
        }
        return index == chars.count
    }

    func finish(_ text: String?) {
        lock.withLock { result = text }
        done.signal()
    }

    /// The corrected text, or nil if it failed or took longer than `seconds`.
    func wait(seconds: Double) -> String? {
        let finished = done.wait(timeout: .now() + seconds) == .success
        return lock.withLock {
            if !finished { cancelled = true }
            return finished ? result : nil
        }
    }
}
