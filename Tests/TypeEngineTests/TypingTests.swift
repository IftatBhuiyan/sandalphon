import SentenceJudge
import XCTest
@testable import TypeEngine

final class TypingTests: XCTestCase {
    static let dataDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Data")
    static let shared = try! Engine(dataDirectory: dataDir)

    /// A fresh session with nothing learned, sharing the (expensive) lexicon.
    func session() -> TypingSession {
        TypingSession(engine: try! Engine(lexicon: Self.shared.lexicon, dataDirectory: Self.dataDir))
    }

    func testAFixRetypesOnlyTheLettersThatDiffer() {
        // In an app that draws slowly a whole word deleted and typed again is seen half done.
        let s = session()
        s.capitalizeSentences = false
        s.seed(textBeforeCaret: "")
        for ch in "recieve" { s.character(ch) }
        XCTAssertEqual(s.delimiter(" "), Edit(deleteCount: 4, insert: "eive", repostKey: true))
        // Undoing it puts back only what changed, too.
        XCTAssertEqual(s.backspace(), Edit(deleteCount: 5, insert: "ieve ", repostKey: false))
        // A fix to an earlier word: the letters it shares with what was there stay.
        var buffer = ""
        let r = session()
        r.capitalizeSentences = false
        r.seed(textBeforeCaret: "")
        var fixes: [TypingSession.RetroFix] = []
        for ch in "we got it form the store today " {
            if let tail = r.pendingRetroTail { r.confirmRetro(matches: buffer.hasSuffix(tail)) }
            if let fix = r.takeRetro() { fixes.append(fix) }
            r.type(ch, into: &buffer)
        }
        XCTAssertEqual(fixes.map(\.shared), [1])
        XCTAssertEqual(fixes.first?.insert, "from")
    }

    /// Spelling only, so those tests read as typed.
    func type(_ s: String) -> String {
        let session = session()
        session.capitalizeSentences = false
        return session.simulate(typing: s)
    }

    /// Everything on, as shipped.
    func full(_ s: String) -> String { session().simulate(typing: s) }

    func testChatReturnNeverReplaysSend() {
        let s = session()
        s.returnSubmits = true
        s.capitalizeSentences = false
        s.shortcuts = [";addr": "first\r\nsecond"]
        for ending: Character in ["\r", "\n"] {
            for draft in ["teh", ";addr", "yeah", "ok"] {
                s.seed(textBeforeCaret: "")
                for key in draft { s.character(key) }
                XCTAssertNil(s.delimiter(ending))
                XCTAssertTrue(s.needsSeed)
                XCTAssertTrue(s.word.isEmpty)
                XCTAssertNil(s.pendingRetroTail)
            }
        }
        XCTAssertEqual(s.simulate(typing: "teh notes, ;addr "), "the notes, first second ")
        s.returnSubmits = false
        XCTAssertEqual(s.simulate(typing: "teh\n"), "the\n")
    }

    func testFixesCommonTypos() {
        XCTAssertEqual(type("teh quick brown fox "), "the quick brown fox ")
        XCTAssertEqual(type("i dont knwo waht you mean "), "I don't know what you mean ")
        XCTAssertEqual(type("please recieve this, thankyou. "), "please receive this, thank you. ")
        XCTAssertEqual(type("definately tommorow "), "definitely tomorrow ")
        XCTAssertEqual(type("Teh end "), "The end ")
        XCTAssertEqual(type("see you on monday\n"), "see you on Monday\n")
        // Unfinished or unknown words must not be turned into something else entirely.
        for text in ["see you tomor ", "the wor is ", "ask priyanka about ", "my hovercraft is ", "lets go to zyvoria "] {
            XCTAssertEqual(type(text), text, text)
        }
    }

    func testEverydayWordsAreKnown() {
        // American and British spellings are both left as typed.
        for text in ["my favorite color ", "my favourite colour ", "at the theater ", "the neighbors were traveling "] {
            XCTAssertEqual(type(text), text, text)
        }
        // Interjections, single letters and possessives are not "corrected".
        for text in ["oh well ", "um maybe ", "plan b is ", "the dog's bowl ", "tick tock "] {
            XCTAssertEqual(type(text), text, text)
        }
        // Acronyms, places and names get their capitals; so does the surname after a title.
        XCTAssertEqual(type("the fbi asked nasa "), "the FBI asked NASA ")
        XCTAssertEqual(type("we met james in kyoto "), "we met James in Kyoto ")
        XCTAssertEqual(type("ask mr smith or ms brown or dr jones "), "ask Mr Smith or Ms Brown or Dr Jones ")
        XCTAssertEqual(type("the dr said so "), "the Dr said so ")
        // Misspellings from the imported list.
        XCTAssertEqual(type("it was a catapiller "), "it was a caterpillar ")
        // A dropped double letter in a long word.
        XCTAssertEqual(type("it is universaly known "), "it is universally known ")
    }

    func testCapitalsPunctuationAndGrammar() {
        XCTAssertEqual(full("hello there. how are you? fine thanks! good "), "Hello there. How are you? Fine thanks! Good ")
        XCTAssertEqual(full("i went to london on friday with john "), "I went to London on Friday with John ")
        XCTAssertEqual(full("you could of told me "), "You could have told me ")
        XCTAssertEqual(full("ok its a nice day and your welcome "), "Ok it's a nice day and you're welcome ")
        XCTAssertEqual(full("i ate a apple and an banana "), "I ate an apple and a banana ")
        XCTAssertEqual(full("go to the the shop "), "Go to the shop ")
        XCTAssertEqual(full("well , that is more then enough "), "Well, that is more than enough ")
        XCTAssertEqual(full("it works  then we go "), "It works. Then we go ")
        // Things that look like sentence ends but are not.
        XCTAssertEqual(full("See e.g. the docs, costs 3.5 dollars... maybe "), "See e.g. the docs, costs 3.5 dollars... maybe ")
        XCTAssertEqual(full("Ask Dr. smith or plan a or b "), "Ask Dr. smith or plan a or b ")
        XCTAssertEqual(full("Open foo.com now, mail a@b.co today "), "Open foo.com now, mail a@b.co today ")
        // Undo with backspace restores exactly what was typed.
        XCTAssertEqual(full("You could of \u{8}"), "You could of ")
        XCTAssertEqual(full("hello \u{8}"), "hello ")
    }

    func testGoesBackWhenLaterWordsShowAMistake() {
        // "form" is a real word, so it is left alone at first; "the store" then makes "from" obvious.
        XCTAssertEqual(full("I got it form the store yesterday "), "I got it from the store yesterday ")
        XCTAssertEqual(full("helo there my friend "), "Hello there my friend ")
        XCTAssertEqual(full("i think your going to love it "), "I think you're going to love it ")
        // A fix that was already right is not second-guessed into a different word.
        XCTAssertEqual(full("i think thier house is nice "), "I think their house is nice ")
        XCTAssertEqual(full("thier coming on friday "), "Their coming on Friday ")
        // Correct text is not touched.
        let fine = "Please fill in the form and send it back to me before the end of the week "
        XCTAssertEqual(full(fine), fine)
    }

