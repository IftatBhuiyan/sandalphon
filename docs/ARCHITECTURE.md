# Architecture

Sandalphon is a Swift package with three targets.

| Target | Role |
|---|---|
| `TypeEngine` | The correction engine. Pure Swift, no AppKit. Everything here is unit tested. |
| `Sandalphon` | The menu-bar app: keyboard tap, Accessibility, suggestion bar, settings window, updater. |
| `sandalphon-eval` | A command-line tool that measures the engine. `scripts/benchmark.sh` drives it. |

## The engine (`Sources/TypeEngine`)

**`Lexicon`** loads the data in `Data/`: a vocabulary with blended web and conversational frequencies, a trie
over it, web bigrams, and conversational bigram and trigram counts.

**`KeyboardModel`** prices individual typing errors. A transposition costs 0.5, hitting a neighbouring key
0.55, leaving out one of a doubled letter 0.5, a missing apostrophe 0.1, an arbitrary substitution 1.0, and
errors on the first letter cost more.

**`Engine`** does the ranking.
- *Candidates* come from a depth-first walk of the trie that carries a weighted Damerau-Levenshtein row per
  node and prunes branches that cannot come in under the cost limit for the word's length.
- *Scoring* is `γ · log P(word | previous two words) − α · error cost`. `P` interpolates trigram, bigram and
  unigram estimates and adds what the user has typed before.
- *Deciding to change a word outright* takes more than being the best candidate: it must be clearly ahead of
  the runner-up, cheap enough to be a plausible slip, and a reasonably common word. Unknown capitalised words
  mid-sentence are treated as names and left alone.
- *Several slips in a long word.* A word of eight letters or more may be accepted at a higher cost (1.9, plus 0.2
  per extra letter, though the candidate search itself stops at 2.4) when no other candidate comes within twice
  the usual margin and the typed word contains a three-letter run, counting the word's edges, that occurs in
  fewer than three known words. That is a heuristic: such a run usually marks a slip, while a rare but real word
  is usually made of ordinary ones.
- *Short slips.* A non-word of two or three letters beyond the usual limit is fixed only when the previous
  word (not the start of a sentence) has been seen at least 100 times with the candidate, and the candidate is
  a very common word.
- *Rhythm.* A key can come with its gap: the time since the key before it went down, as a ratio to the typist's
  usual gap. When a letter is meant but not struck, the time for it is spent anyway, so the gap across the
  hole is long: at twice the usual gap a missing letter is about five times as likely as at the usual pace
  (`Data/rhythm.txt`, measured on real typing). `Rhythm` turns those ratios into an amount taken off the cost of
  a letter missing at exactly that place, never more than 0.45 and nothing at all at the usual pace or faster.
  The trie walk does not see timing: it finds what it finds without it, and afterwards `weigh` costs again
  only the candidates longer than what was typed, and only for a word that had a pause in it. The pause counts
  three times as much in words of five letters or more, and again when the look-back pass asks whether a real
  word was meant to be a longer one. A missing apostrophe, and the contraction ending left off with it, are
  habits and get nothing. With no gaps given, or without the table, every result is exactly what it was.
- `reconsider` re-scores a finished word with the words on both sides of it, for the look-back pass.
- `pairFix` handles slips that only show with two words side by side (*could of*, *a apple*, *the the*).

**`TypingSession`** is the state machine. It is fed one key at a time and answers with an `Edit` (delete n
characters, insert text) when something should change. It tracks the word in progress, the sentence context,
and everything typed since the caret last moved, so it knows exactly how far back an earlier word is.
It never sees the document; when it is not sure what is before the caret it stays hands-off until the next
space.

**`UserModel`** holds what has been learned: word, pair and triple counts, words whose correction was undone,
and how unknown words are capitalised. A slip that gets corrected is taken back out, so mistakes are not
learned as habits. `persisted()` writes only words and phrases used more than once, plus every undone correction
and the names seeded from the Mac account; the file is excluded from Time Machine, and counts read back from it
are clamped.

## The app (`Sources/Sandalphon`)

**Threading** is the core of the design, because typing latency matters more than anything else.

- The event tap, the `TypingSession` and the engine live on one dedicated high-priority thread. Handling a
  key is in-memory work only.
- Suggestions and the look-back plan are computed after the key has been passed on. While suggestions are
  hidden (the default), unasked-for completions and predictions are skipped; ⌥ Esc computes them on demand.
- Saving the learned words takes a copy on the key thread and writes it on a background queue, so a key never
  waits for the disk.
- The Accessibility API is slow and cross-process, so it is only called from a separate queue. Most of what it
  returns is used only if no key has arrived in the meantime; whether the field is one to stay out of is updated
  from any result.
- The suggestion bar is drawn on the main thread.

**Safety checks.** Shortly after a key, when no other key has arrived, the text before the caret is read back
and compared with the word the session believes is being typed. On a mismatch (an app that autocompletes, a
selection, a slow field) the session goes hands-off; where the field's text is not available, the check is
skipped. A look-back revision is armed only after a separate check has confirmed up to the last 100 tracked
characters, and it is applied ahead of the next eligible key so it cannot interleave with typing. A key event carrying more
than one character (dictation, a text expander) resets everything, since that text cannot be followed.

**Fixing an earlier word.** When the text between the word and the caret is short, plain, one-line text, the
fix posts deletes back to the word and then the word and the rest as text, in one burst at the caret, instead
of moving the caret with arrow keys.
Anything that could do something when typed again (a line break, an apostrophe the app may have curled, an
`@`, two spaces, more than 48 characters) uses the arrow keys instead: step back, change the word, step forward.

**Shimmer.** After a look-back fix, `FocusReader` finds where the new word stands on screen, checking that it is
followed by exactly the text typed after it, and `ShimmerOverlay` sweeps light through the word's own letter
shapes in a click-through panel, using the app's font when it reports one and the system font otherwise. It
appears only where the app reports usable text positions, and is cancelled by a click, an app switch or a key
that moves the caret.

**Rhythm.** Each key event carries a timestamp. `KeyRhythm` (in the engine, so it can be tested) keeps the last
fifty gaps between character keys and gives each new gap as a ratio to their median; the session gets only
that ratio. Nothing is known until eight gaps have been seen; a gap over two seconds is a stop to think and is
left out; Backspace, shortcuts and repeating keys break the chain; a move of the caret starts it afresh. The
ratios of the words still open to a look-back fix stay in memory with them, and no time or ratio is ever
written to disk or to the debug log.

**`KeyTranslator`** converts key code plus modifiers into a character with the current keyboard layout, because
the string carried by a key event does not always reflect its own modifier flags.

**`FocusReader`** wraps the Accessibility calls: focused element, role, text before the caret, caret
rectangle (with the text-marker API for web content), whether the field is a password, search or address
field, and which app owns it (a panel can take keys without its app becoming frontmost).

## Adding a language

The engine assumes words made of `a-z` and apostrophes. Supporting another language means widening the
alphabet in `Lexicon.swift`, supplying a key-adjacency layout in `KeyboardModel`, and providing the same data
files: word frequencies, pair counts and, ideally, triple counts from conversational text.
