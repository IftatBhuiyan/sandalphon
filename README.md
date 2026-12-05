<p align="center"><img src="docs/images/icon.png" width="128" height="128" alt="Sandalphon icon"></p>

<h1 align="center">Sandalphon</h1>

<p align="center">Autocorrect for everything you type on your Mac. Quiet, fast, and entirely on your machine.</p>

<p align="center">
  <a href="https://github.com/IftatBhuiyan/sandalphon/releases/latest"><img src="https://img.shields.io/github/v/release/IftatBhuiyan/sandalphon" alt="Latest release"></a>
  <a href="https://github.com/IftatBhuiyan/sandalphon/actions/workflows/ci.yml"><img src="https://github.com/IftatBhuiyan/sandalphon/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="#licence"><img src="https://img.shields.io/badge/code-MIT-blue" alt="Code: MIT license"></a>
</p>

Sandalphon replaces the built-in macOS autocorrect in every app: Notes, Mail, browsers, chat apps. You type;
it fixes slips as you go and otherwise stays out of sight. Nothing appears on screen unless you ask for it, apart
from a brief shimmer over a word it goes back and fixes.

```
you type   i got it form the store yestreday. its a amazing place , you should of come
you get    I got it from the store yesterday. It's an amazing place, you should have come
```

## What it does

- **Fixes typos when you press space.** Swapped letters, missed and doubled letters, neighbouring keys, missing
  apostrophes, missing spaces. It only changes a word when it is confident, and Backspace straight after puts
  your word back and remembers never to touch it again.
- **Keeps up when you type without looking.** A long word with two or three slips in it (*unibveraiyt*,
  *tehnolpogy*) is still recognised, as long as nothing else comes close. A two- or three-letter slip that is
  further from the word than usual is fixed only when the word before it makes the meaning plain (*in te box* →
  *in the box*), and everyday abbreviations such as *ofc*, *tmp* and *ngl* are in its dictionary.
- **Fixes the right word in the wrong place.** *Their* for *there*, *your* for *you're*, *loose* for *lose*: once the
  words after it are typed, a word from a short list of easily confused ones is changed if the words on both sides
  make the other one clearly right. Other real-word slips are caught by the look-back pass below.
- **Goes back when later words prove an earlier one wrong.** "form" is a real word, so it is left alone, until
  "the store" follows it. Sandalphon then fixes it behind you: when the text after the word is short and plain,
  it is rewritten in one burst at the caret instead of the caret travelling back to the word (otherwise the
  caret steps back and returns, as before). Where the app reports where its text is on screen, light shimmers
  through the corrected word so you can see what changed. The shimmer is on by default, can be switched off
  under Settings › Typing, and follows Reduce Motion.
- **Capitals, punctuation and common grammar slips.** Sentence starts, names, places and acronyms (*london*,
  *nasa*, *mr smith*), *could of*, *your
  welcome*, *a apple*, repeated words, a space before a comma, double space for a full stop.
- **Suggestions only when you ask.** Press <kbd>⌥ Esc</kbd> for completions and corrections of the word you are
  on, or select a word first to see alternatives. Right-click a selection and choose *Services › Fix Typos with
  Sandalphon* to correct a whole passage (up to 20,000 characters).
- **Undo from anywhere.** <kbd>⌃⌥Z</kbd> changes the latest correction back even after you have typed on, as long
  as it is still close to the caret and the field still reads as expected; the menu bar menu lists the last ten.
  A correction too far back to change safely is still remembered, and either way the word is left alone in
  future. The list lives in memory only.
- **Learns how you write.** Words and short phrases you use more than once, and your own repairs: finish a word,
  go back into it with Delete and retype it, the same way after the same word twice, and from then on it is
  fixed for you there. Kept in one file on your Mac that you can read or erase.
- **Text shortcuts.** Type `;addr` and a space and it becomes your address. Add them in Settings › Shortcuts;
  Delete straight after puts the shortcut back.
- **Leans your way as you use it.** Nothing is best at everything: an autocorrect that fixes more also changes
  more words that were right. Settings › Style shows a map of six things Sandalphon can be good at, and you
  pull it into the shape you want: drag any corner, or several, and watch the others give way. The rim is the
  best it can do at each skill, and no shape reaches every rim. It then leans towards your shape a step at a
  time as you type, at the pace you pick (Chill, Standard or Aggressive): further when you keep its fixes,
  back when you undo them, so it settles where you are comfortable.
- **Knows when to stay out.** It is off in terminals, code editors and password managers by default, ignores
  password fields, search boxes and address bars, and leaves URLs, emails, paths and `camelCase` alone.