    func testFixesConfusableWordsFromContext() {
        // Once the words after it are known, a wrong-but-real word from a confusable set is put right.
        // (It takes two words after it, and is applied as the next key is typed.)
        XCTAssertEqual(type("i dont want to loose you again now "), "I don't want to lose you again now ")
        XCTAssertEqual(type("put it over their by the door "), "put it over there by the door ")
        // Correct uses are left alone, including the ones that are commoner as the other word.
        for text in ["their house is over there ", "it was too late to call ", "you're welcome to come ",
                     "we want to go to bed now ", "the dog wagged its tail ", "were you there yesterday "] {
            XCTAssertEqual(type(text), text, text)
        }
    }

    func testTextShortcuts() {
        let s = session()
        s.capitalizeSentences = false
        s.shortcuts = [";addr": "1 Infinite Loop\nCupertino", "omw": "on my way", "Sig": "Best, Sam"]
        // Expands on a space or punctuation, and the key that ended it still arrives.
        XCTAssertEqual(s.simulate(typing: "send it to ;addr please "), "send it to 1 Infinite Loop\nCupertino please ")
        XCTAssertEqual(s.simulate(typing: "omw, see you "), "on my way, see you ")
        // Only the exact key, on its own: not inside a word, not a different case.
        XCTAssertEqual(s.simulate(typing: "xomw sig "), "xomw sig ")
        // Backspace straight after puts the key back as typed (as it does for a correction), it is not
        // expanded again, and it is not learned as a word.
        XCTAssertEqual(s.simulate(typing: "omw \u{8}"), "omw ")
        XCTAssertEqual(s.simulate(typing: "omw \u{8}now "), "omw now ")
        XCTAssertFalse(s.engine.user.keep.contains("omw"))
        // In a single-line field a newline in the text becomes a space, whichever kind it is.
        s.multiline = false
        XCTAssertEqual(s.simulate(typing: ";addr "), "1 Infinite Loop Cupertino ")
        s.shortcuts = [";x": "First\r\nSecond\rThird\u{2028}Fourth"]
        XCTAssertEqual(s.simulate(typing: ";x "), "First Second Third Fourth ")
        // A key that only matches because a correction changed the text before it must not fire.
        s.multiline = true
        s.shortcuts = ["dont,x": "replacement"]
        XCTAssertEqual(s.simulate(typing: "dont,x "), "don't,x ")
        // ...and that block ends when the caret moves somewhere else.
        s.shortcuts = ["omw": "on my way"]
        var buffer = ""
        for ch in "dont," { s.type(ch, into: &buffer) }
        s.reset()
        buffer = ""
        for ch in "omw " { s.type(ch, into: &buffer) }
        XCTAssertEqual(buffer, "on my way ")
    }

    /// Applies a change to an earlier part of `buffer`, as the app does with arrow keys.
    private func apply(_ fix: TypingSession.RetroFix, to buffer: inout String) {
        var chars = Array(buffer)
        let end = chars.count - fix.back
        chars.replaceSubrange((end - fix.deleteCount)..<end, with: Array(fix.insert))
        buffer = String(chars)
    }

    func testUndoFromAnywhere() {
        let s = session()
        s.capitalizeSentences = false
        var text = s.simulate(typing: "teh cat sat on teh mat and then ")
        XCTAssertEqual(text, "the cat sat on the mat and then ")
        XCTAssertEqual(s.history.map(\.original), ["teh", "teh"])
        // The most recent correction goes back, even though more was typed after it.
        guard let fix = s.revert() else { return XCTFail("nothing to revert") }
        apply(fix, to: &text)
        XCTAssertEqual(text, "the cat sat on teh mat and then ")
        XCTAssertTrue(s.engine.isHeld("teh"))   // once: left alone for now (UserRepairTests has the sequences)
        // An older one, by id; the history shrinks as entries are used.
        guard let first = s.history.first, let fix2 = s.revert(first.id) else { return XCTFail("no older entry") }
        apply(fix2, to: &text)
        XCTAssertEqual(text, "teh cat sat on teh mat and then ")
        XCTAssertTrue(s.history.isEmpty)
        XCTAssertNil(s.revert())
    }

    func testUndoIsNotOfferedInPlaceForWordsThatAreGone() {
        // "teh" becomes "the", then "the the" becomes "the": the first correction's word no longer exists.
        let s = session()
        s.capitalizeSentences = false
        var text = s.simulate(typing: "teh the dog ")
        XCTAssertEqual(text, "the dog ")
        for entry in s.history where entry.original == "teh" {
            XCTAssertFalse(s.canRevertInPlace(entry.id))
            XCTAssertNil(s.revert(entry.id))
        }
        // A correction after a look-back fix keeps its own undo ("they're" -> "there" must not cost "rihgt" its).
        let t = session()
        t.capitalizeSentences = false
        _ = t.simulate(typing: "put it over their rihgt now and then ")
        if let entry = t.history.first(where: { $0.original == "rihgt" }) { XCTAssertTrue(t.canRevertInPlace(entry.id)) }
        // The later one still goes back cleanly.
        if let fix = s.revert() { apply(fix, to: &text) }
        XCTAssertEqual(text, "the the dog ")
    }

    func testUndoHistoryLimitsAndCaretMoves() {
        let s = session()
        s.capitalizeSentences = false
        _ = s.simulate(typing: String(repeating: "teh ", count: 14))
        XCTAssertEqual(s.history.count, TypingSession.historyLimit)
        // Sentence-start capitals are not listed.
        let t = session()
        _ = t.simulate(typing: "hello there. how are you ")
        XCTAssertTrue(t.history.isEmpty)
        // Once the caret moves, entries can no longer be changed in place, only remembered.
        let u = session()
        u.capitalizeSentences = false
        _ = u.simulate(typing: "teh end ")
        u.reset()
        XCTAssertEqual(u.history.first?.inPlace, false)
        XCTAssertNil(u.revert(u.history.first?.id))
        XCTAssertTrue(u.engine.isHeld("teh"))
        // A correction more than `revertReach` characters back is not changed in place, only remembered.
        let v = session()
        v.capitalizeSentences = false
        _ = v.simulate(typing: "teh " + String(repeating: "and so on ", count: 20))
        XCTAssertNil(v.latestRevertible)
        XCTAssertNil(v.revert(v.history.first?.id))
        XCTAssertTrue(v.engine.isHeld("teh"))
    }

    func testFixesLongWordsWithSeveralSlips() {
        // Typed fast without looking: two or three slips in one long word.
        XCTAssertEqual(type("the unibveraiyt is closed "), "the university is closed ")
        XCTAssertEqual(type("new tehnolpogy from the gvpoernment "), "new technology from the government ")
        XCTAssertEqual(type("our develoopmenyrt team "), "our development team ")
        // A rare but real long word is not a slip, however close it is to a common one.
        for text in ["study of abiogenesis today ", "the ethnology department ", "a stemware cabinet "] {
            XCTAssertEqual(type(text), text, text)
        }
    }

