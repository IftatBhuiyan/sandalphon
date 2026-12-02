#!/usr/bin/env python3
"""Learns what each kind of typing mistake should cost from real typing, and writes Data/typing_costs.txt.

  python3 scripts/learn_error_costs.py split ALL_DIR OUT_DIR
  python3 scripts/learn_error_costs.py learn OUT_FILE PAIRS.tsv [PAIRS.tsv ...] [--k K] [--prior N] [--extra] [--report]

`split` takes the folder written by scripts/prepare_real_typing.py and divides its development sentences (the
half bench-test.tsv was NOT drawn from; that half is never read) into two sets with no sentence in common:
60% to learn from (learn-final.tsv, learn-first.tsv) and 40% to measure on (tune.tsv, cut from bench-dev.tsv).

`learn` reads lines of "what was meant<TAB>what was typed", lines every differing word up against the word that
was meant, and counts each slip in its setting: one letter for another, a letter left out (first of the word,
one of a double, last, elsewhere), a stray letter (the one before typed twice, a key next to its neighbours,
anything else) and two letters swapped. Every count has a denominator: how often that letter stood there and
was typed right. A rate becomes a cost on the engine's scale as -ln(rate) / K, with K set so that hitting a
neighbouring key costs what it did when the costs were set by hand (0.55 at the median). Rare events lean on
the hand-set cost: each starts with `--prior` imaginary sightings at the hand-set rate.

The costs of stray letters are learned too but only written with `--extra`: measured on real typing they made
corrections worse than the hand-set ones (a doubled letter comes out dearer than it is worth), so the engine
keeps its own.

The output holds numbers indexed by letter and kind of slip, nothing else: no words, sentences or typists.
The data is the 136M Keystrokes dataset (Dhakal, Feit, Kristensson and Oulasvirta, CHI 2018).
"""
import collections, math, os, random, re, sys

LETTERS = "abcdefghijklmnopqrstuvwxyz'"
N = len(LETTERS)
CODE = {ch: i for i, ch in enumerate(LETTERS)}
WORD = re.compile(r"^[a-z']+$")
LOW, HIGH = 0.15, 1.2


