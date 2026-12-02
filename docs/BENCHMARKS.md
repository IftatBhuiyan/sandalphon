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
here, so **no sentence, keystroke log or per-sentence file from it is in this repository**. The one thing
derived from it that is here is `Data/rhythm.txt`: ten aggregate numbers, shipped with the authors' permission
(see [Typing rhythm](#typing-rhythm---real-timed) below). To run the benchmark:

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

## Typing rhythm (`--real-timed`)

The same dataset records when every key went down, and that says something the letters do not.

1. `python3 scripts/extract_typing_rhythm.py Keystrokes.zip OUT_DIR OUT_DIR/timed` (after step 2 above). It keeps
   the sentences typed with no Backspace whose words line up with the sentence asked for (685,000 of 2.5
   million), with the time between keys, and splits them by sentence: `learn.tsv` (60% of the development
   sentences), `tune.tsv` (40%) and `test.tsv` (the unseen half of the split above, not looked at).
2. `python3 scripts/typing_rhythm_stats.py OUT_DIR/timed/learn.tsv Data` prints the measurements below;
   `--table` prints `Data/rhythm.txt`.
3. `sandalphon-eval Data --real-timed OUT_DIR/timed/tune.tsv` types each line as `--real` does, passing along
   each key's gap as a ratio to the typist's median gap in that sentence. `--no-timing` drops the gaps and gives
   exactly what `--real` gives on the same lines; `--running-median` works the ratio out as the app has to, from
   the gaps seen so far.

**What the rhythm shows** (203,857 sentences, 23,873 mistakes; a gap is the time since the key before, as a ratio
to the typist's median; "ordinary" is every letter after the first in a correctly typed word):

| the gap before… | n | under 0.35 | 0.85 to 1.5 | over 1.5 | over 2.5 |
|---|---|---|---|---|---|
| an ordinary key | 4,269,147 | 1.2% | 47.6% | 15.2% | 4.1% |
| the second of two swapped letters | 2,207 | 15.2% | 30.1% | 11.0% | 3.9% |
| a stray extra letter | 3,590 | 5.1% (12.7% for the smaller of the gaps either side) | 39.7% | 30.1% | 13.9% |
| a doubled letter | 912 | 12.6% | 26.8% | 15.0% | 8.0% |
| one wrong letter | 5,732 | 0.8% | 45.7% | 27.6% | 10.7% |
| the key after a missing letter | 6,021 | 0.3% | 41.4% | 44.1% | 17.4% |
| any single slip that left a real word | 5,181 | 1.4% | 47.3% | 22.1% | 7.2% |

Two keys struck almost together are twelve times as likely to be a swap as an ordinary key is, and a pause is
three to four times as likely to span a missing letter. Only the second turned out to be worth using. Swaps and
doubled letters are fixed four times in five already, and making them, or a stray key, cheaper after a short gap
fixed next to nothing more while changing a few more words wrongly; a pause before a wrong letter is as common
inside an unfamiliar name typed correctly, and discounting it damaged those. A pause where a letter is missing is both common (most
missing letters have one) and specific about where the letter goes.

**Result** on `tune.tsv` (135,541 sentences, 16,511 mistakes, 917,333 correctly typed words):

| | fixed | changed to the wrong word | left | correct words damaged | sentences with a mistake that came out right | µs per key |
|---|---|---|---|---|---|---|
| without timing | 48.7% | 3.7% (611) | 47.6% | 523 | 45.3% | 48.2 |
| with timing | 49.8% | 3.6% (588) | 46.6% | 523 | 46.3% | 49.1 |
| with timing, median of the gaps so far | 49.5% | 3.6% | 46.9% | 523 | 45.9% | 49.0 |

| mistake | n | fixed without | fixed with |
|---|---|---|---|
| letter missing | 2,180 | 65.7% | 71.3% |
| last letter missing | 1,678 | 25.6% | 27.9% |
| one of a double letter missing | 352 | 67.0% | 68.5% |
| several slips | 1,805 | 13.0% | 14.2% |
| what was typed is not a word | 11,614 | 64.8% | 66.0% |
| what was typed is a word | 4,897 | 10.6% | 11.4% |

The other kinds move by 0.2 points or less. (Time per key is from 8,000 of the sentences run on their own; the
search for candidates is untouched, and the extra is the second costing of a few of them.) The table was learned from `learn.tsv` and the two strengths were
set on `tune.tsv`, so this is a development result, not a held-out one; `test.tsv` has not been used. The gain
is smaller with the running median because each sentence here is typed cold, and the first eight gaps of a
sentence have no ratio; ordinary typing runs longer.

## Sentences of your own (`SANDALPHON_HELDOUT`)

Any plain-text file, one sentence per line, that the language model was not built from. It is used for the
tests that plant slips in correct text: typing without looking, the look-back pass and confusable words.