    func testLookBackRewritesTheTailOnlyWhenSafe() {
        typealias Fix = TypingSession.RetroFix
        XCTAssertTrue(Fix(back: 4, deleteCount: 4, insert: "from", tail: " the").canRewriteTail)
        XCTAssertTrue(Fix(back: 11, deleteCount: 4, insert: "from", tail: " the store.").canRewriteTail)
        // Typing these again could do something: a line break, a picker, a double-space full stop.
        XCTAssertFalse(Fix(back: 5, deleteCount: 4, insert: "from", tail: " the\n").canRewriteTail)
        XCTAssertFalse(Fix(back: 6, deleteCount: 4, insert: "from", tail: " @sam ").canRewriteTail)
        XCTAssertFalse(Fix(back: 6, deleteCount: 4, insert: "from", tail: " the  ").canRewriteTail)
        // The app may have turned this apostrophe into a curly one; typing it again would undo that.
        XCTAssertFalse(Fix(back: 6, deleteCount: 3, insert: "the", tail: " dog's").canRewriteTail)
        // Too far back, or the text behind the caret is not fully known.
        XCTAssertFalse(Fix(back: 60, deleteCount: 4, insert: "from", tail: String(repeating: "a", count: 60)).canRewriteTail)
        XCTAssertFalse(Fix(back: 9, deleteCount: 4, insert: "from", tail: " the").canRewriteTail)
        // End to end, the rewritten text is exactly what the caret-stepping way produced.
        XCTAssertEqual(type("we got it form the store today "), "we got it from the store today ")
    }

    func testFixesTinySlipsOnlyWithContext() {
        // The word before decides: "te" after "in" can only be "the".
        XCTAssertEqual(type("put it in te box and close it "), "put it in the box and close it ")
        XCTAssertEqual(type("how are yu doing today "), "how are you doing today ")
        XCTAssertEqual(type("it ws a long day "), "it was a long day ")
        // The start of a sentence is not a word before it, and a known two-letter word is not a slip.
        XCTAssertEqual(type("qt is a toolkit "), "qt is a toolkit ")
        XCTAssertEqual(full("it's ai code for you "), "It's AI code for you ")
        // Abbreviations and short tokens are words in their own right.
        for text in ["save it in tmp for now ", "ofc we can ", "the roi was fine ", "run it with sudo "] {
            XCTAssertEqual(type(text).lowercased(), text, text)
        }
    }

    func testPhraseFixesRespectKeptWordsAndCapitals() {
        XCTAssertEqual(type("i think your going to love it "), "I think you're going to love it ")
        XCTAssertEqual(type("an A A rated battery "), "an A A rated battery ")
        // Typed in capitals on purpose.
        XCTAssertEqual(type("YOUR GOING HOME "), "YOUR GOING HOME ")
        // A word the user said to leave alone is left alone inside a phrase too.
        let s = session()
        s.capitalizeSentences = false
        s.engine.keep(word: "your")
        XCTAssertEqual(s.simulate(typing: "about your going to prison "), "about your going to prison ")
    }

    func testAccidentalDoubleSpaceIsNotAFullStop() {
        // After a word that hardly ever ends a sentence, a second space is a slip and is dropped.
        XCTAssertEqual(full("i want to  keep improving the  model "), "I want to keep improving the model ")
        // Dropping it changes nothing else: a repeat is still caught, a stray space before a comma still goes,
        // and Backspace still undoes the correction made at the first space.
        XCTAssertEqual(type("i want to  to keep going "), "I want to keep going ")
        XCTAssertEqual(type("the shop i went to  , then home "), "the shop I went to, then home ")
        XCTAssertEqual(type("in hte  \u{8}"), "in hte ")
        // After a word that can end one, two spaces still make a full stop.
        XCTAssertEqual(full("i am here  come and see "), "I am here. Come and see ")
    }

    func testKeyInsideAWord() {
        // A key beside a letter, or one hit on the way to the next, inside a word.
        XCTAssertEqual(type("can you check p;ease "), "can you check please ")
        XCTAssertEqual(type("it was probab;y fine "), "it was probably fine ")
        XCTAssertEqual(type("send the email.s today "), "send the emails today ")
        XCTAssertEqual(type("call me befor.e noon "), "call me before noon ")
        // Things written that way on purpose stay.
        XCTAssertEqual(type("see the notes e.g. here "), "see the notes e.g. here ")
        XCTAssertEqual(type("open mysite.com and docs.io now "), "open mysite.com and docs.io now ")
        XCTAssertEqual(type("edit main.swift and index.html "), "edit main.swift and index.html ")
        XCTAssertEqual(type("we met at 10 a.m. there "), "we met at 10 a.m. there ")
        XCTAssertEqual(type("ask some.one or every.body "), "ask some.one or every.body ")
        XCTAssertEqual(type("it ended.then we left "), "it ended.then we left ")
        XCTAssertEqual(type("in the U.S. and St.Louis "), "in the U.S. and St.Louis ")
        XCTAssertEqual(type("use react.js or vue.js "), "use react.js or vue.js ")
        XCTAssertEqual(type("read merge.d and main.c first "), "read merge.d and main.c first ")
        // After a fix of two words, only the last of them is mended: nothing before it is deleted.
        XCTAssertEqual(type("i ate a apple;s core "), "I ate an apple's core ")
    }

    func testSemicolonForApostrophe() {
        XCTAssertEqual(type("i;m sure they don;t know it;s here "), "I'm sure they don't know it's here ")
        XCTAssertEqual(type("we couldn;t and i;ll wait "), "we couldn't and I'll wait ")
        // The comma is hit for the apostrophe too, and a known word takes its "s" either way.
        XCTAssertEqual(type("i,m sure they don,t know it,s here "), "I'm sure they don't know it's here ")
        XCTAssertEqual(type("that is amy;s desk and the dog,s bowl "), "that is amy's desk and the dog's bowl ")
        // A real comma is left alone, with or without a space after it.
        XCTAssertEqual(type("yes,i know, we will "), "yes,i know, we will ")
        XCTAssertEqual(type("apples,pears and plums "), "apples,pears and plums ")
        XCTAssertEqual(type("red,s,blue and can,t,then "), "red,s,blue and can,t,then ")
        // A real semicolon is left alone, with or without a space after it.
        XCTAssertEqual(type("we tried; it failed "), "we tried; it failed ")
        XCTAssertEqual(type("do it; then rest "), "do it; then rest ")
        XCTAssertEqual(type("stop it;then go "), "stop it;then go ")
        XCTAssertEqual(type("so did i; then we left "), "so did I; then we left ")
        XCTAssertEqual(full("do it;  then rest "), "Do it;  then rest ") // as before this change
        // Undone once, it is left alone from then on.
        let s = session()
        s.capitalizeSentences = false
        XCTAssertEqual(s.simulate(typing: "i;m \u{8}"), "I;m ")
        XCTAssertEqual(s.simulate(typing: "i;m here "), "I;m here ")
        // Inside quotes too.
        XCTAssertEqual(type("she said \"don;t\" twice "), "she said \"don't\" twice ")
        // Undoing the correction before the semicolon cancels the join: nothing is deleted by mistake.
        let u = session()
        u.capitalizeSentences = false
        XCTAssertEqual(u.simulate(typing: "we shoud;\u{8}ve "), "we shoud;ve ")
        // Only the whole word is learned, not the stem as a word of its own.
        let l = session()
        l.capitalizeSentences = false
        _ = l.simulate(typing: "we couldn;t go ")
        XCTAssertEqual(l.engine.user.count("couldn"), 0)
        XCTAssertEqual(l.engine.user.count("couldn't"), 1)
        XCTAssertEqual(type("they said l;chaim again "), "they said l'chaim again ")
        // A shortcut that happens to be a stem still expands at the semicolon.
        let t = session()
        t.capitalizeSentences = false
        t.shortcuts = ["don": "expanded"]
        XCTAssertEqual(t.simulate(typing: "don; later "), "expanded; later ")
    }

