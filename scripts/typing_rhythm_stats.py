#!/usr/bin/env python3
"""Measures how the rhythm of typing differs between slips and ordinary keys, from the output of
scripts/extract_typing_rhythm.py, and prints the likelihood ratios the engine uses.

  python3 scripts/typing_rhythm_stats.py LEARN.tsv DATA_DIR [--table]

A gap is the time between one key going down and the next, as a ratio to the typist's median gap in that
sentence. For each kind of single slip the key that matters is:

  two letters swapped   the second key of the swapped pair (the gap between the two keys that changed places)
  extra letter          the stray key: the gap before it, the gap after it, and the smaller of the two
  one wrong letter      the wrong key
  letter missing        the key typed where the missing one should have been (the gap that spans the hole)

Ordinary keys are the letters after the first in words typed correctly. With --table it prints Data/rhythm.txt:
aggregate statistics only, nothing of any one sentence or typist.
"""
import collections, sys

path, data_dir = sys.argv[1], sys.argv[2]
words = set()
for name in ("unigrams.txt", "wordlist.txt", "extra.txt", "modern.txt"):
    for line in open(f"{data_dir}/{name}", encoding="utf-8-sig"):
        if line.strip() and not line.startswith("#"): words.add(line.split()[0].lower())

EDGES = [0.2, 0.35, 0.5, 0.7, 0.85, 1.15, 1.5, 2.0, 3.0]   # gap ratio bucket boundaries


def bucket(r):
    for i, e in enumerate(EDGES):
        if r < e: return i
    return len(EDGES)


def kind(x, y):
    """(kind, position in typed) for a single slip turning x (meant) into y (typed), or None."""
    if len(x) == len(y):
        d = [i for i in range(len(x)) if x[i] != y[i]]
        if len(d) == 1: return "one wrong letter", d[0]
        if len(d) == 2 and d[1] == d[0] + 1 and x[d[0]] == y[d[1]] and x[d[1]] == y[d[0]]: return "two letters swapped", d[1]
    if len(y) + 1 == len(x):
        for k in range(len(x)):
            if x[:k] + x[k + 1:] == y:
                # the last place the hole can be, so a dropped double letter is placed after its twin
                while k + 1 < len(x) and x[:k + 1] + x[k + 2:] == y: k += 1
                return ("one of a double letter missing" if (k > 0 and x[k] == x[k - 1]) else "letter missing"), k
    if len(y) == len(x) + 1:
        for k in range(len(y)):
            if y[:k] + y[k + 1:] == x:
                while k + 1 < len(y) and y[:k + 1] + y[k + 2:] == x: k += 1
                return ("letter doubled" if (k > 0 and y[k] == y[k - 1]) else "extra letter"), k
    return None


class Feature:
    """Histograms of one number for every class of key."""
    def __init__(self): self.h = collections.defaultdict(lambda: [0] * 601)
    def add(self, cls, r): self.h[cls][min(int(r * 100), 600)] += 1
    def share(self, cls, lo, hi):
        h = self.h[cls]; n = sum(h)
        return sum(h[int(lo * 100):int(hi * 100)]) / n if n else 0.0
    def auc(self, cls, base="ordinary key"):
        """Chance that a key of this class has a smaller value than an ordinary key (0.5 = no difference)."""
        a, b = self.h[cls], self.h[base]; na, nb = sum(a), sum(b)
        if not na or not nb: return 0.5
        below = 0; total = 0.0
        for v in range(601):
            total += b[v] * (below + a[v] / 2); below += a[v]
        return total / (na * nb)


