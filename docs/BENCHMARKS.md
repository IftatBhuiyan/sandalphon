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

1. Download `Keystrokes.zip` (1.5 GB) from the page above.
2. Turn it into lines of `what was meant<TAB>what was typed`, the same number of words on each side, keeping
   only sentences made of ordinary words. Shuffle them and split them in two: one half to develop against, one
   half kept unseen for reporting.
3. `SANDALPHON_REAL=/path/to/file.tsv scripts/benchmark.sh`, or
   `sandalphon-eval Data --real /path/to/file.tsv [--limit N] [--verbose]`.

Each line is typed through a whole session, with corrections and the look-back pass, and the result is compared
word by word with what was meant. The report breaks mistakes down by kind, by word length and by whether what
was typed is itself a word, and counts correctly typed words that were changed.

What it does not cover: the sentences come from a fixed pool (mostly business email and news), people were
copying rather than composing, and mistakes that add or drop a space are left out because the words no longer
line up.

## Sentences of your own (`SANDALPHON_HELDOUT`)

Any plain-text file, one sentence per line, that the language model was not built from. It is used for the
tests that plant slips in correct text: typing without looking, the look-back pass and confusable words.