    /// `n` Backspaces.
    func del(_ n: Int) -> String { String(repeating: "\u{8}", count: n) }

    /// Types `keys` into `buffer` the way the app feeds them: a Backspace that leaves the session unsure of the
    /// field is followed, as in the controller's Delete handler, by a reset and then a read of the field.
    func feed(_ s: TypingSession, _ keys: String, into buffer: inout String) {
        for ch in keys {
            s.type(ch, into: &buffer)
            if ch == "\u{8}", s.needsSeed {
                s.reset()
                s.seed(textBeforeCaret: buffer)
            }
        }
    }

    func testLearnsTheUsersOwnCorrections() {
        let s = session()
        s.capitalizeSentences = false
        // "kalendr" is too far gone to be corrected for anyone...
        XCTAssertNil(s.engine.autocorrection(for: "kalendr", context: ["check", "the"]))
        // ...but this person goes back over the space into it and repairs it by hand, twice.
        for _ in 0..<2 {
            XCTAssertEqual(s.simulate(typing: "check the kalendr " + del(8) + "calendar "), "check the calendar ")
        }
        // From then on it is done for them.
        XCTAssertEqual(s.simulate(typing: "check the kalendr today "), "check the calendar today ")
        XCTAssertEqual(s.engine.user.persisted().fixes, ["kalendr": ["the calendar": 2]])
        // What is saved reads back the same, and still applies.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sandalphon-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try? JSONEncoder().encode(s.engine.user.persisted()).write(to: url)
        let saved = UserModel.load(from: url)
        XCTAssertEqual(saved.fixes, ["kalendr": ["the calendar": 2]])
        XCTAssertEqual(saved.personalFix("kalendr", after: "the"), "calendar")
        // Undoing it once does not unteach it (that may be a slip of the hand): the word is left alone for now,
        // and repairing it by hand again takes the undo back.
        XCTAssertEqual(s.simulate(typing: "the kalendr \u{8}"), "the kalendr ")
        s.reset()
        XCTAssertTrue(s.engine.isHeld("kalendr"))
        XCTAssertEqual(s.simulate(typing: "check the kalendr today "), "check the kalendr today ")
        _ = s.simulate(typing: "the kalendr " + del(8) + "calendar ")
        XCTAssertEqual(s.simulate(typing: "check the kalendr today "), "check the calendar today ")
        // At the start of a sentence, where the repaired word also gets its capital; and a name keeps its own.
        let c = session()
        // (The first Backspace undoes the capital, the second deletes the space, the rest the letters.)
        for _ in 0..<2 { _ = c.simulate(typing: "mondyae " + del(9) + "monday ") }
        XCTAssertEqual(c.simulate(typing: "mondyae then "), "Monday then ")
        // A capitalised word in the middle of a sentence is a name, whatever was learned.
        for _ in 0..<2 { _ = c.simulate(typing: "the kalendr " + del(8) + "calendar ") }
        // (Going back into a word takes back its use, so the mistake never becomes one of the user's own words.)
        XCTAssertEqual(c.engine.user.count("kalendr"), 0)
        XCTAssertEqual(c.simulate(typing: "ask Kalendr about it "), "Ask Kalendr about it ")
        // Rewriting one word as an unrelated one teaches nothing.
        let t = session()
        t.capitalizeSentences = false
        for _ in 0..<3 { _ = t.simulate(typing: "we went zzqx " + del(5) + "home ") }
        XCTAssertTrue(t.engine.user.fixes.isEmpty)
    }

    func testAWordAlreadyInTheFieldIsNotLearned() {
        // A space typed after a word someone else wrote is not this person using the word.
        let s = session()
        s.capitalizeSentences = false
        for _ in 0..<2 { _ = s.simulate(typing: "the ") }
        for _ in 0..<2 {
            var buffer = "the merovelle"
            s.seed(textBeforeCaret: buffer)
            s.type(" ", into: &buffer)
        }
        let saved = String(data: try! JSONEncoder().encode(s.engine.user.persisted()), encoding: .utf8)!
        XCTAssertFalse(saved.contains("merovelle"), saved)
        // Finishing a word that was begun there is typing it.
        for _ in 0..<2 {
            var buffer = "the merovel"
            s.seed(textBeforeCaret: buffer)
            for ch in "le " { s.type(ch, into: &buffer) }
        }
        XCTAssertEqual(s.engine.user.count("merovelle"), 2)
    }

    func testUndoTakesBackWhatItPutThere() {
        // A word read from the field, given its capital, and the capital undone: still not this person's word.
        let s = session()
        var buffer = "merovelle"
        s.seed(textBeforeCaret: buffer)
        s.type(" ", into: &buffer)
        XCTAssertEqual(buffer, "Merovelle ")
        s.type("\u{8}", into: &buffer)
        XCTAssertEqual(buffer, "merovelle ")
        XCTAssertEqual(s.engine.user.count("merovelle"), 0)
        // A correction undone with Delete leaves no use of the word it had put there.
        let t = session()
        t.capitalizeSentences = false
        XCTAssertEqual(t.simulate(typing: "it was recieve \u{8}"), "it was recieve ")
        XCTAssertEqual(t.engine.user.count("receive"), 0)
        XCTAssertEqual(t.engine.user.count("recieve"), 1)
        // A semicolon fix on a stem that was already in the field, undone: an earlier use of the stem stays.
        let d = session()
        _ = d.simulate(typing: "I met don today ")
        var field = "you don"
        d.seed(textBeforeCaret: field)
        for ch in ";t \u{8}" { d.type(ch, into: &field) }
        XCTAssertEqual(field, "you don;t ")
        XCTAssertEqual(d.engine.user.count("don"), 1)
        XCTAssertEqual(d.engine.user.count("don't"), 0)
    }

