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
lower to match, and so is the limit for changing a word of four to seven letters outright (0.9 instead of 0.96). Costs for stray letters are learned as well (`--extra`) but did worse than the hand-set ones
and are left out.

## Sentences of your own (`SANDALPHON_HELDOUT`)

Any plain-text file, one sentence per line, that the language model was not built from. It is used for the
tests that plant slips in correct text: typing without looking, the look-back pass and confusable words.
