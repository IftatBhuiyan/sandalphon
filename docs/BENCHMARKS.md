# Benchmarks

`scripts/benchmark.sh` prints every number quoted in the README. Most of it runs on test sets it downloads
itself. Two parts need a file you supply.

## Real typing (`SANDALPHON_REAL`)

The measure that matters most: mistakes real people made and never noticed.

It uses the [136M Keystrokes dataset](https://userinterfaces.aalto.fi/136Mkeystrokes/) (Dhakal, Feit,
Kristensson and Oulasvirta, *Observations on Typing from 136 Million Keystrokes*, CHI 2018): 168,000 volunteers
each transcribing 15 sentences on a physical keyboard, with every key press recorded. The sentence they were
asked to type is what was meant; the text they left in the box is what was typed. About 2% of the words they
left are wrong.

The dataset is free for non-commercial use with attribution, which is not compatible with redistributing it
here, so **none of its sentences, keystrokes or participant data are in this repository**, and neither are the
benchmark files made from them. The one thing derived from it that is here is `Data/typing_costs.txt`:
aggregate statistics (how often one letter is hit for another, and the like), included with the authors'
permission. See "The costs of typing mistakes" below. To run the benchmark:

1. Download `Keystrokes.zip` (1.5 GB) from the page above, to a folder outside this repository.
2. `python3 scripts/prepare_real_typing.py Keystrokes.zip OUT_DIR` (about four minutes). It writes lines of
   `what was meant<TAB>what was typed`, the same number of words on each side, keeping only sentences made of
   ordinary words, then splits them in two by sentence with a fixed seed, so no sentence is in both halves:
   `bench-dev.tsv` to develop against and `bench-test.tsv` to keep unseen for reporting.
3. `SANDALPHON_REAL=OUT_DIR/bench-dev.tsv scripts/benchmark.sh`, or
   `sandalphon-eval Data --real OUT_DIR/bench-dev.tsv [--limit N] [--verbose]`.

Each line is typed through a whole session, with corrections and the look-back pass, and the result is compared
word by word with what was meant. The report breaks mistakes down by kind, by word length and by whether what
was typed is itself a word, and counts correctly typed words that were changed.

What it does not cover: the mistakes are from 168,000 people, but the sentences come from a pool of only about
1,400 (mostly business email and news), so the vocabulary is narrow; people were
copying rather than composing, and mistakes that add or drop a space are left out because the words no longer
line up.

## The costs of typing mistakes (`Data/typing_costs.txt`)

How much each slip counts against a correction (one letter for another, a letter left out, two swapped) is
learned from the same dataset, from sentences the benchmark above is not reported on. To regenerate it, after
steps 1 and 2 above:

```sh
python3 scripts/learn_error_costs.py split OUT_DIR LEARN_DIR
python3 scripts/learn_error_costs.py learn Data/typing_costs.txt LEARN_DIR/learn-final.tsv --report
sandalphon-eval Data --real LEARN_DIR/tune.tsv
```

`split` leaves the half behind `bench-test.tsv` unread and divides the development half by sentence: 60% to
learn from, 40% (`tune.tsv`) to measure on. `learn` lines each mistyped word up against the word that was
meant, counts every kind of slip against how often it could have happened, and turns the rates into costs on
the scale the engine already used (-ln(rate) / K, with K set so that a neighbouring key still costs 0.55 at
the median). Rare events lean on the hand-set costs. The file holds numbers indexed by letter and nothing else.
Keep `LEARN_DIR` outside the repository too.

Without the file the engine uses the hand-set costs built into `Sources/TypeEngine/KeyboardModel.swift`. With
it, a left-out letter costs about half as much, so how far the search reaches (`learnedReach` there) is set
lower to match, except for words of four letters (1.0 instead of 1.1, re-checked after the wider language data
and the limits for everyday slips), and so is the limit for changing a word of four to seven letters outright (0.9
instead of 0.96). Two letters taking turns ("uhuh") are left alone, since a stray first key is cheaper too. Costs for stray letters are learned as well (`--extra`) but did worse than the hand-set ones
and are left out.

## The release scorecard

What "ready" means. `sandalphon-eval --real` prints it at the end of every run. Every change to the engine
reports it on the development half; a release reports it on the half kept unseen.

| | Target | 1.3.0 (unseen half) | 1.4.0 (unseen half) |
|---|---|---|---|
| Mistakes that are not words (`teh`, `wokrrd`), fixed, of those that can be fixed | about 85% | 71.5% | 79.3% (70.9% of all of them) |
| Mistakes that are real words (`form` for `from`), fixed | about 25 to 30% | 7.3% | 17.8% |
| Wrong changes per 1,000 words typed | 1 or fewer | 1.65 | 1.12 |
| Correctly typed words damaged | 0.14% or less | 0.079% | 0.056% |
| Engine time per key | never noticeable (flag anything near 1 ms) | | about 100 µs |
| Visible glitches in real apps | none | | none in the apps listed in the README's "Where it works", checked by hand |

Both columns are one run over the half kept unseen, read once for the release; 1.3.0 typed the same sentences
and was scored by the same harness (`--as-given`). The wrong-change target is missed by a little. Of the 337
correct words 1.4.0 changed there, 139 are misspellings in the reference sentences themselves that it corrected
(`dont`, `importannce`), and 174 are two names in two sentences the file repeats (`dayne`, `scotty`); without
the reference misspellings the figure would be about 0.89. On the development sentences held apart from
learning, which repeat nothing, 1.4.0 scores 79.3% / 19.9% / 0.56 / 0.014%.