    func testWhatHoldsARepairBackSurvivesARelaunch() {
        func reopened(_ s: TypingSession) -> TypingSession {
            let data = try! JSONEncoder().encode(s.engine.user.persisted())
            let user = try! JSONDecoder().decode(UserModel.self, from: data)
            let r = TypingSession(engine: try! Engine(lexicon: Self.shared.lexicon, dataDirectory: Self.dataDir, user: user))
            r.capitalizeSentences = false
            return r
        }
        // A learned repair, then the mistyped form left standing once somewhere else: it is a word of theirs.
        let s = session()
        s.capitalizeSentences = false
        for _ in 0..<2 { _ = s.simulate(typing: "we rsync " + del(6) + "sync ") }
        XCTAssertEqual(s.simulate(typing: "we rsync photos "), "we sync photos ")
        XCTAssertEqual(s.simulate(typing: "they rsync photos "), "they rsync photos ")
        XCTAssertEqual(s.simulate(typing: "we rsync photos "), "we rsync photos ")
        XCTAssertEqual(reopened(s).simulate(typing: "we rsync photos "), "we rsync photos ")
        // A slip repaired three different ways has no clear answer, before or after.
        let c = session()
        c.capitalizeSentences = false
        for word in ["send", "sand", "sound", "sound"] { _ = c.simulate(typing: "the sunnd " + del(6) + word + " ") }
        let before = c.simulate(typing: "the sunnd is ")
        XCTAssertEqual(reopened(c).simulate(typing: "the sunnd is "), before)
        XCTAssertEqual(c.engine.user.persisted().fixes["sunnd"], ["the sound": 2, "the ": 2])
        // The word before a repair, typed only once, is not saved with it.
        let o = session()
        o.capitalizeSentences = false
        _ = o.simulate(typing: "check the kalendr " + del(8) + "calendar " + del(9) + "kalendr " + del(8) + "calendar ")
        XCTAssertEqual(o.engine.user.count("the"), 1)
        XCTAssertTrue(o.engine.user.persisted().fixes.isEmpty)
    }

    func testOnlyFinishedWordsTypedHereAreLearned() {
        // Text that was already in the field was not typed by this person just now: editing it teaches nothing.
        let s = session()
        s.capitalizeSentences = false
        for _ in 0..<2 {
            var buffer = "the kalendr"
            s.seed(textBeforeCaret: buffer)
            feed(s, del(7) + "calendar ", into: &buffer)
            XCTAssertEqual(buffer, "the calendar ")
        }
        XCTAssertTrue(s.engine.user.fixes.isEmpty)
        // A word still being typed is not finished: Backspace inside it is just typing, not a repair.
        let w = session()
        w.capitalizeSentences = false
        for _ in 0..<2 { _ = w.simulate(typing: "the kalendr" + del(7) + "calendar is full ") }
        for _ in 0..<2 { _ = w.simulate(typing: "the impr\u{8}ort is ") }
        for _ in 0..<2 { _ = w.simulate(typing: "the imrt\u{8}\u{8}port is ") }
        XCTAssertTrue(w.engine.user.fixes.isEmpty)
        // Deleting a word and starting something else with punctuation is not a repair of it, before the
        // word or after an opening bracket.
        let t = session()
        t.capitalizeSentences = false
        for _ in 0..<2 { _ = t.simulate(typing: "the kalendr " + del(8) + ", calendar ") }
        for _ in 0..<2 { _ = t.simulate(typing: "the kalendr " + del(8) + "(calendar ") }
        XCTAssertTrue(t.engine.user.fixes.isEmpty)
    }

    func testARepairEndsWhenTheCaretMovesOrTheDeletionGoesFurther() {
        // The caret moves somewhere else halfway through: the app resets the session, then reads the field there.
        let m = session()
        m.capitalizeSentences = false
        for _ in 0..<2 {
            var buffer = ""
            m.seed(textBeforeCaret: buffer)
            feed(m, "the kalendr " + del(2), into: &buffer)
            m.reset()
            buffer = "notes from the "
            m.seed(textBeforeCaret: buffer)
            feed(m, "calendar ", into: &buffer)
            XCTAssertEqual(buffer, "notes from the calendar ")
        }
        XCTAssertTrue(m.engine.user.fixes.isEmpty)
        // Deleting past the start of the reopened word ends the repair, also at the very start of the field,
        // where the session has to read the field again.
        let o = session()
        o.capitalizeSentences = false
        for _ in 0..<2 {
            var buffer = ""
            o.seed(textBeforeCaret: buffer)
            feed(o, "kalendr " + del(9) + "calendar ", into: &buffer)
            XCTAssertEqual(buffer, "calendar ")
        }
        XCTAssertTrue(o.engine.user.fixes.isEmpty)
        // A typo deleted along with the space before it, after text that was already there: what Space then
        // finishes is that text, not a repair.
        let r = session()
        r.capitalizeSentences = false
        for _ in 0..<2 {
            var buffer = "the calendar "
            r.seed(textBeforeCaret: buffer)
            feed(r, "kalendr " + del(9) + " ", into: &buffer)
            XCTAssertEqual(buffer, "the calendar ")
        }
        XCTAssertTrue(r.engine.user.fixes.isEmpty)
        // The same when the word before was typed here too.
        let q = session()
        q.capitalizeSentences = false
        for _ in 0..<2 { XCTAssertEqual(q.simulate(typing: "the calendar kalendr " + del(9) + " "), "the calendar ") }
        XCTAssertTrue(q.engine.user.fixes.isEmpty)
    }

    func testRepairsKeepNothingTypedOnlyOnce() throws {
        // "merovelle" is typed once, then is already in the field when the repairs are made after it.
        let s = session()
        s.capitalizeSentences = false
        XCTAssertEqual(s.simulate(typing: "merovelle "), "merovelle ")
        for _ in 0..<2 {
            var buffer = "merovelle "
            s.seed(textBeforeCaret: buffer)
            feed(s, "kalendr " + del(8) + "calendar ", into: &buffer)
            XCTAssertEqual(buffer, "merovelle calendar ")
        }
        let saved = String(decoding: try JSONEncoder().encode(s.engine.user.persisted()), as: UTF8.self)
        XCTAssertFalse(saved.contains("merovelle"), saved)
        XCTAssertTrue(s.engine.user.fixes.isEmpty)
        // A word typed here that is not in the dictionary (a name, say) is not kept as the place of a repair.
        let t = session()
        t.capitalizeSentences = false
        for _ in 0..<2 { _ = t.simulate(typing: "merovelle kalendr " + del(8) + "calendar ") }
        XCTAssertTrue(t.engine.user.fixes.isEmpty)
    }

    func testALearnedFixStopsOnceTheTypedWordIsLeftStanding() {
        let s = session()
        s.capitalizeSentences = false
        for _ in 0..<2 { _ = s.simulate(typing: "we rsync " + del(6) + "sync ") }
        XCTAssertEqual(s.simulate(typing: "we rsync photos "), "we sync photos ")
        // Typed and left once where the fix does not apply, it is one of the user's own words.
        XCTAssertEqual(s.simulate(typing: "they rsync photos "), "they rsync photos ")
        XCTAssertEqual(s.simulate(typing: "we rsync photos "), "we rsync photos ")
    }

