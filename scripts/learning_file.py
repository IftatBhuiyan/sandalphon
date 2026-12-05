#!/usr/bin/env python3
"""Writes the sentences the learned decisions are trained on (scripts/learn_decision.py).

    python3 scripts/learning_file.py OUT_DIR/final-dev.tsv learn.tsv

Takes the development half of the real typing (scripts/prepare_real_typing.py; never the test half), keeps the six
tenths of its sentences that are learned from (the same split by sentence text as learn_decision.py and
sandalphon-eval --evidence), and writes every one typed with a mistake followed by as many typed without.
The output holds text from the typing data: keep it outside the repository.
"""
import random, sys

random.seed(11)
wrong, right = [], []
for line in open(sys.argv[1]):
    p = line.rstrip("\n").split("\t")
    if len(p) != 2: continue
    h = 5381
    for b in p[0].lower().encode(): h = ((h * 33) & 0xFFFFFFFFFFFFFFFF) ^ b
    if (h % 1000) % 10 >= 6: continue
    (wrong if p[0] != p[1] else right).append(line)
random.shuffle(right)
open(sys.argv[2], "w").writelines(wrong + right[:len(wrong)])
print(f"{len(wrong)} sentences typed with a mistake, and as many without")
