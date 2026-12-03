#!/usr/bin/env python3
"""Packs the raw n-gram counts from build_ngrams.py into the files the app loads.

  python3 scripts/build_model.py COUNTS_DIR Data [min_bigram=10] [min_trigram=15] [words=0]

Pairs and triples seen fewer than min_bigram and min_trigram times are left out. If `words` is given, every
count that is kept is then rescaled so that the word counts add up to it: a model counted from 3 billion words
can be written on the scale of one counted from 126 million, which the engine's thresholds were tuned on.

Writes Data/conv_vocab.txt ("word count" per line, line number = id; id 0 is the sentence start),
Data/conv2.bin (u32 a, b, count; grouped by a, most frequent first) and
Data/conv3.bin (u32 a, b, c, count; grouped by a,b, most frequent first).
Every word a kept pair or triple uses keeps its row (with a count of at least 1), and the script stops with an
error, writing nothing, if any pair or triple would point at a word that is not in conv_vocab.txt. The three files
are written under temporary names, checked, and moved into place together: a failed run leaves the old ones.
"""
import array, os, struct, sys
src, out = sys.argv[1], sys.argv[2]
min2 = int(sys.argv[3]) if len(sys.argv) > 3 else 10
min3 = int(sys.argv[4]) if len(sys.argv) > 4 else 15
words = float(sys.argv[5]) if len(sys.argv) > 5 else 0
ids = {"<s>": 0}
vocab = [["<s>", 0]]
for line in open(os.path.join(src, "uni.txt")):
    w, c = line.split()
    ids[w] = len(vocab); vocab.append([w, int(c)])
bi = []
def word_id(w, line):
    if w not in ids: sys.exit(f"build_model: {line.strip()!r} uses {w!r}, which is not in uni.txt")
    return ids[w]

for line in open(os.path.join(src, "bi.txt")):
    a, b, c = line.split(); c = int(c)
    if a == "<s>": vocab[0][1] += c
    if c >= min2: bi.append((word_id(a, line), -c, word_id(b, line)))
bi.sort()
tri = []
for line in open(os.path.join(src, "tri.txt")):
    a, b, c, n = line.split(); n = int(n)
    if n >= min3: tri.append((word_id(a, line), word_id(b, line), -n, word_id(c, line)))
tri.sort()
used = max([0] + [max(a, b) for a, _, b in bi] + [max(a, b, c) for a, b, _, c in tri])
if words:
    scale = words / sum(c for _, c in vocab[1:])
    # A word too rare to count on the new scale is dropped from the end, unless a kept pair or triple uses it
    # (or a word after it): those rows keep a count of 1.
    vocab = [[w, max(1, round(c * scale)) if i <= used else round(c * scale)] for i, (w, c) in enumerate(vocab)]
    while len(vocab) > used + 1 and vocab[-1][1] == 0: vocab.pop()
    bi = [(a, -max(1, round(-c * scale)), b) for a, c, b in bi]
    tri = [(a, b, -max(1, round(-n * scale)), c) for a, b, n, c in tri]
if used >= len(vocab):
    sys.exit(f"build_model: a pair or triple uses word id {used}, but conv_vocab.txt would have only {len(vocab)} rows")
# The three files only work together, so they are written under temporary names, read back and checked, and only
# then moved into place; on any failure the files already in `out` are left as they were.
NAMES = ("conv_vocab.txt", "conv2.bin", "conv3.bin")
tmp = {n: os.path.join(out, f".{n}.tmp") for n in NAMES}
final = {n: os.path.join(out, n) for n in NAMES}


def check():
    rows = sum(1 for _ in open(tmp["conv_vocab.txt"]))
    for n, width, items in (("conv2.bin", 3, len(bi)), ("conv3.bin", 4, len(tri))):
        a = array.array("I")
        with open(tmp[n], "rb") as f: a.fromfile(f, os.path.getsize(tmp[n]) // 4)
        if len(a) != width * items or os.path.getsize(tmp[n]) != 4 * width * items:
            raise RuntimeError(f"{n} has {os.path.getsize(tmp[n])} bytes, expected {4 * width * items}")
        if any(max(a[i::width], default=0) >= rows for i in range(width - 1)):
            raise RuntimeError(f"{n} points past the {rows} rows of conv_vocab.txt")
    if rows != len(vocab): raise RuntimeError(f"conv_vocab.txt has {rows} rows, expected {len(vocab)}")
    for n in NAMES:
        if os.path.lexists(final[n]) and not os.path.isfile(final[n]): raise RuntimeError(f"{final[n]} is not a file")


# A run that was killed between the moves left the old files under their second names: put them back first, so
# the three files in place are always one consistent set.
for n in NAMES:
    if os.path.lexists(final[n] + ".old"): os.replace(final[n] + ".old", final[n])

saved = []
try:
    with open(tmp["conv_vocab.txt"], "w") as f:
        for w, c in vocab: f.write(f"{w} {c}\n")
    with open(tmp["conv2.bin"], "wb") as f:
        for a, c, b in bi: f.write(struct.pack("<III", a, b, -c))
    with open(tmp["conv3.bin"], "wb") as f:
        for a, b, n, c in tri: f.write(struct.pack("<IIII", a, b, c, -n))
    check()
    for n in NAMES:  # keep the old files under a second name until all three new ones are in place
        if os.path.exists(final[n]): os.link(final[n], final[n] + ".old"); saved.append(n)
    try:
        for n in NAMES: os.replace(tmp[n], final[n])
    except BaseException:
        for n in saved: os.replace(final[n] + ".old", final[n])
        for n in NAMES:
            if n not in saved and os.path.exists(final[n]) and not os.path.exists(tmp[n]): os.remove(final[n])
        raise
except BaseException as e:
    for n in NAMES:
        if os.path.lexists(tmp[n]): os.remove(tmp[n])
    sys.exit(f"build_model: failed, {out} left as it was: {e!r}")
finally:
    for n in saved:
        if os.path.lexists(final[n] + ".old"): os.remove(final[n] + ".old")
print(len(vocab), len(bi), len(tri))
