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

    /// Spelling only, so those tests read as typed.
    func type(_ s: String) -> String {
        let session = session()
        session.capitalizeSentences = false
        return session.simulate(typing: s)
    }

    /// Everything on, as shipped.
    func full(_ s: String) -> String { session().simulate(typing: s) }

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
        XCTAssertTrue(s.engine.user.keep.contains("teh"))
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
        XCTAssertTrue(u.engine.user.keep.contains("teh"))
        // A correction more than `revertReach` characters back is not changed in place, only remembered.
        let v = session()
        v.capitalizeSentences = false
        _ = v.simulate(typing: "teh " + String(repeating: "and so on ", count: 20))
        XCTAssertNil(v.latestRevertible)
        XCTAssertNil(v.revert(v.history.first?.id))
        XCTAssertTrue(v.engine.user.keep.contains("teh"))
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

    func testSemicolonForApostrophe() {
        XCTAssertEqual(type("i;m sure they don;t know it;s here "), "I'm sure they don't know it's here ")
        XCTAssertEqual(type("we couldn;t and i;ll wait "), "we couldn't and I'll wait ")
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
        XCTAssertEqual(s.delimiter(" ")?.insert, "the")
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

    func testEverydaySlips() {
        let s = session()
        // Two slips in a middling word, when nothing else is close and the letters as typed could not be a word.
        XCTAssertEqual(s.simulate(typing: "it needs to be wokrrd on "), "It needs to be worked on ")
        XCTAssertEqual(s.simulate(typing: "need an upgrafr soon "), "Need an upgrade soon ")
        // A letter typed too early, before its place.
        XCTAssertEqual(s.simulate(typing: "what to show ihim "), "What to show him ")
        XCTAssertEqual(s.simulate(typing: "looks, bht ethe words "), "Looks, but the words ")
        // Real words that only look like such slips stay.
        XCTAssertEqual(s.simulate(typing: "he said ethel was "), "He said Ethel was ")
        XCTAssertEqual(s.simulate(typing: "read the preprint "), "Read the preprint ")
        XCTAssertEqual(s.simulate(typing: "this sis of mine "), "This sis of mine ")
        XCTAssertEqual(s.simulate(typing: "the coactivity was high "), "The coactivity was high ")
        XCTAssertEqual(s.simulate(typing: "Kevyn will call tomorrow "), "Kevyn will call tomorrow ")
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
        XCTAssertEqual(s.simulate(typing: "leave the video ucut "), "Leave the video uncut ")
        XCTAssertEqual(s.simulate(typing: "she aasks politely "), "She asks politely ")
        XCTAssertEqual(s.simulate(typing: "oh uhuh "), "Oh uhuh ")
    }

}
