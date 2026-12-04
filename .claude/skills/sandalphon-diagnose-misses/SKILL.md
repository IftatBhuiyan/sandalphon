---
name: sandalphon-diagnose-misses
description: Sort the typing mistakes Sandalphon does not fix into why - right word never found, found but ranked lower, ranked first but not applied, or the typed word is itself a word - by kind and length. Use before choosing what to work on in the engine, and after a change to see what moved.
---

# Why are the remaining mistakes not fixed?

Mechanical: run one command, copy the numbers into a table. No judgement needed until the last step.

## Run
```
swift build -c release --product sandalphon-eval
.build/release/sandalphon-eval Data --real PATH/bench-dev.tsv --diagnose > diagnosis.txt
```
(`PATH/bench-dev.tsv` is the development file of real typing; it is not in the repository. Never use the test file.)

## Read
After the usual tables comes `mistakes not fixed, by why:`. The first group, `all`, is the whole picture; the groups after it repeat it per kind of mistake and per word length. Every percentage is a share of **all** mistakes, so the lines can be added up.

| Line | Meaning | What would fix it |
|---|---|---|
| typed is a word; meant ranked 1st | A real word was typed (`form` for `from`); the search already puts the right word first | a better decision about when to swap a real word (context, a sentence model) |
| typed is a word; meant ranked lower / not found | same, but the right word is not first or not near | ranking, or wider candidates for real words |
| found, ranked 1st, not applied | Not a word; the right word is first but a guard holds the change back | the accept decision (margins, limits) |
| found, ranked 2nd-3rd / 4th or lower | Not a word; another word outranks the right one | ranking |
| not found by the search | The right word is too far away for the search | candidate generation (more slips, missing spaces, keys next to letters) |
| meant is not in the dictionary | Out of reach by design | word list coverage |
| ... [changed to another word] | The same, and the engine also made a wrong change | these count against wrong changes |

## Report
One table for `all`, then the three largest groups by kind. For each of the top five lines give the share and one or two example word pairs from `--verbose` (word pairs only, never a sentence from the data). End with the single biggest opportunity in one sentence. Do not propose a rule from one example.

## Compare with another corrector
The reasons above only see this engine. A second corrector shows what it never tries.
```
.build/release/sandalphon-eval Data --real FILE --write ours.tsv        # meant, typed, what came out
swiftc -O scripts/apple-baseline.swift -o apple-baseline && ./apple-baseline correction < FILE > apple.tsv
.build/release/sandalphon-eval Data --real apple.tsv --as-given         # the same scorecard for the other corrector
```
Then list, word by word, the mistakes the other one fixes and this one leaves, and group them before reading any
(typed with a capital, punctuation key inside, British spelling, length). That is how the two largest gaps of
December 2026 were found: capitalised words were never corrected mid-sentence, and a comma hit for the apostrophe.
`--explain WORD context…` then shows the learned decision's probability, its evidence and what the engine does.

Things that look like misses and are not:
- 6.7% of non-word mistakes are the right word with a stray punctuation key beside it (`up/` where the full stop
  was missed; the data strips the full stop from what was meant). The scorecard prints the share.
- British spellings count as mistakes because the sentences were American.
- A word is often fixed in one context and left in another: explain it with the words that came before it.
