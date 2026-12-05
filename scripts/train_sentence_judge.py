#!/usr/bin/env python3
"""Builds Data/judge.mlpackage: a small model that reads a sentence and marks each word that looks typed for
another word ("Can you resent me the file"). The look-back decision reads its marks as three more numbers.

Four steps, each its own command. The work folder holds everything between them and stays outside the repository.

  noise   TYPING.tsv WORK            which real words people type for which (learning-side sentences only)
  data    WORK OUT.tsv LIMIT TEXT…   plants such slips into clean public sentences, one per line in TEXT files
  train   WORK TRAIN.tsv MODEL STEPS fine-tunes google/electra-small-discriminator (Apache-2.0) on them
  convert MODEL Data                 writes Data/judge.mlpackage (8-bit weights) and Data/judge_vocab.txt

The shipped model was trained for 16,000 steps of 192 sentences on 3.1 million sentences from Tatoeba (CC BY 2.0 FR)
and WikiText-103 (Wikipedia, CC BY-SA), about two hours on an M1 Pro. `noise` and `data` need nothing beyond
Python; `train` needs torch and transformers; `convert` needs coremltools with a torch it supports (Python 3.12).
"""
import collections, json, math, os, random, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, "..", "Data")
WORD = re.compile(r"^[A-Za-z]+(?:'[A-Za-z]+)*$")
LENGTH = 64


def sid(meant):
    """The benchmark's sentence number: 0 to 5 in the last digit are learned from, the rest are held apart."""
    h = 5381
    for b in meant.lower().encode():
        h = ((h * 33) & 0xFFFFFFFFFFFFFFFF) ^ b
    return h % 1000


def vocab():
    f = {}
    for l in open(os.path.join(DATA, "unigrams.txt"), encoding="utf-8-sig"):
        p = l.split()
        if len(p) == 2 and p[1].isdigit():
            f[p[0].lower()] = max(f.get(p[0].lower(), 0), int(p[1]))
    for l in open(os.path.join(DATA, "wordlist.txt")):
        if l.startswith("#"):
            continue
        p = l.split()
        if len(p) >= 2 and p[1].isdigit():
            f[p[0].lower()] = max(f.get(p[0].lower(), 0), int(p[1]))
        elif p:
            f.setdefault(p[0].lower(), 1000)
    return f


ROWS = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
ADJ = collections.defaultdict(set)
for r, row in enumerate(ROWS):
    for c, ch in enumerate(row):
        for rr in (r - 1, r, r + 1):
            if 0 <= rr < 3:
                for cc in (c - 1, c, c + 1):
                    if 0 <= cc < len(ROWS[rr]) and ROWS[rr][cc] != ch:
                        ADJ[ch].add(ROWS[rr][cc])


def neighbours(w, V):
    """Real words one slip away from w, weighted by how likely the slip and how common the word."""
    out = collections.defaultdict(float)
    L = "abcdefghijklmnopqrstuvwxyz"
    for i in range(len(w)):
        t = w[:i] + w[i + 1:]
        if t in V and t != w:
            out[t] += 0.35 * (2.0 if i == len(w) - 1 else 1.0)
        if i + 1 < len(w) and w[i] != w[i + 1]:
            t = w[:i] + w[i + 1] + w[i] + w[i + 2:]
            if t in V:
                out[t] += 0.2
        for c in L:
            if c == w[i]:
                continue
            t = w[:i] + c + w[i + 1:]
            if t in V:
                out[t] += 0.25 if c in ADJ[w[i]] else 0.06
    for i in range(len(w) + 1):
        for c in L:
            t = w[:i] + c + w[i:]
            if t in V:
                out[t] += 0.12 if (i > 0 and (c == w[i - 1] or c in ADJ[w[i - 1]])) or i == len(w) else 0.04
    return {t: wt * (math.log10(V[t] + 10) ** 2) for t, wt in out.items()}


def recase(orig, new):
    if orig.isupper() and len(orig) > 1:
        return new.upper()
    if orig[:1].isupper():
        return new[:1].upper() + new[1:]
    return new