    func testAShortcutKeyAlreadyInTheFieldIsNotSetOff() {
        // A web page can put the key in a field itself. A space after it must not hand the page the text saved
        // under that key: every character of the key has to come from keys pressed here.
        let s = session()
        s.capitalizeSentences = false
        s.shortcuts = [";addr": "1 Infinite Loop", "omw": "on my way"]
        s.seed(textBeforeCaret: "ship to ;addr")
        XCTAssertNil(s.delimiter(" "))
        // Half put there, half typed: still not theirs.
        s.seed(textBeforeCaret: "ship to ;ad")
        var buffer = "ship to ;ad"
        for ch in "dr " { s.type(ch, into: &buffer) }
        XCTAssertEqual(buffer, "ship to ;addr ")
        // Typed here in full, with the field read in between (as happens after every key): expands.
        s.seed(textBeforeCaret: "")
        buffer = ""
        for ch in "om" { s.type(ch, into: &buffer) }
        s.seed(textBeforeCaret: buffer)
        for ch in "w " { s.type(ch, into: &buffer) }
        XCTAssertEqual(buffer, "on my way ")
        // Letters typed after a key that was there and deleted again leave it as it was: not typed.
        s.seed(textBeforeCaret: "omw")
        buffer = "omw"
        for ch in "ab\u{8}\u{8} " { s.type(ch, into: &buffer) }
        XCTAssertEqual(buffer, "omw ")
        // A word reopened with Backspace gets back only what was typed of it: a quote the field supplied
        // before it does not become part of a typed key.
        s.shortcuts = ["\"omw": "QUOTED"]
        s.seed(textBeforeCaret: "\"")
        buffer = "\""
        for ch in "omw \u{8} " { s.type(ch, into: &buffer) }
        XCTAssertEqual(buffer, "\"omw ")
    }

    func testForgetEverythingEmptiesTheListOfRecentCorrections() {
        let s = session()
        _ = s.simulate(typing: "teh end ")
        XCTAssertFalse(s.history.isEmpty)
        let version = s.historyVersion
        s.forgetEverything()
        XCTAssertTrue(s.history.isEmpty)
        XCTAssertNotEqual(s.historyVersion, version)
    }

    func testReopenedWordKeepsItsShortcutState() {
        let s = session()
        s.capitalizeSentences = false
        s.shortcuts = ["dar": "EXPANSION"]
        // Going back into "calendar" and retyping its end is not typing the key "dar" on its own...
        XCTAssertEqual(s.simulate(typing: "my calendar " + del(4) + "dar "), "my calendar ")
        // ...but deleting the whole word and typing the key is.
        XCTAssertEqual(s.simulate(typing: "my calendar " + del(9) + "dar "), "my EXPANSION ")
        // Unless something typed before the word, here a quote that was already in the field, is still there.
        var buffer = "\""
        s.seed(textBeforeCaret: buffer)
        feed(s, "calendar " + del(9) + "dar ", into: &buffer)
        XCTAssertEqual(buffer, "\"dar ")
    }

    func testOwnRepairsLeaveNamesAndOtherContextsAlone() {
        let s = session()
        for _ in 0..<2 {
            _ = s.simulate(typing: "Aarav " + del(6) + "Aram ")
            _ = s.simulate(typing: "we rsync " + del(6) + "sync ")
        }
        XCTAssertEqual(s.engine.user.fixes["aarav"]?["<s> aram"], 2)
        XCTAssertEqual(s.engine.user.fixes["rsync"]?["we sync"], 2)
        // A name typed with its capital, and a word after something other than what it was repaired after.
        XCTAssertEqual(s.simulate(typing: "Aarav will use rsync today "), "Aarav will use rsync today ")
        // Where it was learned, the repair is still made.
        let t = session()
        for _ in 0..<2 { _ = t.simulate(typing: "we rsync " + del(6) + "sync ") }
        XCTAssertEqual(t.simulate(typing: "we rsync daily "), "We sync daily ")
        // Repairs of the same word after another word do not cancel those learned after the first.
        let u = session()
        u.capitalizeSentences = false
        for _ in 0..<2 { _ = u.simulate(typing: "the kalendr " + del(8) + "calendar ") }
        for _ in 0..<2 { _ = u.simulate(typing: "my kalendr " + del(8) + "calendar ") }
        XCTAssertEqual(u.simulate(typing: "the kalendr "), "the calendar ")
        XCTAssertEqual(u.simulate(typing: "my kalendr "), "my calendar ")
    }

    func testUndoingALearnedFixTwiceStopsItForGood() {
        // Undone with Backspace when it was combined with a grammar fix: once may be a slip of the hand...
        let s = session()
        var now: TimeInterval = 0
        s.engine.clock = { now }
        s.capitalizeSentences = false
        s.grammarEnabled = false
        for _ in 0..<2 { _ = s.simulate(typing: "an kalendr " + del(8) + "calendar ") }
        s.grammarEnabled = true
        XCTAssertEqual(s.simulate(typing: "an kalendr "), "a calendar ")
        XCTAssertEqual(s.simulate(typing: "an kalendr \u{8}"), "an kalendr ")
        s.reset()
        XCTAssertNotNil(s.engine.user.fixes["kalendr"])
        XCTAssertEqual(s.simulate(typing: "an kalendr "), "an kalendr ", "not made again straight away")
        // ...a second time, on another occasion, is their answer.
        now += Engine.holdTime + 1
        XCTAssertEqual(s.simulate(typing: "an kalendr "), "a calendar ")
        XCTAssertEqual(s.simulate(typing: "an kalendr \u{8}"), "an kalendr ")
        s.reset()
        XCTAssertNil(s.engine.user.fixes["kalendr"])
        XCTAssertTrue(s.engine.user.keep.contains("kalendr"))
        s.grammarEnabled = false
        for _ in 0..<2 { _ = s.simulate(typing: "an kalendr " + del(8) + "calendar ") }
        XCTAssertNil(s.engine.user.fixes["kalendr"], "and it is not taught again")
        // The same from the list of recent corrections.
        let r = session()
        r.engine.clock = { now }
        r.capitalizeSentences = false
        for _ in 0..<2 { _ = r.simulate(typing: "the kalendr " + del(8) + "calendar ") }
        XCTAssertEqual(r.simulate(typing: "the kalendr "), "the calendar ")
        guard let id = r.history.last?.id else { return XCTFail("no correction listed") }
        _ = r.revert(id)
        XCTAssertNotNil(r.engine.user.fixes["kalendr"])
        now += Engine.holdTime + 1
        XCTAssertEqual(r.simulate(typing: "the kalendr "), "the calendar ")
        guard let again = r.history.last?.id else { return XCTFail("no correction listed") }
        _ = r.revert(again)
        XCTAssertNil(r.engine.user.fixes["kalendr"])
        XCTAssertEqual(r.simulate(typing: "the kalendr "), "the kalendr ")
    }

    func testALearnedFixIsOnlyMadeWhereItCanBeUndone() {
        let s = session()
        s.capitalizeSentences = false
        for _ in 0..<2 { _ = s.simulate(typing: "the kalendr " + del(8) + "calendar ") }
        // Not on Return, which may send the text, whether the word was typed here in full or only in part.
        XCTAssertEqual(s.simulate(typing: "the kalendr\n"), "the kalendr\n")
        var buffer = "the kalend"
        s.seed(textBeforeCaret: buffer)
        feed(s, "r\n", into: &buffer)
        XCTAssertEqual(buffer, "the kalendr\n")
        // That was not the user keeping the word: before punctuation, where Backspace undoes it, it is still made.
        XCTAssertEqual(s.engine.user.count("kalendr"), 0)
        XCTAssertEqual(s.simulate(typing: "the kalendr, "), "the calendar, ")
    }

