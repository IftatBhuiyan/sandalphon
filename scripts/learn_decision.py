#!/usr/bin/env python3
"""Learns Data/decision.txt: how likely the engine's best correction of a word that is not a word is right.

    sandalphon-eval Data --evidence REAL_TYPING.tsv evidence.tsv      # what the engine knows, one line per word
    python3 scripts/learn_decision.py evidence.tsv Data/decision.txt  # needs scikit-learn and numpy

REAL_TYPING.tsv is a development file made by scripts/prepare_real_typing.py (never the test file). Sentences
are split by a hash of their text: six tenths are learned from, the rest are for choosing thresholds and for
checking, with `sandalphon-eval --real` on those lines only, that the result holds on sentences it never saw.

decision.txt is learned from every development sentence on the learning side (scripts/learning_file.py, about
120,000 typed with a mistake): five times what bench-dev.tsv holds, which fixed 0.6 points more and let the
threshold come down. lookback.txt is learned from bench-dev.tsv alone: with the larger file it gained nothing
and began changing two very common words in sentences it had not seen.
The output holds tree thresholds and leaf values and nothing from the typing data itself.
"""
import sys
import numpy as np
from sklearn.ensemble import HistGradientBoostingClassifier

rows = [l.rstrip("\n").split("\t") for l in open(sys.argv[1])]
names, d = rows[0][4:], np.array(rows[1:], dtype=float)
sentence, right, X = d[:, 0], d[:, 1], d[:, 4:]
learn = sentence % 10 < 6
model = HistGradientBoostingClassifier(max_depth=4, max_iter=200, learning_rate=0.08, early_stopping=False,
                                       random_state=1).fit(X[learn], right[learn])
out = ["# Learned from real typing (136M Keystrokes dataset, Dhakal et al., CHI 2018, with the authors' permission):",
       "# how likely the best correction of a word that is not a word is the word that was meant. Thresholds and",
       "# weights only. Made by scripts/learn_decision.py; read by Sources/TypeEngine/AcceptModel.swift.",
       "features " + " ".join(names), f"base {float(model._baseline_prediction.ravel()[0]):.6f}"]
for (tree,) in model._predictors:
    out.append(" ".join(f"L{n['value']:.5f}" if n["is_leaf"] else
                        f"{n['feature_idx']}:{n['num_threshold']:.6g}:{n['left']}:{n['right']}" for n in tree.nodes))
open(sys.argv[2], "w").write("\n".join(out) + "\n")
print(f"{len(model._predictors)} trees from {int(learn.sum())} words; held apart: {int((~learn).sum())}")