def noise(typing, work):
    V = vocab()
    pair = collections.Counter()
    seen = collections.Counter()
    for line in open(typing):
        p = line.rstrip("\n").split("\t")
        if len(p) != 2 or sid(p[0]) % 10 >= 6:
            continue
        M, T = p[0].lower().split(), p[1].lower().split()
        if len(M) != len(T):
            continue
        for m, t in zip(M, T):
            seen[m] += 1
            if m != t and t in V and WORD.match(t):
                pair[(m, t)] += 1
    tab = collections.defaultdict(dict)
    for (m, t), n in pair.items():
        if n >= 3:
            tab[m][t] = n
    os.makedirs(work, exist_ok=True)
    json.dump({m: {"n": seen[m], "typed": d} for m, d in tab.items()}, open(os.path.join(work, "noise.json"), "w"))
    print(len(tab), "words with slips")


def data(work, out, limit, texts):
    random.seed(5)
    V = vocab()
    tab = json.load(open(os.path.join(work, "noise.json")))
    edge = ".,!?;:\"()[]"
    cache = {}

    def near(w):
        if w not in cache:
            cache[w] = neighbours(w, V) if 2 <= len(w) <= 14 else {}
        return cache[w]

    def pick(d):
        r = random.random() * sum(d.values())
        for k, v in d.items():
            r -= v
            if r <= 0:
                return k
        return k

    src = [l.rstrip("\n").split("\t")[-1] for t in texts for l in open(t)]
    random.shuffle(src)
    n = planted = 0
    with open(out, "w") as f:
        for s in src:
            words = [w.strip(edge).replace("’", "'") for w in s.split()]
            words = [w for w in words if w]
            if not 4 <= len(words) <= 28 or not all(WORD.match(w) for w in words):
                continue
            if sum(w.lower() in V for w in words) < len(words) - 1:
                continue
            if random.random() < 0.2:
                words = [w.lower() for w in words]
            labels = [0] * len(words)
            if random.random() < 0.6:
                low = [w.lower() for w in words]
                wt = []
                for w in low:
                    t = tab.get(w)
                    a = (sum(t["typed"].values()) / t["n"]) if t and t["n"] >= 20 else 0.0
                    g = 0.004 if near(w) else 0.0
                    wt.append(0.5 * min(a, 0.2) + 0.5 * g + (0.0005 if (a or g) else 0))
                if sum(wt) > 0:
                    for _ in range(1 if random.random() < 0.85 else 2):
                        i = random.choices(range(len(words)), weights=wt)[0]
                        if labels[i]:
                            continue
                        w = low[i]
                        t = tab.get(w)
                        if t and t["n"] >= 20 and (random.random() < 0.7 or not near(w)):
                            new = pick(t["typed"])
                        elif near(w):
                            new = pick(near(w))
                        else:
                            continue
                        words[i] = recase(words[i], new)
                        labels[i] = 1
                        planted += 1
            f.write(" ".join(words) + "\t" + " ".join(map(str, labels)) + "\n")
            n += 1
            if n >= limit:
                break
    print(n, "sentences,", planted, "slips planted")