### Where it works

Everywhere you type prose on a Mac: native apps (TextEdit, Notes, Mail, Messages, Pages), every browser and
the web editors in them (Google Docs and Sheets, Gmail, Notion, Slack), and Electron apps (Slack, Discord,
Notion, WhatsApp). In Google Docs, which hides its text from Accessibility, it corrects from your keystrokes
alone, from the second word on: spelling fixes and Delete to undo one work as everywhere, but it does not go
back to an earlier word, add a full stop after two spaces, or undo with ⌃⌥Z there. Nothing to change in Docs'
settings.

The only places it stays off, on purpose:

- **Password fields.** macOS hides their keys from every app.
- **Search boxes and address bars**, including Spotlight: queries and URLs, not prose.
- **Terminals, code editors and password managers** (Terminal, iTerm, Ghostty, Hyper, Tabby, Xcode, VS Code,
  VSCodium, Cursor, Windsurf, Zed, JetBrains IDEs, 1Password and others). A terminal in a web page (Cloud Shell,
  Codespaces) is not known as one: switch off the browser in Settings › Apps while you use it. A correction there can change a command or a secret. Each one can be
  switched back on in Settings › Apps.

<p align="center"><img src="docs/images/suggestions.png" width="560" alt="The suggestion bar under the caret"></p>

## Install