How the third row is worked out: people leave about 20 mistakes in every 1,000 words they type (20.2 in this
dataset). A wrong change is a mistake turned into a different wrong word, a correct word changed, or a word
added or split (charged to the mistake when the sentence has one, once). The figure is only given when the
run holds both kinds of sentence. The benchmark file holds as many sentences with a mistake as without, but in real typing only
about an eighth of correct words (12.6%) sit in a sentence that has a mistake, and those are damaged more often.
So the rates are weighed back to what a person would meet: today 0.70 wrong changes to mistakes and 1.08 to
correct words, per 1,000 words. `--mistakes-per-1000` and `--correct-words-beside-a-mistake` change the two
weights. The fourth row is the plain rate over the file as it is mixed, kept so it can be compared with earlier
releases.

What is known about the targets so far:

- **Not-a-word mistakes.** For about 4% of them the word that was meant is not in the dictionary (names such as
  `sanaa`), and about 6.6% are the right word with a punctuation key hit beside it (`up/`), which is left alone
  on purpose. Neither can count as fixed, so the scorecard leaves both out of the first row and prints the figure
  over all of them beside it. Counted over all of them the ceiling is about 89%, which is why the target was
  moved from 90% of all to 85% of those that can be fixed (December 2026).
- **Real-word mistakes.** These are 28% of all mistakes. Counts of neighbouring words fix 10% of them; the rest
  mostly turn on the meaning of the sentence. In a hand-read sample about 37% of them are still good English as
  typed, so no reader of the sentence can tell; a 7B language model reading the whole sentence fixed 43% at about
  30 times the wrong changes. The target was moved from 50% to 25 to 30% (December 2026). The app's small
  sentence model fixes 19.9% on held-apart sentences.
- **Speed.** The target was "no slower" until December 2026; the sentence model took the average from 63 to
  83 µs, still far below anything a person notices, so the target is now that it is never noticeable, and
  anything that comes near a millisecond is flagged.
- **Damage.** Most of it on this data is a dozen names and informal words that the sentence pool repeats
  thousands of times (`zou`, `swayne`, `yall`, `oughta`, `milly`). The number is honest, but it moves in steps.

### Compared with the spelling checker that comes with macOS

`scripts/apple-baseline.swift` passes the same sentences through `NSSpellChecker`, word by word as each would be
checked when the space after it is typed, and `sandalphon-eval --real FILE --as-given` scores what comes out on
the same scorecard. On the development sentences held apart from learning (macOS 27.2, English):

| | This engine | macOS, its own correction | macOS, first guess for every word it flags |
|---|---|---|---|
| Mistakes that are not words, fixed | 70.4% | 63.6% | 72.5% |
| Mistakes that are real words, fixed | 15.6% | 2.6% | 3.6% |
| Wrong changes per 1,000 words typed | 0.56 | 3.34 | 5.81 |
| Correctly typed words damaged | 0.013% | 0.142% | 0.419% |

The last column is not something macOS does by itself: it shows what taking its top suggestion every time would
cost. This is the public programming interface; the correction built into Apple's own text fields may differ.

A general language model is the other reference point. Qwen2.5 7B Instruct (4-bit, run on the Mac itself, told
to fix typing mistakes and change nothing else) on 2,000 of the same sentences fixed 82.8% of the mistakes that
are not words and 43.0% of those that are real words. It also made 15.6 wrong changes per 1,000 words and damaged
1.2% of correct words, where this engine on those sentences made 0.5 and damaged 0.02%. So a model that reads
the whole sentence still stays under both targets for fixes, at a cost in wrong changes no one would accept from
autocorrect.

## Development check for names and real-word slips

Compared with `ba38cd3` on the same 80,000 development examples, using `--judge Data`.
Each sentence starts a fresh session with learning off. The new run used eight 10,000-line
parts with `--write`, concatenated in order and scored with `--as-given --diagnose`.
The held-out release file was left untouched.

| Measure | Before | After |
|---|---:|---:|
| Fixable non-word mistakes fixed | 79.6% | 79.5% |
| Real-word mistakes fixed | 19.5% | 21.4% |
| Wrong changes per 1,000 words | 1.14 | 0.93 |
| Correct words damaged | 348 | 270 |
| Unfamiliar lowercase names changed, out of 400 | 49 | 29 |
| Capitalised names changed at sentence start, out of 400 | 44 | 25 |
| Rare words changed, out of 2,730 | 164 | 164 |

One repeated name accounts for 81 avoided changes. On the 31,649 development sentences
held apart from learning, wrong changes stayed at 0.56 per 1,000 and real-word fixes rose
from 19.9% to 21.8%. Some legitimate names also occur as misspellings, so the name
check costs a few fixes. The spelling alternatives are still offered.

The five largest groups of remaining misses account for these shares of all 47,096 mistakes.
The ranking here is the spelling search before the sentence decision.

| Reason | Share | Typed → intended |
|---|---:|---|
| Real word, intended spelling ranked first | 11.2% | you → your |
| Non-word, intended spelling absent from search | 7.7% | t → to |
| Non-word, first choice left unapplied | 5.8% | le → let |
| Real word, intended spelling absent from search | 5.7% | the → that |
| Real word, intended spelling ranked lower | 4.3% | is → if |

The largest groups by kind were one wrong letter (4,694), several slips (4,565) and
an extra letter (4,435). The biggest opportunity remains deciding when the leading
alternative to a real word fits the sentence well enough to apply.

## Sentences of your own (`SANDALPHON_HELDOUT`)

Any plain-text file, one sentence per line, that the language model was not built from. It is used for the
tests that plant slips in correct text: typing without looking, the look-back pass and confusable words.