def split(all_dir, out_dir):
    # The same shuffle as prepare_real_typing.py, so the two halves are known without opening bench-test.tsv.
    prompts = set()
    for l in open(os.path.join(all_dir, "final.tsv")):
        l = l.rstrip("\n")
        if l: prompts.add(l.split("\t")[0].lower())
    prompts = sorted(prompts)
    random.seed(7)
    random.shuffle(prompts)
    dev = sorted(prompts[:len(prompts) // 2])
    random.seed(11)
    random.shuffle(dev)
    cut = len(dev) * 6 // 10
    learn, tune = set(dev[:cut]), set(dev[cut:])
    print(f"sentences: {len(prompts) - len(dev)} held out (never read), {len(learn)} to learn from, {len(tune)} to tune on")
    os.makedirs(out_dir, exist_ok=True)
    for name in ("final", "first"):
        n = 0
        with open(os.path.join(out_dir, f"learn-{name}.tsv"), "w") as f:
            for l in open(os.path.join(all_dir, f"{name}.tsv")):
                if l.split("\t")[0].lower() in learn:
                    f.write(l); n += 1
        print(f"learn-{name}.tsv: {n} lines")
    n = wrong = 0
    with open(os.path.join(out_dir, "tune.tsv"), "w") as f:
        for l in open(os.path.join(all_dir, "bench-dev.tsv")):
            a, _, b = l.rstrip("\n").partition("\t")
            assert not a or a.lower() in learn or a.lower() in tune, "bench-dev.tsv does not match this split"
            if a.lower() in tune:
                f.write(l); n += 1; wrong += a.lower() != b.lower()
    print(f"tune.tsv: {n} lines, {wrong} with a mistake")


class HandSet:
    """The costs built into Sources/TypeEngine/KeyboardModel.swift."""

    def __init__(self):
        pos = {}
        for r, (row, shift) in enumerate((("qwertyuiop", 0), ("asdfghjkl", 0.25), ("zxcvbnm", 0.75))):
            for i, ch in enumerate(row): pos[ch] = (i + shift, r)
        pos["'"] = (10.25, 1)
        self.adjacent = [[False] * N for _ in range(N)]
        self.sub = [[1.0] * N for _ in range(N)]
        for a in LETTERS:
            for b in LETTERS:
                i, j = CODE[a], CODE[b]
                if a == b: self.sub[i][j] = 0.0
                elif math.dist(pos[a], pos[b]) < 1.3:
                    self.adjacent[i][j] = True; self.sub[i][j] = 0.55
                elif a in "aeiou" and b in "aeiou": self.sub[i][j] = 0.75
        self.first = 1.4
        self.transposition = 0.5
        self.omit = {"first": [0.9 * 1.4] * N, "double": [0.5] * N, "last": [0.9] * N, "other": [0.9] * N}
        for row in self.omit.values(): row[CODE["'"]] = 0.1
        self.extra = {"double": [0.45] * N, "adjacent": [0.7] * N, "other": [0.95] * N}

    def extra_kind(self, t, j):
        if j > 0 and t[j] == t[j - 1]: return "double"
        if (j > 0 and self.adjacent[t[j]][t[j - 1]]) or (j + 1 < len(t) and self.adjacent[t[j]][t[j + 1]]): return "adjacent"
        return "other"


def omit_kind(w, i):
    if i == 0: return "first"
    if w[i] == w[i - 1]: return "double"
    return "last" if i == len(w) - 1 else "other"


def align(w, t, hand):
    """The cheapest way, at the hand-set costs, of turning the word meant into the word typed: a list of
    ("ok" | "sub" | "omit" | "extra" | "swap", place in w, place in t)."""
    n, m = len(w), len(t)
    INF = 1e9
    cost = [[INF] * (m + 1) for _ in range(n + 1)]
    back = [[None] * (m + 1) for _ in range(n + 1)]
    cost[0][0] = 0.0
    extra = [hand.extra[hand.extra_kind(t, j)][t[j]] * (hand.first if j == 0 else 1) for j in range(m)]
    for i in range(n + 1):
        omit = hand.omit[omit_kind(w, i - 1)][w[i - 1]] if i else 0
        for j in range(m + 1):
            if i == 0 and j == 0: continue
            best, how = INF, None
            if i and j:
                s = hand.sub[w[i - 1]][t[j - 1]] * (hand.first if i == 1 and j == 1 else 1)
                best, how = cost[i - 1][j - 1] + s, "ok" if w[i - 1] == t[j - 1] else "sub"
            if i and cost[i - 1][j] + omit < best: best, how = cost[i - 1][j] + omit, "omit"
            if j and cost[i][j - 1] + extra[j - 1] < best: best, how = cost[i][j - 1] + extra[j - 1], "extra"
            if i >= 2 and j >= 2 and w[i - 1] == t[j - 2] and w[i - 2] == t[j - 1] and w[i - 1] != w[i - 2] \
                    and cost[i - 2][j - 2] + hand.transposition < best:
                best, how = cost[i - 2][j - 2] + hand.transposition, "swap"
            cost[i][j], back[i][j] = best, how
    ops, i, j = [], n, m
    while i or j:
        how = back[i][j]
        if how in ("ok", "sub"): i -= 1; j -= 1; ops.append((how, i, j))
        elif how == "omit": i -= 1; ops.append((how, i, j))
        elif how == "extra": j -= 1; ops.append((how, i, j))
        else: i -= 2; j -= 2; ops.append((how, i, j))
    return ops[::-1]


def learn(out_file, files, K=None, prior=5.0, report=False, with_extra=False):
    hand = HandSet()
    pairs = collections.Counter()
    for path in files:
        for l in open(path):
            a, _, b = l.rstrip("\n").lower().partition("\t")
            a, b = a.split(" "), b.split(" ")
            if len(a) == len(b): pairs.update(zip(a, b))
    # Counts of slips, and of the chances there were to make each.
    sub = [[0] * N for _ in range(N)]; sub_den = [0] * N
    sub_first = sub_first_den = sub_rest_den = 0
    omit = {k: [0] * N for k in hand.omit}; omit_den = {k: [0] * N for k in hand.omit}
    extra = {k: [0] * N for k in hand.extra}; extra_den = {k: [0] * N for k in hand.extra}
    swap = swap_den = 0
    used = dropped = 0
    for (a, b), count in pairs.items():
        if not WORD.match(a) or not WORD.match(b): continue
        w, t = [CODE[c] for c in a], [CODE[c] for c in b]
        ops = align(w, t, hand) if a != b else None
        if ops:
            # A word that came out as something else entirely says nothing about fingers.
            slips = sum(1 for o in ops if o[0] != "ok")
            if slips > (1 if len(w) <= 4 else 2 if len(w) <= 8 else 3):
                dropped += count; continue
            used += count
        # The chances: every letter meant could have been mistyped or left out, and every gap could have
        # taken a stray key.
        for i, c in enumerate(w):
            sub_den[c] += count
            omit_den[omit_kind(w, i)][c] += count
            if i and c != w[i - 1]: swap_den += count
        sub_first_den += count; sub_rest_den += count * (len(w) - 1)
        for i in range(len(w) + 1):
            before, after = (w[i - 1] if i else None), (w[i] if i < len(w) else None)
            if before is not None: extra_den["double"][before] += count
            for c in range(N):
                if c == before or c == after: continue
                near = (before is not None and hand.adjacent[c][before]) or (after is not None and hand.adjacent[c][after])
                extra_den["adjacent" if near else "other"][c] += count
        for how, i, j in ops or ():
            if how == "sub":
                sub[w[i]][t[j]] += count
                if i == 0 and j == 0: sub_first += count
            elif how == "omit": omit[omit_kind(w, i)][w[i]] += count
            elif how == "extra": extra[hand.extra_kind(t, j)][t[j]] += count
            elif how == "swap": swap += count
    print(f"word pairs with a slip: {used} used, {dropped} set aside as a different word", file=sys.stderr)

    # One scale for everything: the median neighbouring-key substitution, weighted by how often it happens,
    # costs 0.55 as before.
    if K is None:
        seen = sorted((-math.log(sub[a][b] / sub_den[a]), sub[a][b]) for a in range(N) for b in range(N)
                      if hand.adjacent[a][b] and sub[a][b] >= 20)
        half, run = sum(n for _, n in seen) / 2, 0
        for value, n in seen:
            run += n
            if run >= half: K = value / 0.55; break
    print(f"K = {K:.2f}", file=sys.stderr)

    def cost(count, den, hand_cost, low=LOW):
        rate = (count + prior) / (den + prior / math.exp(-K * hand_cost))
        return min(HIGH, max(low, -math.log(rate) / K))

    sub_cost = [[0.0 if a == b else cost(sub[a][b], sub_den[a], hand.sub[a][b]) for b in range(N)] for a in range(N)]
    omit_cost = {k: [cost(omit[k][c], omit_den[k][c], hand.omit[k][c], 0.05 if LETTERS[c] == "'" else LOW) for c in range(N)]
                 for k in omit}
    extra_cost = {k: [cost(extra[k][c], extra_den[k][c], hand.extra[k][c]) for c in range(N)] for k in extra}
    swap_cost = cost(swap, swap_den, hand.transposition)
    # How much rarer a wrong first letter is than a wrong letter elsewhere, as a ratio of costs for one
    # particular wrong letter (a 26th of the rate for any).
    rest = sum(map(sum, sub)) - sub_first
    first = math.log((sub_first + prior) / sub_first_den / 26) / math.log((rest + prior) / sub_rest_den / 26)
    first = min(2.0, max(1.0, first))

    with open(out_file, "w") as f:
        f.write("# What each kind of typing mistake costs, learned from real typing by scripts/learn_error_costs.py.\n")
        f.write("# Aggregate statistics only, from the 136M Keystrokes dataset (Dhakal, Feit, Kristensson and Oulasvirta,\n")
        f.write("# Observations on Typing from 136 Million Keystrokes, CHI 2018), used with the authors' permission.\n")
        f.write("# Columns are the letters a to z, then the apostrophe. sub X: X was meant and the column's letter typed.\n")
        f.write("# omit: the column's letter left out. extra: the column's letter typed when nothing was meant.\n")
        row = lambda values: " ".join(f"{v:.2f}" for v in values)
        f.write(f"transposition {swap_cost:.2f}\nfirst_letter {first:.2f}\n")
        for a in range(N): f.write(f"sub {LETTERS[a]} {row(sub_cost[a])}\n")
        for k in ("first", "double", "other", "last"): f.write(f"omit {k} {row(omit_cost[k])}\n")
        if with_extra:
            for k in ("double", "adjacent", "other"): f.write(f"extra {k} {row(extra_cost[k])}\n")

    if report:
        rows = [(sub[a][b], f"{LETTERS[b]} typed for {LETTERS[a]}", hand.sub[a][b], sub_cost[a][b])
                for a in range(N) for b in range(N) if a != b]
        rows += [(omit[k][c], f"{LETTERS[c]} left out ({k})", hand.omit[k][c], omit_cost[k][c]) for k in omit for c in range(N)]
        rows += [(extra[k][c], f"stray {LETTERS[c]} ({k})", hand.extra[k][c], extra_cost[k][c]) for k in extra for c in range(N)]
        rows.append((swap, "two letters swapped", hand.transposition, swap_cost))
        print(f"first-letter multiplier: hand-set {hand.first}, learned {first:.2f}")
        print("the most frequent slips whose learned cost differs most from the hand-set one:")
        rows = [r for r in rows if r[0] >= 200]
        for n, what, old, new in sorted(rows, key=lambda r: -abs(r[3] - r[2]))[:25]:
            print(f"  {what:28} seen {n:7}  hand-set {old:.2f}  learned {new:.2f}")
        for k in omit: print(f"  omit {k}: " + " ".join(f"{LETTERS[c]}{omit_cost[k][c]:.2f}" for c in range(N)))
        for k in extra: print(f"  extra {k}: " + " ".join(f"{LETTERS[c]}{extra_cost[k][c]:.2f}" for c in range(N)))


if __name__ == "__main__":
    args = sys.argv[1:]
    if len(args) == 3 and args[0] == "split":
        split(args[1], args[2])
    elif len(args) >= 3 and args[0] == "learn":
        def option(name, default):
            if name in args:
                i = args.index(name); value = float(args[i + 1]); del args[i:i + 2]; return value
            return default
        K, prior = option("--k", None), option("--prior", 5.0)
        report, with_extra = "--report" in args, "--extra" in args
        learn(args[1], [a for a in args[2:] if not a.startswith("--")], K, prior, report, with_extra)
    else:
        sys.exit(__doc__)
