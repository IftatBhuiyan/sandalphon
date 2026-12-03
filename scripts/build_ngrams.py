#!/usr/bin/env python3
"""Counts unigrams, bigrams and trigrams from plain text on stdin (one sentence per line),
restricted to the lexicon vocabulary, and writes raw counts to OUT_DIR (uni.txt, bi.txt, tri.txt).

  gunzip -c en.txt.gz | python3 scripts/build_ngrams.py Data OUT_DIR [--lines 1000000] [--jobs N] [--keep 1]

(scripts/build_conv_model.sh runs it on files checked by scripts/fetch_corpora.sh; it cannot tell a cut-short
input from a short one, so feed it from a checked file with `set -o pipefail`.)

Works on text of any size in bounded memory: the input is counted a chunk of lines at a time (several
chunks at once, one per process), each chunk's pair and triple counts are written to disk sorted, and
the chunks are then added up one slice of the sorted order at a time. The chunk files live in
OUT_DIR/chunks while it runs (about 20 bytes for each distinct pair or triple in a chunk).
OUT_DIR must be new or empty, or one this script made before (it holds a .build_ngrams file); the script
deletes and replaces files only in such a folder, and refuses any other.

By default every pair and triple is written, however rare: the cut-off belongs after sources are mixed
(mix_counts.py, build_model.py), since a pair just under it in two sources can pass once they are added.
--keep N leaves out those seen fewer than N times, for a quick single-source build.

If any chunk fails (a worker raises, is killed, or cannot write), the run stops with a non-zero exit and leaves
no uni.txt, bi.txt or tri.txt behind; they are written under temporary names and renamed only at the end.
"""
import array, bisect, collections, concurrent.futures, mmap, os, re, shutil, sys

B = 1 << 17
MARK = ".build_ngrams"  # marks a folder this script made, the only kind it deletes in
KEEP = 1            # pairs and triples seen fewer times than this are not written (--keep)
SLICE = 3_000_000   # chunk entries added up in memory at a time, per process
TOK = re.compile(r"[a-z]+(?:'[a-z]+)*")


def load_vocab(data):
    """The words that are counted, in a fixed order: word -> id, and the list of words by id."""
    vocab = {"<s>": 0}
    names = ["<s>"]
    for fn in ("unigrams.txt", "wordlist.txt", "extra.txt", "modern.txt"):
        if not os.path.exists(os.path.join(data, fn)): continue
        for line in open(os.path.join(data, fn), encoding="utf-8-sig"):
            if line.startswith("#"): continue
            p = line.split()
            if len(p) >= 2 and p[0] not in vocab and re.fullmatch(r"[a-z']+", p[0]):
                vocab[p[0]] = len(names); names.append(p[0])
    assert len(names) < B
    return vocab, names


def start(data, tmp, keep):
    global GET, NAMES, TMP, KEEP
    vocab, NAMES = load_vocab(data)
    GET, TMP, KEEP = vocab.get, tmp, keep


def lines_of(block):
    try: return block.decode("utf-8").lower().replace("’", "'").split("\n")
    except UnicodeDecodeError: pass
    out = []  # a line that is not valid UTF-8 is skipped, the rest are kept
    for raw in block.split(b"\n"):
        try: out.append(raw.decode("utf-8").lower().replace("’", "'"))
        except UnicodeDecodeError: pass
    return out


def count_chunk(job):
    """Counts one chunk of lines; writes its pairs and triples sorted by key and returns its word counts."""
    number, block = job
    uni, bi, tri = {}, {}, {}
    get, findall = GET, TOK.findall
    for s in lines_of(block):
        a, b = -1, 0  # sentence start
        for w in findall(s):
            c = get(w, -1)
            if c >= 0:
                uni[c] = uni.get(c, 0) + 1
                if b >= 0:
                    k = b * B + c
                    bi[k] = bi.get(k, 0) + 1
                    if a >= 0:
                        k = (a * B + b) * B + c
                        tri[k] = tri.get(k, 0) + 1
            a, b = b, c
    sizes = []
    for kind, counts in (("bi", bi), ("tri", tri)):
        keys = sorted(counts)
        with open(os.path.join(TMP, f"{kind}-{number:06d}.keys"), "wb") as f: array.array("Q", keys).tofile(f)
        with open(os.path.join(TMP, f"{kind}-{number:06d}.counts"), "wb") as f:
            array.array("I", map(counts.__getitem__, keys)).tofile(f)
        sizes.append(len(keys))
    return uni, sizes


def view(path, code):
    if os.path.getsize(path) == 0: return ()
    with open(path, "rb") as f: return memoryview(mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)).cast(code)


def add_slice(job):
    """Adds up, across every chunk, the keys from lo up to hi, and writes those seen KEEP times or more."""
    kind, part, lo, hi, chunks = job
    names = NAMES
    total = {}
    get = total.get
    for number in range(chunks):
        keys = view(os.path.join(TMP, f"{kind}-{number:06d}.keys"), "Q")
        i = bisect.bisect_left(keys, lo)
        j = len(keys) if hi is None else bisect.bisect_left(keys, hi)
        if i == j: continue
        counts = view(os.path.join(TMP, f"{kind}-{number:06d}.counts"), "I")
        for k, v in zip(keys[i:j], counts[i:j]): total[k] = get(k, 0) + v
    path = os.path.join(TMP, f"{kind}-part-{part:06d}.txt")
    with open(path, "w") as f:
        for k in sorted(total):
            v = total[k]
            if v < KEEP: continue
            if kind == "bi": f.write(f"{names[k // B]} {names[k % B]} {v}\n")
            else: f.write(f"{names[k // B // B]} {names[k // B % B]} {names[k % B]} {v}\n")
    return path


