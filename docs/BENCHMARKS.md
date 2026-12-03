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
benchmark files made from them. Two things derived from it are here, both aggregate numbers included with the
authors' permission: `Data/typing_costs.txt`, statistics of how often one letter is hit for another and the like
(see "The costs of typing mistakes" below), and `Data/rhythm.txt`, ten numbers about the time between keys (see
[Typing rhythm](#typing-rhythm---real-timed) below). To run the benchmark:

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

**Result** on `tune.tsv` (135,541 sentences, 16,511 mistakes, 917,333 correctly typed words), with the engine of
`engine-next` at e165a52 (learned key costs and the learned decisions):

| | fixed | changed to the wrong word | left | correct words damaged | sentences with a mistake that came out right | wrong changes per 1,000 words | µs per key |
|---|---|---|---|---|---|---|---|
| without timing | 51.5% | 2.6% | 45.9% | 16 | 48.2% | 0.54 | 54.9 |
| with timing | 51.7% | 2.8% | 45.5% | 21 | 48.3% | 0.59 | 57.9 |
| with timing, median of the gaps so far | 51.5% | 2.6% | 45.9% | 23 | 48.1% | 0.56 | 56.9 |

| mistake | n | fixed without | fixed with |
|---|---|---|---|
| letter missing | 2,180 | 76.3% | 78.4% |
| last letter missing | 1,678 | 29.0% | 31.4% |
| one of a double letter missing | 352 | 69.6% | 69.0% |
| several slips | 1,805 | 15.6% | 17.1% |
| what was typed is not a word | 11,614 | 66.7% | 66.8% |
| what was typed is a word | 4,897 | 15.6% | 15.8% |

Before the learned key costs the same table gave 0.8 points more fixed and fewer wrong changes; the learned costs
already make a left-out letter about half as dear, and most of what a pause added is now found without it. What
is left is about as many new wrong changes as new fixes. Lowering the two strengths to 1 gives 51.9% to 52.0%
fixed and 0.58 wrong changes per 1,000 words, still no clear gain, so they are left as they were. (Time per key
is from 8,000 of the sentences, three alternating runs, the median shown; runs vary by about 10%.) The table was
learned from `learn.tsv` and the strengths set on `tune.tsv`, so this is a development result, not a held-out
one; `test.tsv` has not been used.

## The release scorecard

What "ready" means. `sandalphon-eval --real` prints it at the end of every run. Every change to the engine
reports it on the development half; a release reports it on the half kept unseen.

| | Target | 1.3.0 plus later fixes (development half) |
|---|---|---|
| Mistakes that are not words (`teh`, `wokrrd`), fixed | about 90% | 65.2% |
| Mistakes that are real words (`form` for `from`), fixed | about 50% | 9.9% |
| Wrong changes per 1,000 words typed | 1 or fewer | 1.78 |
| Correctly typed words damaged | 0.14% or less | 0.103% |
| Engine time per key | no slower | 64 to 82 µs between runs on the same Mac |
| Visible glitches in real apps | none | not yet measured |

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

- **Not-a-word mistakes.** For 4% of them the word that was meant is not in the dictionary (names such as
  `sanaa`). That is a measure of coverage, not a limit: the engine already leaves most such words alone.
- **Real-word mistakes.** These are 28% of all mistakes. Counts of neighbouring words fix 10% of them; the rest
  mostly turn on the meaning of the sentence. Whether a model that reads the whole sentence reaches 50% is not
  yet measured.
- **Damage.** Most of it on this data is a dozen names and informal words that the sentence pool repeats
  thousands of times (`zou`, `swayne`, `yall`, `oughta`, `milly`). The number is honest, but it moves in steps.

## Sentences of your own (`SANDALPHON_HELDOUT`)

Any plain-text file, one sentence per line, that the language model was not built from. It is used for the
tests that plant slips in correct text: typing without looking, the look-back pass and confusable words.