def train(work, file, out, steps, batch=192, name="google/electra-small-discriminator"):
    import time
    import torch
    from transformers import AutoTokenizer, ElectraForPreTraining
    dev = "mps" if torch.backends.mps.is_available() else "cuda" if torch.cuda.is_available() else "cpu"
    tok = AutoTokenizer.from_pretrained(name)
    model = ElectraForPreTraining.from_pretrained(name).to(dev)
    random.seed(1)
    torch.manual_seed(1)
    lines = open(file).read().split("\n")[:-1]

    def one():
        W, Y = [], []
        for l in random.sample(lines, batch):
            w, y = l.split("\t")
            w, y = w.split(), list(map(int, y.split()))
            if random.random() < 0.5:   # the sentence as far as it has been typed
                j = random.randint(3, len(w))
                w, y = w[:j], y[:j]
            W.append(w)
            Y.append(y)
        enc = tok(W, is_split_into_words=True, padding=True, truncation=True, max_length=LENGTH, return_tensors="pt")
        lab = torch.zeros(enc["input_ids"].shape)
        for b in range(batch):
            for k, wi in enumerate(enc.word_ids(b)):
                if wi is not None:
                    lab[b, k] = Y[b][wi]
        return enc.to(dev), lab.to(dev)

    opt = torch.optim.AdamW(model.parameters(), lr=1e-4, weight_decay=0.01)
    sched = torch.optim.lr_scheduler.OneCycleLR(opt, max_lr=1e-4, total_steps=steps, pct_start=0.05)
    lossf = torch.nn.BCEWithLogitsLoss(reduction="none", pos_weight=torch.tensor(4.0, device=dev))
    model.train()
    t0, run = time.time(), 0
    for s in range(1, steps + 1):
        enc, lab = one()
        m = enc["attention_mask"].float()
        loss = (lossf(model(**enc).logits, lab) * m).sum() / m.sum()
        loss.backward()
        torch.nn.utils.clip_grad_norm_(model.parameters(), 1.0)
        opt.step()
        sched.step()
        opt.zero_grad()
        run = 0.98 * run + 0.02 * loss.item() if s > 1 else loss.item()
        if s % 200 == 0:
            print(s, "loss %.4f" % run, "%.1f steps a second" % (s / (time.time() - t0)), flush=True)
    model.save_pretrained(out)
    tok.save_pretrained(out)


def convert(model, out):
    import shutil
    import tempfile
    import numpy as np
    import torch
    import coremltools as ct
    import coremltools.optimize.coreml as cto
    from transformers import ElectraForPreTraining

    class Wrap(torch.nn.Module):
        def __init__(self, m):
            super().__init__()
            self.m = m

        def forward(self, ids, mask):
            return self.m(input_ids=ids, attention_mask=mask)[0]

    w = Wrap(ElectraForPreTraining.from_pretrained(model, torchscript=True).eval())
    ids = torch.zeros((1, LENGTH), dtype=torch.int32)
    mask = torch.ones((1, LENGTH), dtype=torch.int32)
    # 32-bit arithmetic: with 16-bit the attention mask overflows and every answer is "not a number".
    full = ct.convert(torch.jit.trace(w, (ids, mask)),
                      inputs=[ct.TensorType(name="ids", shape=(1, LENGTH), dtype=np.int32),
                              ct.TensorType(name="mask", shape=(1, LENGTH), dtype=np.int32)],
                      outputs=[ct.TensorType(name="logits")],
                      minimum_deployment_target=ct.target.macOS14, compute_precision=ct.precision.FLOAT32)
    small = cto.linear_quantize_weights(full, cto.OptimizationConfig(
        global_config=cto.OpLinearQuantizerConfig(mode="linear_symmetric", weight_threshold=512)))
    target = os.path.join(out, "judge.mlpackage")
    shutil.rmtree(target, ignore_errors=True)
    small.save(target)
    words = json.load(open(os.path.join(model, "tokenizer.json")))["model"]["vocab"]
    with open(os.path.join(out, "judge_vocab.txt"), "w") as f:
        f.write("\n".join(sorted(words, key=words.get)) + "\n")
    rng = np.random.default_rng(0)
    worst = 0.0
    for _ in range(20):
        n = int(rng.integers(6, 30))
        i = np.zeros((1, LENGTH), np.int32)
        m = np.zeros((1, LENGTH), np.int32)
        i[0, :n] = rng.integers(1000, 20000, n)
        i[0, 0], i[0, n - 1], m[0, :n] = 101, 102, 1
        a = full.predict({"ids": i, "mask": m})["logits"][0, :n]
        b = small.predict({"ids": i, "mask": m})["logits"][0, :n]
        worst = max(worst, float(np.abs(a - b).max()))
    print("largest difference the 8-bit weights make on 20 random inputs: %.3f" % worst)


if __name__ == "__main__":
    a = sys.argv[1:]
    if len(a) == 3 and a[0] == "noise":
        noise(a[1], a[2])
    elif len(a) >= 5 and a[0] == "data":
        data(a[1], a[2], int(a[3]), a[4:])
    elif len(a) == 5 and a[0] == "train":
        train(a[1], a[2], a[3], int(a[4]))
    elif len(a) == 3 and a[0] == "convert":
        convert(a[1], a[2])
    else:
        sys.exit(__doc__)