def boundaries(kind, chunks, entries):
    """Keys that cut the sorted order into slices of about SLICE chunk entries each, from a sample of chunks."""
    parts = max(1, -(-entries // SLICE))
    if parts == 1: return [0, None]
    sample = []
    for number in range(0, chunks, max(1, chunks // 8)):
        keys = view(os.path.join(TMP, f"{kind}-{number:06d}.keys"), "Q")
        step = max(1, len(keys) // (parts * 4))
        sample.extend(keys[::step])
    sample.sort()
    cuts = sorted({sample[len(sample) * p // parts] for p in range(1, parts)})
    return [0] + cuts + [None]


def blocks(stdin, lines):
    """The input, a chunk of `lines` lines at a time, numbered from 0."""
    number = 0
    while True:
        block = []
        for line in stdin:
            block.append(line)
            if len(block) == lines: break
        if not block: return
        yield number, b"".join(block)
        number += 1


def run(data, out, tmp, lines, jobs, keep):
    uni, names = {}, load_vocab(data)[1]
    chunks, entries = 0, [0, 0]
    with concurrent.futures.ProcessPoolExecutor(jobs, initializer=start, initargs=(data, tmp, keep)) as pool:
        try:
            pending = collections.deque()  # at most jobs * 2 chunks read ahead of the counting, so memory stays bounded
            work = blocks(sys.stdin.buffer, lines)
            while True:
                while len(pending) < jobs * 2 and (job := next(work, None)) is not None:
                    pending.append(pool.submit(count_chunk, job))
                if not pending: break
                counts, sizes = pending.popleft().result()  # re-raises a worker's exception, or BrokenProcessPool
                for k, v in counts.items(): uni[k] = uni.get(k, 0) + v  # in input order, so ties keep their order
                chunks += 1
                entries = [entries[0] + sizes[0], entries[1] + sizes[1]]
                if chunks % 10 == 0: print(chunks * lines, *entries, file=sys.stderr, flush=True)
            with open(os.path.join(out, "uni.txt.tmp"), "w") as f:
                for k, v in sorted(uni.items(), key=lambda x: -x[1]): f.write(f"{names[k]} {v}\n")
            for kind, n in (("bi", entries[0]), ("tri", entries[1])):
                cuts = boundaries(kind, chunks, n)
                work = [(kind, p, cuts[p], cuts[p + 1], chunks) for p in range(len(cuts) - 1)]
                with open(os.path.join(out, f"{kind}.txt.tmp"), "wb") as f:  # in key order: by first word, then second
                    for path in pool.map(add_slice, work):
                        with open(path, "rb") as part: shutil.copyfileobj(part, f)
                        os.remove(path)
                print(kind, "added up in", len(work), "slices", file=sys.stderr, flush=True)
        except BaseException:
            pool.shutdown(wait=False, cancel_futures=True)
            raise
    return sum(uni.values())


def main():
    args = sys.argv[1:]
    lines, jobs, keep = 1_000_000, max(1, (os.cpu_count() or 2) - 2), KEEP
    while len(args) > 2:
        if args[2] == "--lines": lines = int(args[3])
        elif args[2] == "--jobs": jobs = int(args[3])
        elif args[2] == "--keep": keep = int(args[3])
        else: sys.exit(__doc__)
        del args[2:4]
    global TMP
    data, out = args
    # OUT_DIR is the script's own: it creates it with a MARK file and deletes or replaces files only in a folder
    # that has one, so pointing it at the wrong folder cannot remove anything there.
    if os.path.isdir(out) and os.listdir(out) and not os.path.isfile(os.path.join(out, MARK)):
        sys.exit(f"build_ngrams: {out} has files and was not made by this script (no {MARK}); give a new folder")
    os.makedirs(out, exist_ok=True)
    open(os.path.join(out, MARK), "w").close()
    TMP = tmp = os.path.join(out, "chunks")
    shutil.rmtree(tmp, ignore_errors=True)
    os.makedirs(tmp)
    # A manifest left by build_conv_model.sh describes the counts that were here, not the ones about to be written.
    if os.path.exists(os.path.join(out, "manifest.txt")): os.remove(os.path.join(out, "manifest.txt"))
    for kind in ("uni", "bi", "tri"):  # a failed run must not leave an earlier run's counts looking current
        for name in (f"{kind}.txt", f"{kind}.txt.tmp"):
            if os.path.exists(os.path.join(out, name)): os.remove(os.path.join(out, name))
    try:
        words = run(data, out, tmp, lines, jobs, keep)
    except BaseException as e:
        for kind in ("uni", "bi", "tri"):
            if os.path.exists(os.path.join(out, f"{kind}.txt.tmp")): os.remove(os.path.join(out, f"{kind}.txt.tmp"))
        shutil.rmtree(tmp, ignore_errors=True)
        print(f"build_ngrams: failed, no counts written: {e!r}", file=sys.stderr)
        sys.exit(1)
    for kind in ("uni", "bi", "tri"): os.replace(os.path.join(out, f"{kind}.txt.tmp"), os.path.join(out, f"{kind}.txt"))
    shutil.rmtree(tmp)
    print("done", words, "words", file=sys.stderr)


if __name__ == "__main__":
    main()