gap, after, least, hold, most, pause = Feature(), Feature(), Feature(), Feature(), Feature(), Feature()
overlap = collections.defaultdict(lambda: [0, 0])
counts = collections.Counter()
for line in open(path):
    p = line.rstrip("\n").split("\t")
    if len(p) != 6: continue
    meant, typed, median = p[0].lower().split(), p[1].lower().split(), float(p[2])
    gaps = [[int(v) for v in w.split(",")] for w in p[3].split(" ")]
    holds = [[int(v) for v in w.split(",")] for w in p[4].split(" ")]
    overs = [[int(v) for v in w.split(",")] for w in p[5].split(" ")]
    flat = sorted(v for w in holds for v in w)
    hmedian = max(flat[len(flat) // 2], 1)
    counts["sentences"] += 1
    for k, (a, b) in enumerate(zip(meant, typed)):
        g, h, o = gaps[k], holds[k], overs[k]
        # The word's own pace: the median gap between its letters, when it has at least three such gaps.
        inner = sorted(v for v in g[1:len(b)] if v >= 0)
        pace = max(median, inner[len(inner) // 2]) if len(inner) >= 3 else median
        def note(cls, j):
            if j >= len(g) or g[j] < 0: return
            r = g[j] / median
            gap.add(cls, r)
            pause.add(cls, g[j] / pace)
            nxt = g[j + 1] / median if j + 1 < len(g) else None
            if nxt is not None:
                after.add(cls, nxt); least.add(cls, min(r, nxt)); most.add(cls, max(r, nxt))
            if j < len(h): hold.add(cls, h[j] / hmedian)
            overlap[cls][0] += 1; overlap[cls][1] += o[j] if j < len(o) else 0
        if a == b:
            counts["words typed right"] += 1
            for j in range(1, len(b)): note("ordinary key", j)
            note("first letter of a word", 0)
            if len(g) > len(b): note("space after a word", len(b))
            continue
        counts["mistakes"] += 1
        found = kind(a, b)
        if not found: counts["several slips"] += 1; continue
        name, j = found
        counts[name] += 1
        if j == 0: counts[name + " (at the first letter, left out below)"] += 1; continue
        note(name, j)
        if b in words: note(name + ", typed is a word", j)
        else: note(name + ", typed is not a word", j)
        if b in words: note("any single slip, typed is a word", j)

if "--table" in sys.argv:
    print("# How much more likely a letter is to be missing, given the gap across the place where it would be: the")
    print("# time between the keys either side of it going down, as a ratio to the typist's median gap. Columns: gap")
    print("# ratio below, then the likelihood ratio against an ordinary key. Generated by")
    print("# scripts/typing_rhythm_stats.py from the 136M Keystrokes dataset (Dhakal, Feit, Kristensson and")
    print("# Oulasvirta, Observations on Typing from 136 Million Keystrokes, CHI 2018): aggregate statistics only,")
    print("# used with the authors' permission.")
    for i in range(len(EDGES) + 1):
        lo, hi = ([0] + EDGES)[i], (EDGES + [6.01])[i]
        print(("inf" if i == len(EDGES) else f"{hi:g}") + f" {gap.share('letter missing', lo, hi) / gap.share('ordinary key', lo, hi):.3f}")
    sys.exit(0)

for key, value in counts.most_common(): print(f"{key}: {value}")
classes = ["ordinary key", "first letter of a word", "space after a word", "two letters swapped", "extra letter", "letter doubled",
           "one wrong letter", "letter missing", "one of a double letter missing", "any single slip, typed is a word"]
classes += [c for c in sorted(gap.h) if c not in classes]
for title, f in (("gap before the key", gap), ("gap before the key, as a ratio to the slower of the typist's pace and the word's own", pause), ("gap after the key", after), ("smaller of the gaps before and after", least),
                 ("larger of the gaps before and after", most), ("how long the key was held (ratio to the sentence's median hold)", hold)):
    print(f"\n{title}: share of keys in each band, and the chance a key of this kind has a smaller value than an ordinary key")
    print("  " + "kind".ljust(48) + "       n  <0.35  <0.5  0.5-0.85 0.85-1.5 1.5-2.5  >2.5   AUC")
    for c in classes:
        n = sum(f.h[c])
        if not n: continue
        print("  " + c.ljust(48) + f"{n:8d} {100 * f.share(c, 0, .35):5.1f}% {100 * f.share(c, 0, .5):5.1f}% {100 * f.share(c, .5, .85):6.1f}% "
              f"{100 * f.share(c, .85, 1.5):6.1f}% {100 * f.share(c, 1.5, 2.5):6.1f}% {100 * f.share(c, 2.5, 6.01):5.1f}%  {f.auc(c):.3f}")
print("\nkey went down before the one before it came up:")
for c in classes:
    if overlap[c][0]: print("  " + c.ljust(48) + f"{100 * overlap[c][1] / overlap[c][0]:5.1f}%")
print("\nlikelihood ratio against an ordinary key, by gap before the key (band upper edges " + ", ".join(f"{e:g}" for e in EDGES) + ", more):")
for f, label in ((gap, "before"), (least, "smaller of before/after"), (most, "larger of before/after")):
    for c in classes[3:10]:
        row = []
        for i in range(len(EDGES) + 1):
            lo, hi = ([0] + EDGES)[i], (EDGES + [6.01])[i]
            base = f.share("ordinary key", lo, hi)
            row.append(f"{f.share(c, lo, hi) / base:6.2f}" if base else "     -")
        print(f"  {label[:7]:7s} {c[:34]:34s} " + " ".join(row))
