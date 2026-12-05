#!/usr/bin/env python3
"""Learns Data/typed_for.txt: how often one real word is typed for another ("form" for "from", "no" for "now").

    sandalphon-eval Data --lookback-evidence LEARN.tsv evidence.tsv --with-words   # LEARN.tsv: scripts/learning_file.py
    python3 scripts/learn_typed_for.py evidence.tsv Data/typed_for.txt lookback-evidence.tsv
    python3 scripts/learn_decision.py lookback-evidence.tsv Data/lookback.txt

For every real word left as typed that has another word near it, the evidence says whether that other word was
the one meant. This counts, per pair of words, how often it was, and writes the log odds (pulled towards the
average for pairs seen little) and the log of the count, for pairs seen at least five times. Word pairs and two
numbers each: nothing else from the typing data.

The look-back decision then learns how far to trust these numbers. So that it does not learn from a count that
already contains the very sentence it is looking at, the third argument gets the evidence with the two columns
worked out afresh: for each third of the sentences, from the other two thirds only.
"""
import collections, math, sys

rows = [l.rstrip("\n").split("\t") for l in open(sys.argv[1])]
head, rows = rows[0], rows[1:]
odds_at, seen_at = head.index("typedFor"), head.index("typedForSeen")
back_at, back_seen_at = head.index("otherWay"), head.index("otherWaySeen")  # the same for the pair the other way round
STRENGTH, LEAST = 20.0, 5


def table(part):
    pos, tot = collections.Counter(), collections.Counter()
    for r in part:
        tot[(r[-2], r[-1])] += 1
        pos[(r[-2], r[-1])] += int(r[1])
    base = sum(pos.values()) / max(sum(tot.values()), 1)
    def look(pair):
        n = tot[pair]
        if n < LEAST: return math.log(base / (1 - base)), 0.0
        rate = (pos[pair] + STRENGTH * base) / (n + STRENGTH)
        return math.log(rate / (1 - rate)), math.log1p(min(n, 1000))
    return look, tot, base


look, tot, base = table(rows)
out = ["# Learned from real typing (136M Keystrokes dataset, Dhakal et al., CHI 2018, with the authors' permission):",
       "# for a real word that was typed and another real word near it, the log odds that the other was meant, and",
       "# the log of how often the pair was seen. Made by scripts/learn_typed_for.py; read by Engine.swift.",
       f"base {math.log(base / (1 - base)):.4f}"]
for pair in sorted(p for p, n in tot.items() if n >= LEAST):
    out.append("%s %s %.4f %.4f" % (pair + look(pair)))
open(sys.argv[2], "w").write("\n".join(out) + "\n")

fold = lambda r: (int(r[0]) % 10) // 2 % 3
others = [table([r for r in rows if fold(r) != k])[0] for k in range(3)]
with open(sys.argv[3], "w") as f:  # in the order the cases came, so other numbers can be set beside them
    f.write("\t".join(head[:-4]) + "\n")
    for r in rows:
        look = others[fold(r)]
        r[odds_at], r[seen_at] = ("%.4f" % v for v in look((r[-2], r[-1])))
        r[back_at], r[back_seen_at] = ("%.4f" % v for v in look((r[-1], r[-2])))
        f.write("\t".join(r[:-4]) + "\n")
print(f"{len(out) - 4} pairs of words from {len(rows)} cases")
