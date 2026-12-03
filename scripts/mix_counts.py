#!/usr/bin/env python3
"""Adds up n-gram counts from several sources, each scaled to a chosen share of the total.

  python3 scripts/mix_counts.py Data OUT_DIR TOTAL_WORDS COUNTS_DIR:SHARE [COUNTS_DIR:SHARE ...]

Each COUNTS_DIR is the output of build_ngrams.py. Every count of a source is multiplied by one number, chosen
so that the source's words come to SHARE / (sum of shares) of TOTAL_WORDS; the scaled counts are then added and
rounded. So `dialogue:70 wikipedia:30` gives text that is 70% dialogue whatever the sizes of the two sources,
and a single source is simply rescaled. OUT_DIR gets uni.txt, bi.txt and tri.txt for build_model.py. Keeping
TOTAL_WORDS the same from one build to the next keeps counts on the scale the engine's thresholds expect.
The pair and triple files are read side by side in their sorted order, so nothing large is held in memory.

Give it the complete counts of each source (build_ngrams.py without --keep): a pair or triple is dropped only
here, after the sources are added, when its mixed count is under KEEP, far below the cut-offs build_model.py uses.
"""
import heapq, itertools, os, sys
from build_ngrams import B, load_vocab

KEEP = 4  # mixed pairs and triples under this are not written


def scaled(path, scale, ids, n):
    """Lines of a bi.txt or tri.txt as (key, scaled count), in the order build_ngrams.py wrote them."""
    for line in open(path):
        p = line.split()
        k = 0
        for w in p[:n]: k = k * B + ids[w]
        yield k, int(p[n]) * scale


def main():
    data, out, total = sys.argv[1], sys.argv[2], float(sys.argv[3])
    sources = [(s.rsplit(":", 1)[0], float(s.rsplit(":", 1)[1])) for s in sys.argv[4:]]
    ids, names = load_vocab(data)
    # Like build_ngrams.py, it writes only into a folder that is new, empty or its own.
    mark = os.path.join(out, ".mix_counts")
    if os.path.isdir(out) and os.listdir(out) and not os.path.isfile(mark):
        sys.exit(f"mix_counts: {out} has files and was not made by this script; give a new folder")
    os.makedirs(out, exist_ok=True)
    open(mark, "w").close()
    shares = sum(share for _, share in sources)
    uni, scales = {}, []
    for path, share in sources:
        counts = [(w, int(c)) for w, c in (line.split() for line in open(os.path.join(path, "uni.txt")))]
        scale = total * share / shares / sum(c for _, c in counts)
        scales.append(scale)
        for w, c in counts: uni[w] = uni.get(w, 0) + c * scale
        print(f"{path}: {sum(c for _, c in counts)} words, counts multiplied by {scale:.6g}", file=sys.stderr)
    with open(os.path.join(out, "uni.txt"), "w") as f:
        for w, c in sorted(uni.items(), key=lambda x: -x[1]):
            if round(c) >= 1: f.write(f"{w} {round(c)}\n")
    for kind, n in (("bi", 2), ("tri", 3)):
        streams = [scaled(os.path.join(path, f"{kind}.txt"), scale, ids, n) for (path, _), scale in zip(sources, scales)]
        with open(os.path.join(out, f"{kind}.txt"), "w") as f:
            for k, group in itertools.groupby(heapq.merge(*streams), key=lambda x: x[0]):
                c = round(sum(v for _, v in group))
                if c < KEEP: continue
                words = []
                for _ in range(n): words.append(names[k % B]); k //= B
                f.write(" ".join(reversed(words)) + f" {c}\n")


if __name__ == "__main__":
    main()
