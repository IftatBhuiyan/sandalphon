#!/usr/bin/env python3
"""Build the list of unfamiliar names to leave as typed, from WikiText-103."""
from collections import Counter
from pathlib import Path
import sys

data = Path(__file__).resolve().parents[1] / "Data"
known = set()
for source in ("unigrams", "wordlist", "modern", "extra"):
    with (data / (source + ".txt")).open(encoding="utf-8-sig") as f:
        known.update(line.split()[0] for line in f if line.strip() and not line.startswith("#"))

# A name can also be an everyday typo. Leave a single dropped key from a
# common word ("pease", "weeknd") to the ordinary spelling decision.
with (data / "conv_vocab.txt").open(encoding="utf-8") as f:
    for line in f:
        word, count = line.split()
        if int(count) >= 1000:
            known.update(word[:i] + word[i + 1:] for i in range(len(word)))

counts = Counter()
with open(sys.argv[1], encoding="utf-8") as f:
    for line in f:
        counts.update(line.split()[1:])  # Initial capitals say little at sentence start.

with (data / "names.txt").open("w", encoding="utf-8") as out:
    for name in sorted(w for w, n in counts.items() if n >= 10):
        if not (5 <= len(name) <= 24 and name.isascii() and name.isalpha() and name.istitle()):
            continue
        lower = name.lower()
        if lower not in known and counts[name] >= 9 * counts[lower]:
            print(lower, file=out)
