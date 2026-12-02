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
here, so **neither the data nor anything derived from it is in this repository**. To run the benchmark:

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

## The release scorecard

What "ready" means. `sandalphon-eval --real` prints it at the end of every run. Every change to the engine
reports it on the development half; a release reports it on the half kept unseen.

| | Target | 1.3.0 plus later fixes (development half) |
|---|---|---|
| Mistakes that are not words (`teh`, `wokrrd`), fixed | about 90% | 64.9% |
| Mistakes that are real words (`form` for `from`), fixed | about 50% | 9.1% |
| Wrong changes per 1,000 words typed | 1 or fewer | 2.36 |
| Correctly typed words damaged | 0.14% or less | 0.161% |
| Engine time per key | no slower | 82 µs |
| Visible glitches in real apps | none | not yet measured |

How the third row is worked out: people leave about 20 mistakes in every 1,000 words they type (20.2 in this
dataset). A wrong change is either a mistake turned into a different wrong word, or a correct word changed. The
benchmark file holds as many sentences with a mistake as without, so the two rates are weighed back to what a
person would meet: today 0.78 wrong changes to mistakes and 1.58 to correct words, per 1,000 words.

What is known about the targets so far:

- **Not-a-word mistakes.** 4% of them are words the dictionary does not hold (names such as `sanaa`), so the
  ceiling on this data is about 96%.
- **Real-word mistakes.** These are 28% of all mistakes and need the meaning of the sentence, which counts of
  neighbouring words do not carry. This is the row that needs a different kind of model.
- **Damage.** Most of it on this data is a dozen names and informal words that the sentence pool repeats
  thousands of times (`zou`, `swayne`, `yall`, `oughta`, `milly`). The number is honest, but it moves in steps.

## Sentences of your own (`SANDALPHON_HELDOUT`)

Any plain-text file, one sentence per line, that the language model was not built from. It is used for the
tests that plant slips in correct text: typing without looking, the look-back pass and confusable words.
