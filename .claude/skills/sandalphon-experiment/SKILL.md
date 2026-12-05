---
name: sandalphon-experiment
description: The loop for changing the Sandalphon correction engine on the engine-next branch - hypothesis, change, real-typing benchmark, keep or revert, log. Use for any change to Sources/TypeEngine or Data that is meant to move accuracy.
---

# One engine experiment

The benchmark decides, not opinion and not review rounds. A change is kept only if the scorecard says so.

## The loop
1. **Say what you expect.** One sentence: which kind of mistake, which scorecard row, roughly how much. Find the kind first with the `sandalphon-diagnose-misses` skill; do not start from a single example word.
2. **Make the smallest change** on `engine-next`. Put a new constant behind an environment variable while you sweep it, and remove the variable before you commit.
3. **Measure** on the development file:
   ```
   swift build -c release --product sandalphon-eval
   .build/release/sandalphon-eval Data --real PATH/bench-dev.tsv
   ```
   Do not build while a measurement is running: the binary is replaced under it and the numbers are stale.
4. **Gate.** Against the last line of `bench/log.tsv`:
   - wrong changes per 1,000 words: the same or lower;
   - correct words damaged: 0.14% or lower;
   - time per key: never noticeable. Report it every time and flag anything that comes near 1,000 µs (a few
     µs between runs is noise; compare alternating runs);
   - valid words that are not in the dictionary: `sandalphon-eval Data --unknown LIST` on a list of rare valid words and a list of lowercase first names must not change more of them than before. The typing data holds few rare words, so it cannot see this harm; a looser threshold once gained a point there while changing 40% more rare words.
   - `swift test` passes.
   A change that only raises "fixed" by raising wrong changes is not kept.
5. **Keep or revert.** Kept: add a test for the behaviour, append a line to `bench/log.tsv` (commit, what changed, the four numbers, µs per key), commit, push. Not kept: `git checkout` the files and write one line in the commit log or notes saying what was tried and why it lost, so nobody tries it again.

## Reading `--real` output
- `real typing: N mistakes fixed A% wrong B% left C%; correctly typed words: M, damaged D` is the summary. "wrong" is a mistake turned into a different wrong word; "damaged" is a correct word changed.
- The scorecard block follows. "Mistakes that are not words" and "that are real words" split the mistakes by what was typed. "Wrong changes per 1,000 words" weighs the rates back to ordinary typing (about 20 mistakes per 1,000 words) and prints `n/a` if the run did not hold both kinds of sentence.
- `--verbose` lists the most frequent wrong, left and damaged words. `--diagnose` says why each remaining mistake was not fixed.
- `--explain WORD [previous words]` shows the candidates and their scores for one word; `--type "text"` types a line through a whole session.

## Which data is for what
- The real-typing files are made by `scripts/prepare_real_typing.py` from a research dataset that is not in the repository and must never be committed, quoted in a commit, or pasted into a report. Aggregate numbers and single word pairs are fine.
- Learn parameters on the learning split, choose thresholds on the tuning split or the development file, and **never run anything on the test file** except the one measurement for a release.
- `scripts/benchmark.sh` runs the older synthetic and spelling-list benchmarks. Use it once before a release to catch a regression; it is too kind to steer by.

## Learned parts
`Data/decision.txt` is learned from the development file (`scripts/learn_decision.py`), so the whole-file numbers flatter it. For any change that learns from the data, split the file by sentence as that script does, and judge on the sentences held apart; log both.

## What the remaining misses are (so you do not chase the unreachable)
On sentences held apart from learning, about 47% of mistakes are left. Roughly: 23 points are real words (mostly grammar: `you`/`your`, singular/plural, tense), 8.5 are non-words whose right word is ranked first but is a rare word or name, 8.4 are "not found" of which most are artefacts (a `/` typed for the full stop at the end of a word, single letters), 2.6 have an intended word outside the dictionary. `--diagnose --verbose` prints examples for each.

## Traps met so far
- A rule that fixes the example in front of you usually changes valid words nobody thought of (names, laughter such as `ahaha`, identifiers such as `stderr`, rare words). Before keeping it, run `--unknown` on a list of names and of rare valid words and compare the count with the baseline.
- A capitalised word that is not in the dictionary is a name before it is a slip.
- Look-back (`reconsider`) and first-typing (`decide`) are separate paths; a guard added to one is usually needed in the other.
- An expression that compiles locally can time out the type checker in CI. Keep long boolean chains split.
- The numbers a model predicts offline (evidence file, Python) are larger than what the whole typing session then shows, because look-back already catches some of the same cases. Only the `--real` run counts.
- A threshold just above a cliff (one repeated name in the data) looks free; step it back from the edge.
- Rule tweaks move the summary by tenths of a point. If the diagnosis shows the right word is already ranked first, the decision is the lever, not the search.

## More typing to learn from
`scripts/learning_file.py` takes every development sentence on the learning side (about 120,000 with a mistake,
five times `bench-dev.tsv`). It helped the non-word decision (`decision.txt`: +0.6 points, and the threshold could
come down to 0.9). It did not help the look-back decision: no gain, and it began changing two very common words
in unseen sentences that the data repeats a hundred times. Check `most often damaged` with `--verbose` after any
retraining: a single repeated sentence can hide behind an average.

## The sentence model (app only)
`Data/judge.mlpackage` reads the sentence and says how much a word looks typed for another; look-back asks it
only when the plain decision already gives the change 0.3 or more, and `lookback_sentence.txt` decides at 0.94.
- Measure with `--judge Data` on every `--real` run, or you are measuring the web demo's engine, not the app's.
  Runs take about ten times longer; start several thresholds in parallel, never build meanwhile.
- Slip candidates (`slips.txt`) are offered only where the model is. Without it they made look-back change
  `shop` to `ship` and `sis` to `is` in the tests for no gain on the scorecard.
- A threshold sweep without the floor showed cliffs (`an` to `and` x97 at 0.87): one repeated sentence. The floor
  removed them. Floor 0.5 with threshold 0.85 gave 22.9% at 0.59 wrong changes: more fixes, but over the gate.
- A larger model (ELECTRA-base) found about 40% more of these offline than the small one. Distilling it into the
  small one is the next lever; the recipe to retrain is in `Data/README.md`.