    func testCountsFollowWhatStandsAfterAnUndo() {
        let s = session()
        s.capitalizeSentences = false
        let u = s.engine.user
        for _ in 0..<2 { _ = s.simulate(typing: "the kalendr " + del(8) + "calendar ") }
        XCTAssertEqual(u.count("calendar"), 2)
        var buffer = ""
        s.seed(textBeforeCaret: buffer)
        feed(s, "the kalendr ", into: &buffer)
        XCTAssertEqual(buffer, "the calendar ")
        // Changed back from the list: what stands is "kalendr", and that is what is counted.
        guard let id = s.history.last?.id, let back = s.revert(id) else { return XCTFail("not changed back") }
        buffer = String(buffer.dropLast(back.back + back.deleteCount)) + back.insert + back.tail
        XCTAssertEqual(buffer, "the kalendr ")
        XCTAssertEqual(u.count("calendar"), 2)
        XCTAssertEqual(u.count("kalendr"), 1)
        XCTAssertEqual(u.bigramCount("the", "kalendr"), 1)
        // Going back into it takes back that same use.
        feed(s, "\u{8}", into: &buffer)
        XCTAssertEqual(u.count("kalendr"), 0)
        XCTAssertEqual(u.bigramCount("the", "kalendr"), 0)
        XCTAssertEqual(u.bigramCount("the", "calendar"), 2)
    }

    func testRepairAtSentenceStartTakesBackTheTypo() {
        let c = session()
        // (The first Backspace undoes the capital, the second deletes the space, the rest the letters.)
        for _ in 0..<2 { _ = c.simulate(typing: "mondyae " + del(9) + "monday ") }
        XCTAssertEqual(c.engine.user.count("mondyae"), 0)
        XCTAssertEqual(c.engine.user.bigramCount(Lexicon.startToken, "mondyae"), 0)
        XCTAssertEqual(c.simulate(typing: "mondyae then "), "Monday then ")
    }

    func testReopenedFirstWordKeepsTheFieldStartSetting() {
        let s = session()
        s.capitalizeFieldStart = false
        XCTAssertEqual(s.simulate(typing: "hello \u{8} "), "hello ")
    }