1. Install with [Homebrew](https://brew.sh):

   ```sh
   brew install --cask iftatbhuiyan/tap/sandalphon
   ```

   or download `Sandalphon-x.y.z.dmg` from the [latest release](https://github.com/IftatBhuiyan/sandalphon/releases/latest)
   and drag Sandalphon to Applications.
2. Open it and follow the setup window: allow **Accessibility** access (macOS requires this for any app that
   reads and corrects typing), and switch off the built-in autocorrect so the two do not fight.

It needs macOS 14 or later and runs on Apple silicon and Intel. Updates arrive in the app.

## Privacy

Sandalphon sees every key you press, so this matters more than any feature:

- Everything runs on your Mac. What you type never leaves the machine, and no record of your typing is kept:
  no transcript and no keystroke log.
- To fit corrections to how you write, it keeps one file of: words and short phrases (up to three words) you
  have typed more than once; words or phrases whose correction you undid, with how often (undone once,
  a word is left alone for a few minutes; undone on two occasions, for good); repairs you
  made by hand twice the same way, each saved as the mistyped word, what you changed it to and the word you
  typed just before it (only if that is a dictionary word you have typed more than once; otherwise nothing is
  saved); and the names from your Mac account, so they are never "corrected". Apart from a word whose
  correction you undid, something typed only once is not saved. The file is
  readable only by your account, excluded from Time Machine, and can be inspected or erased from
  Settings › Privacy.
- The skill map under Settings › Style is drawn from figures measured by us on public typing research before
  the release; nothing you type is read to draw it. To lean towards the shape you pulled it to, Sandalphon
  keeps a few small numbers in its settings: the shape you asked for and the one it has reached (two numbers
  from -3 to 3 each), the pace, and a count of fixes made and undone since its last step. No word, no time
  and no app is part of it, and Forget Everything sets it back to Balanced.
- Secure password fields are invisible to it: macOS withholds their keys from every app. A field that shows a
  password as you type is an ordinary text field, so switch Sandalphon off in apps where you type secrets in the
  open. In an app you switch it off in, it makes no corrections and learns nothing, including in that app's
  pop-up panels once it has identified them.
- It only goes online to check for, and download, updates from this repository. Automatic checks can be
  switched off, and updates are signature-checked before they are installed.
- There is no telemetry, analytics or crash reporting.
- The code is here to read, and you can [build it yourself](#building-from-source).

More detail is in [SECURITY.md](SECURITY.md).

## How good is it?

Honest numbers from version 1.4.0, reproducible with `scripts/benchmark.sh`. The rows marked † use sentences
from a held-out text that is not shipped; point `SANDALPHON_HELDOUT` at any plain-text file of your own (one
sentence per line) to run the same tests, though the numbers will differ on other text.

| Test | Result |
|---|---|
| Mistakes real people left in sentences they typed, on sentences the engine had never seen ([how it is scored](docs/BENCHMARKS.md#the-release-scorecard)) | 79% of the fixable mistakes that are not words fixed (1.3.0: 72%), 18% of the ones that are real words (1.3.0: 7%); 1.1 wrong changes per 1,000 words typed (1.3.0: 1.7) |
| † Typing without looking: real sentences with a random slip in about 15% of the words, typed through a whole session. Eleven kinds of slip, harder than the 1.3.0 test: two slips in one word, a letter two places early, missing and doubled spaces | 70% of all slips fixed, 6.7% changed to the wrong word; of the slips that are not words, 83% fixed and 3.2% wrong; 17 of 21,737 correct words damaged |
| Finger slips planted in the 6,000 most common words | 87% fixed automatically, 0.4% changed to the wrong word, the rest left alone; the right word is among the suggestions 98% of the time |
| Long words (8+ letters) with one, two or three slips at once | 96%, 82% and 55% fixed; 0.2%, 2.0% and 2.1% changed to the wrong word |
| 670 real human misspellings with no surrounding context ([Birkbeck sets](https://norvig.com/spell-correct.html)) | 70% fixed automatically, 3.2% changed to the wrong word; the right word is offered 90% of the time |
| 1,200 non-word misspellings in sentences written by schoolchildren ([Holbrook corpus](https://www.dcs.bbk.ac.uk/~ROGER/corpora.html)), a deliberately hard set | 47% fixed, 17% changed to the wrong word, 36% left; 59 of the 22,360 correct words around them changed (0.3%) |
| The 40,000 most common English words, typed correctly | none altered, apart from deliberate fixes such as *cant* → *can't* |
| † 136,000 correctly typed words re-examined by the look-back pass | 81 wrongly changed (about 1 in 1,700; it does much more than in 1.3.0, where it was 1 in 11,000), and 80% of 20,000 planted slips end up right |
| † 8,691 correct uses of *their/there*, *your/you're*, *its/it's* and the other easily confused words | 3 changed (all *loose/lose*) |
| † Engine work per keystroke over a whole typing session | about 0.05 ms with suggestions hidden (the default), 0.09 ms with them shown as you type |

Where it is weak: spellings by ear that are far from the real word ("wated" for "waited") are often missed or
changed to a nearer word; a wrong word that is itself a word is only caught for a short list of easily confused words
(*their/there/they're*, *your/you're*, *its/it's*, *then/than*, *lose/loose*, *to/too*, *affect/effect*,
*who's/whose*, *were/where/we're*), and only when the words around it make the right one clear; a slip in a
word of one to three letters is fixed only when the word before makes it clear, so about a quarter of those are
still left as typed; uncommon first names
typed in lowercase are sometimes "corrected" (12% in the benchmark); and it only knows English. A capitalised
word it does not know in the middle of a sentence is taken for a name and left alone, unless it is a well-known
misspelling (*Thier*).

## How it works

A keyboard event tap watches typing on a dedicated thread. The word in progress is corrected by a
noisy-channel model: candidate words come from a weighted edit-distance search over a trie (key adjacency,
transpositions, doubled letters), and are ranked by an interpolated trigram language model built from 124
million words of dialogue plus web word frequencies. Nothing in the key path waits on another process: the
correction is precomputed while you type. The Accessibility API is consulted only off-thread, to check that the
field really contains what was typed; a fix to an earlier word is made only after that check has passed.

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) has the details.

## Building from source

You need Xcode 16 or later.

```sh
git clone https://github.com/IftatBhuiyan/sandalphon.git
cd sandalphon
swift test -c release              # engine tests
scripts/benchmark.sh               # quality numbers
scripts/build-app.sh --install     # build, install to /Applications and launch
```

Without a Developer ID certificate the app is ad-hoc signed, which works but makes macOS ask for
Accessibility access again after every rebuild.

## Contributing

Bug reports, word-list additions and engine improvements are all welcome. Start with
[CONTRIBUTING.md](CONTRIBUTING.md). The most useful report is a wrong correction: what you typed, what you got,
and which app you were in.

`main` is protected: changes come in as pull requests from a fork, pass CI, and are squash-merged. Ideas for
new behaviour go to [Discussions](https://github.com/IftatBhuiyan/sandalphon/discussions/categories/ideas)
first.

## Licence

The code is [MIT licensed](LICENSE). The language data in `Data/` is not covered by that licence: each file keeps
the terms of its source. The conversational model (`conv_vocab.txt`, `conv2.bin`, `conv3.bin`) and
`misspellings_wikipedia.txt` are derived from Wikipedia and shared under
[CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/); the word lists come from SymSpell (MIT) and
SCOWL (its own permissive licence). [Data/README.md](Data/README.md) lists every source, its licence and the
attribution, and is copied into the app as `Sandalphon.app/Contents/Resources/Data/README.md`.
