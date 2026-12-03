# Changelog

All notable changes to Sandalphon are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[semantic versioning](https://semver.org/).

## [Unreleased]

### Added
- The rhythm of typing is used as evidence. A pause in a word is where a missing letter most likely belongs, so
  *counry* typed with a pause before the *r* becomes *country*. With the learned key costs the gain on real typing
  is small: 51.7% of mistakes fixed instead of 51.5%, with slightly more wrong changes (0.59 per 1,000 words
  instead of 0.54). Only how
  long each gap was against your usual one is looked at, in memory, and nothing about timing is saved.
  The numbers behind it come from the 136M Keystrokes dataset (Dhakal, Feit, Kristensson and Oulasvirta, CHI
  2018), used with the authors' permission.
- It learns your own repairs: finish a word, go back into it with Delete and retype it, the same way after the
  same dictionary word twice, and from then on Sandalphon fixes it for you there (not on Return, and not once
  you leave the word as typed). Undoing one such fix stops it for good.

### Fixed
- A phrase is saved to the learned-words file only when each of its words is saved too.
- A word that was already in the field is no longer learned when all you typed after it was a space.

### Changed
- What each typing slip costs is now learned from real typing (the 136M Keystrokes dataset, aggregate
  statistics only, with the authors' permission) instead of set by hand. A left-out letter turns out to be far
  more common than assumed.
- The Privacy page in Settings says exactly what the learned-words file holds (including undone corrections
  and the names from your Mac account) and that updates are downloaded as well as checked.

## [1.3.0] - 2026-11-30

### Added
- A shimmer through the letters of a word when Sandalphon goes back and fixes it, so the change is easy to
  follow. It can be switched off under Typing, and Reduce Motion gives a plain fade.
- 33 everyday abbreviations are now in its dictionary (*ofc*, *ngl*, *lmk*, *tmp*, *roi*, *sudo*…).
- Benchmarks for typing without looking (`sandalphon-eval --blind`) and for long words with several slips
  (`--multi`).

### Changed
- Fixing an earlier word no longer moves the caret back and forth: the text behind the caret is rewritten in
  one burst, so nothing typed meanwhile can land in the wrong place.
- Long words typed with two or three slips at once are fixed far more often (three slips: 29% → 59%), without
  touching rare but real words.
- Two- and three-letter slips are fixed from the word before them (*in te box* → *the*), and no longer become
  odd words (*te* → *tee*). Typing real sentences with random slips: 75% → 81% fixed, wrong changes 3.6% → 2.5%.
- Faster: loading takes 0.62 s instead of 0.87 s, each key takes about half the work while suggestions are
  hidden, and learned words are saved off the thread that handles keys.
- The Fix Typos service no longer holds up typing, and says so when a selection is too long (20,000 characters).

### Security
- Only words and phrases used more than once are saved to the learned-words file; a word typed once is not
  (except one whose correction you undid). The file is kept out of Time Machine, and existing files are cleaned
  on upgrade.
- An app you have switched Sandalphon off in is also left alone in its pop-up panels, such as a password
  manager's quick-access window.
- Updates are signature-checked before they are unpacked; the build pins its CI actions to exact commits.

### Fixed
- A hand-edited learned-words file could crash the app at launch.
- Text put in by dictation or a text expander could be overwritten by a pending look-back fix.

## [1.2.0] - 2026-11-28

### Added
- Wrong-but-real words are put right from the words around them: *their/there/they're*, *your/you're*,
  *its/it's*, *then/than*, *loose/lose*, *to/too*, *affect/effect*, *who's/whose*, *were/where/we're*. It waits
  for two more words and acts only on strong evidence; on unseen text it changed 7 of about 73,000 correct uses,
  all of them real mistakes.
- Text shortcuts: type a key such as `;addr` and a space, and it becomes its text. Add, edit and remove them in
  Settings › Shortcuts; they are kept in one file on your Mac. Delete straight after puts the key back.
- Undo from anywhere: ⌃⌥Z puts back the latest correction even after you have kept typing, and the menu bar
  lists the last ten under Recent Corrections. The list is kept in memory only.
- Install with Homebrew: `brew install --cask iftatbhuiyan/tap/sandalphon`.
- A browser demo of the engine, compiled to WebAssembly (`scripts/build-web.sh`, docs/WEB.md).
- With the diagnostics log on, each key press records where it came from (a keyboard or software that types),
  never which key.

### Changed
- A clearer settings window: setup comes first and disappears once done, each switch has a one-line
  explanation, related settings are grouped, keys are shown as keycaps, and the other pages say when
  Accessibility access is still missing.
- The menu bar icon is now the wing and text cursor from the app icon.

## [1.1.0] - 2026-11-27

### Added
- About 14,000 more words: American spellings (*favorite*, *theater*, *traveling* were being changed to the
  British forms), interjections (*oh*, *um*), spoken contractions (*what'd*, *there'll*), acronyms and many
  names and places, with their capitals (*fbi* → *FBI*, *london* → *London*).
- About 3,800 well-known misspellings from Wikipedia's list are fixed outright.
- The surname after a title is capitalised: *mr smith* → *Mr Smith*.
- A "Star on GitHub" menu item and a note on the Overview page that can be hidden for good. The app still
  sends nothing: no analytics, usage counts or crash reports.
- A benchmark of real misspellings inside real sentences (`sandalphon-eval --context`).

### Changed
- New app icon in the studio's cut-paper style, with a dark-mode variant.

### Fixed
- Everyday words missing from the vocabulary were "corrected": *oh* → *on*, *mr* → *me*, *fbi* → *fib*.
- The look-back pass no longer replaces a correct fix with a different word: "thier" became "their" and was
  then changed to "this" once more words followed.
- Single letters and possessives of known words (*my mother's*) are never changed.
- `scripts/build-app.sh` failed when run without `--universal`.

## [1.0.0] - 2026-11-26

First public release.

### Added
- System-wide autocorrect that fixes a word when you press space or punctuation, with Backspace to undo.
- Going back to fix an earlier word once the words after it show it was wrong.
- Sentence capitals, capitals for names, places and brands, and fixes for common two-word grammar slips.
- Double space for a full stop, and removal of a stray space before a comma.
- On-demand suggestions with Option-Escape, for the word at the caret or a selected word.
- A "Fix Typos with Sandalphon" entry in the Services menu for selected text.
- Learning of your own words and phrases, stored only on your Mac.
- A settings window, a menu-bar menu, per-app exclusions and automatic updates.