    func testOldLearnedFilesStillLoad() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sandalphon-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"{"words":{"omw":3},"bigrams":{},"trigrams":{},"keep":["teh"],"casing":{},"total":3}"#.utf8).write(to: url)
        let m = UserModel.load(from: url)
        XCTAssertEqual(m.count("omw"), 3)
        XCTAssertTrue(m.keep.contains("teh"))
        XCTAssertTrue(m.fixes.isEmpty)
    }

    func testLeavesGoodTextAlone() {
        let text = "The quick brown fox jumps over the lazy dog. I think we should meet at noon, it's fine. "
        XCTAssertEqual(type(text), text)
        XCTAssertEqual(type("I feel ill today "), "I feel ill today ")
    }

    func testLeavesNonProseAlone() {
        for text in ["open foo.cmo now ", "mail jsmth@gmail.com ", "use fooBar and HTTPS ",
                     "path /usr/lcoal/bin ", "version v2beta ", "tag #thnks ", "call getUsr() "] {
            XCTAssertEqual(type(text), text, text)
        }
    }

    func testBackspaceUndoesCorrectionAndRemembersIt() {
        let s = session()
        s.capitalizeSentences = false
        XCTAssertEqual(s.simulate(typing: "teh \u{8}"), "teh ")
        XCTAssertEqual(s.simulate(typing: "teh cat "), "teh cat ")
    }

    func testHiddenSuggestionsChangeNothingTyped() {
        // With suggestions hidden (the default in the app) nothing is offered, corrections are identical,
        // and asking for suggestions still produces them.
        let text = "teh quick brown fox, i dont knwo. we got it form the store adn definately recieve it tomorow "
        let hidden = session()
        hidden.suggestionsVisible = false
        XCTAssertEqual(hidden.simulate(typing: text), session().simulate(typing: text))
        var buffer = ""
        for ch in "see you tomor" { hidden.type(ch, into: &buffer) }
        hidden.updateSuggestions()
        XCTAssertTrue(hidden.suggestions.isEmpty)
        hidden.eager = true
        hidden.updateSuggestions()
        XCTAssertEqual(hidden.suggestions.first?.text, "tomorrow")
    }

    func testTabAcceptsCompletionAndSmartPunctuation() {
        XCTAssertEqual(type("see you tomor\t"), "see you tomorrow ")
        XCTAssertEqual(type("see you tomor\t."), "see you tomorrow.")
    }

    func testPredictions() {
        let e = Self.shared
        XCTAssertEqual(e.predictions(context: ["how", "are"]).first, "you")
        XCTAssertEqual(e.predictions(context: ["looking", "forward"]).first, "to")
        XCTAssertEqual(e.predictions(context: ["thank"]).first, "you")
        XCTAssertTrue(e.predictions(context: ["<s>"]).contains("I"))
    }

    func testLearnsNewWords() {
        let s = session()
        _ = s.simulate(typing: "ask sandalphon about it. ask sandalphon again. tell sandalphon now. ")
        XCTAssertTrue(s.engine.isKnown("sandalphon"))
        XCTAssertEqual(s.engine.suggestions(typed: "sanda", context: ["ask"]).first?.text, "sandalphon")
    }

    func testSeedingMidText() {
        let s = session()
        s.seed(textBeforeCaret: "I will see you tomor")
        XCTAssertEqual(s.word, "tomor")
        XCTAssertEqual(s.suggestions.first?.text, "tomorrow")
        s.seed(textBeforeCaret: nil)
        s.character("t"); s.character("e"); s.character("h")
        XCTAssertNil(s.delimiter(" "), "unknown surroundings: do not touch the first token")
        s.character("t"); s.character("e"); s.character("h")
        XCTAssertEqual(s.delimiter(" "), Edit(deleteCount: 2, insert: "he", repostKey: true))
    }

    func testSpeed() {
        let e = Self.shared
        let words = ["teh", "becuase", "tomor", "wor", "definately", "th", "helo", "accomodation", "pred", "xqzv"]
        let start = Date()
        var n = 0
        for _ in 0..<200 {
            for w in words {
                _ = e.analyze(typed: w, context: ["i", "think"])
                n += 1
            }
        }
        let ms = Date().timeIntervalSince(start) * 1000 / Double(n)
        print(String(format: "analyze: %.3f ms per keystroke", ms))
        XCTAssertLessThan(ms, 3)
    }

    func testNamesStayAsTypedEvenAfterMoreWordsArrive() {
        let s = session()
        let analysis = s.engine.analyze(typed: "irfan", context: ["ask"])
        XCTAssertNil(analysis.autocorrection)
        XCTAssertTrue(analysis.suggestions.contains { $0.text == "Iran" && !$0.isAutocorrect })
        XCTAssertEqual(type("ask milly and irfan to call Alastair tomorrow "),
                       "ask milly and irfan to call Alastair tomorrow ")
        XCTAssertEqual(type("pease send the notes from last weeknd "), "please send the notes from last weekend ")
    }

    func testLearnedLookBack() {
        // A real word left as typed is changed once the next words are there, also while the session is learning
        // (the word has just been counted as typed: that must not stop it).
        let s = session()
        XCTAssertTrue(s.learningEnabled)
        XCTAssertEqual(s.simulate(typing: "she bought tow tickets already "), "She bought two tickets already ")
        // A capital in the middle of a sentence is a name, whatever else it spells.
        XCTAssertEqual(session().simulate(typing: "yesterday i Mike the show now "), "Yesterday I Mike the show now ")
    }

    func testSentenceModelSettlesAGrammarSlip() throws {
        // "you" for "your" is a word and its own longer form: without something that reads the sentence it is
        // left alone, with it the word is changed once the next two words are there.
        XCTAssertEqual(session().simulate(typing: "thank you for you help with this "), "Thank you for you help with this ")
        let reader = try XCTUnwrap(CoreMLReader(directory: Self.dataDir))
        let doubtful = try XCTUnwrap(reader.doubt(words: ["thank", "you", "for", "you", "help", "with"], at: 3))
        let fine = try XCTUnwrap(reader.doubt(words: ["thank", "you", "for", "your", "help", "with"], at: 3))
        XCTAssertGreaterThan(doubtful, fine)
        let engine = try Engine(lexicon: Self.shared.lexicon, dataDirectory: Self.dataDir)
        engine.reader = reader
        let s = TypingSession(engine: engine)
        XCTAssertEqual(s.simulate(typing: "thank you for you help with this "), "Thank you for your help with this ")
        // Two following words make the possessive clear even when the first pass is unsure.
        XCTAssertEqual(TypingSession(engine: engine).simulate(typing: "please send you report by friday "),
                       "Please send your report by Friday ")
        // A sentence that is right as typed stays as typed.
        XCTAssertEqual(TypingSession(engine: engine).simulate(typing: "he asked me to send the report to you today "),
                       "He asked me to send the report to you today ")
        // A fresh engine has no history of the earlier examples to help it here.
        let fresh = session()
        fresh.engine.reader = reader
        XCTAssertEqual(fresh.simulate(typing: "they listened to you voice your concerns "),
                       "They listened to you voice your concerns ")
    }

    func testShiftHeldTooLong() {
        // Two capitals, then small letters: shift held a moment too long.
        let s = session()
        XCTAssertEqual(s.simulate(typing: "THe end "), "The end ")
        XCTAssertEqual(s.simulate(typing: "HOpefuly it works "), "Hopefully it works ")
        // Written that way on purpose: left as typed.
        for (text, word) in [("we use OAuth here ", "OAuth"), ("the IDs are here ", "IDs"), ("a 5 GHz radio ", "GHz"),
                             ("my PCs are old ", "PCs")] {
            XCTAssertTrue(s.simulate(typing: text).contains(" \(word) "), word)
        }
    }

    func testDecisionTableIsChecked() throws {
        func model(_ text: String) throws -> AcceptModel? {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("decision-\(UUID().uuidString).txt")
            try text.write(to: url, atomically: true, encoding: .utf8)
            defer { try? FileManager.default.removeItem(at: url) }
            return AcceptModel(url: url)
        }
        XCTAssertNotNil(try model("features a b\nbase 0\n0:0.5:1:2 L1 L-1\n"))
        XCTAssertNil(try model("features a b\nbase 0\n0:0.5:-1:2 L1 L-1\n"), "a branch to a node before the tree")
        XCTAssertNil(try model("features a b\nbase 0\n0:0.5:0:2 L1 L-1\n"), "a branch back to itself")
        XCTAssertNil(try model("features a b\nbase 0\n2:0.5:1:2 L1 L-1\n"), "a number that is not there")
        XCTAssertNil(try model("features a b\nbase 0\n1:0.5:1:2 L1 L-1\nfeatures a\n"), "a second list of names")
        // More or fewer numbers than the table names: no opinion, not a crash.
        XCTAssertEqual(try model("features a b\nbase 0\n0:0.5:1:2 L1 L-1\n")?.probability([1]), 0.5)
    }

    func testEverydaySlips() {
        let s = session()
        // Two slips in a middling word, when nothing else is close and the letters as typed could not be a word.
        XCTAssertEqual(s.simulate(typing: "it needs to be wokrrd on "), "It needs to be worked on ")
        // With the learned costs d->f and e->r come to 1.23, past the 1.2 allowed for two slips (1.3 measured no
        // better and damaged a few more words), so this one is left as typed.
        XCTAssertEqual(s.simulate(typing: "need an upgrafr soon "), "Need an upgrafr soon ")
        // A letter typed too early, before its place.
        XCTAssertEqual(s.simulate(typing: "what to show ihim "), "What to show him ")
        XCTAssertEqual(s.simulate(typing: "looks, bht ethe words "), "Looks, but the words ")
        // Real words that only look like such slips stay.
        XCTAssertEqual(s.simulate(typing: "he said ethel was "), "He said Ethel was ")
        XCTAssertEqual(s.simulate(typing: "read the preprint "), "Read the preprint ")
        XCTAssertEqual(s.simulate(typing: "this sis of mine "), "This sis of mine ")
        XCTAssertEqual(s.simulate(typing: "the coactivity was high "), "The coactivity was high ")
        XCTAssertEqual(s.simulate(typing: "Kevyn will call tomorrow "), "Kevyn will call tomorrow ")
        // A capitalised word mid-sentence is a name and stays, unless it is all but certainly a slip in a proper noun.
        XCTAssertEqual(s.simulate(typing: "ask Kevyn about it "), "Ask Kevyn about it ")
        XCTAssertEqual(s.simulate(typing: "we met in Novemeber last year "), "We met in November last year ")
        XCTAssertEqual(s.simulate(typing: "she studied at Standford for years "), "She studied at Stanford for years ")
        XCTAssertEqual(s.simulate(typing: "oh ahaha "), "Oh ahaha ")
        XCTAssertEqual(s.simulate(typing: "ask anana to call "), "Ask anana to call ")
        XCTAssertEqual(s.simulate(typing: "ask kevyn to call "), "Ask kevyn to call ")
        XCTAssertEqual(s.simulate(typing: "ask aryyn to call "), "Ask aryyn to call ")
        // The wider reach leaves the length alone, so identifiers and names keep theirs; a held key is meant.
        XCTAssertEqual(s.simulate(typing: "redirect to stderr "), "Redirect to stderr ")
        XCTAssertEqual(s.simulate(typing: "ask kevvan to call "), "Ask kevvan to call ")
        XCTAssertEqual(s.simulate(typing: "grrrr "), "Grrrr ")
        // Rare words the dictionary does not hold.
        XCTAssertEqual(s.simulate(typing: "the alate ants swarm "), "The alate ants swarm ")
        XCTAssertEqual(s.simulate(typing: "the upbid triggered an audit "), "The upbid triggered an audit ")
        // The too-early reading never replaces a fix the ordinary one makes, nor blocks one; letters taking turns are meant.
        XCTAssertNotEqual(s.simulate(typing: "leave the video ucut "), "Leave the video cut ")
        XCTAssertEqual(s.simulate(typing: "she aasks politely "), "She asks politely ")
        XCTAssertEqual(s.simulate(typing: "oh uhuh "), "Oh uhuh ")
    }

}
