#!/usr/bin/env python3
"""Turns the Aalto 136M Keystrokes logs into real typing errors for benchmarking.

  python3 scripts/prepare_real_typing.py Keystrokes.zip OUT_DIR [MAX_PARTICIPANTS]

Each line written is "what was meant<TAB>what was typed", the same number of words on both sides, capitals kept.

  final.tsv          the finished sentence as the typist left it: the mistakes they never noticed
  final-spacing.tsv  finished sentences where the number of words differs (a space missing or added)
  first.tsv          each word as it stood when first finished, before any correction (mistakes they did notice too)

It then shuffles final.tsv with a fixed seed and writes two files of 40,000 sentences with a mistake followed by
40,000 without: bench-dev.tsv to develop against, and bench-test.tsv to keep unseen for reporting.

The dataset (https://userinterfaces.aalto.fi/136Mkeystrokes/) is free for non-commercial use with attribution
(Dhakal, Feit, Kristensson and Oulasvirta, CHI 2018). Keep OUT_DIR outside the repository: none of these files
belong in it. (Only aggregate statistics do, with the authors' permission: see scripts/learn_error_costs.py.)
"""
import os, random, re, sys, zipfile, collections

src, out_dir = sys.argv[1], sys.argv[2]
limit = int(sys.argv[3]) if len(sys.argv) > 3 else None
os.makedirs(out_dir, exist_ok=True)
WORD = re.compile(r"^[A-Za-z]+(?:'[A-Za-z]+)*$")
TYPED = re.compile(r"^[A-Za-z';,.\[\]\\/-]*$")
EDGE = ".,!?;:\"()"


def strip(w):
    return w.strip(EDGE).replace("’", "'")


def first_attempts(rows):
    """Replays keystrokes; returns the words as they stood when each was first finished."""
    buf, done, seen = [], [], set()
    for letter, code in rows:
        if code == 8 or letter == "BKSP":
            if buf: buf.pop()
            continue
        if code in (16, 17, 18, 20, 91, 93) or letter in ("SHIFT", "CAPS_LOCK", "CTRL", "ALT"):
            continue
        ch = " " if code == 32 or letter == " " else letter
        if len(ch) != 1:
            continue
        if ch == " ":
            j = len(buf); i = j
            while i > 0 and buf[i - 1] != " ": i -= 1
            if j > i and i not in seen:
                seen.add(i); done.append((i, "".join(buf[i:j])))
        buf.append(ch)
    j = len(buf); i = j
    while i > 0 and buf[i - 1] != " ": i -= 1
    if j > i and i not in seen:
        done.append((i, "".join(buf[i:j])))
    done.sort()
    return [w for _, w in done]


def close(a, b):
    """Cheap test that b could be an attempt at a: not wildly different in length or letters."""
    a, b = a.lower(), b.lower()
    if abs(len(a) - len(b)) > 3: return False
    common = sum((collections.Counter(a) & collections.Counter(b)).values())
    return common >= max(1, min(len(a), len(b)) - 3)


def words_of(text):
    return [w for w in (strip(w) for w in text.split()) if w]


n_part = n_sent = 0
with zipfile.ZipFile(src) as z, open(os.path.join(out_dir, "first.tsv"), "w") as f_first, \
        open(os.path.join(out_dir, "final.tsv"), "w") as f_final, \
        open(os.path.join(out_dir, "final-spacing.tsv"), "w") as f_space:
    names = [n for n in z.namelist() if n.endswith("_keystrokes.txt")]
    for name in names[:limit]:
        n_part += 1
        try:
            text = z.read(name).decode("utf-8", "replace")
        except Exception:
            continue
        sections = collections.OrderedDict()
        for line in text.split("\n")[1:]:
            p = line.rstrip("\r").split("\t")
            if len(p) < 9: continue
            try: code = int(p[8])
            except ValueError: continue
            try: when = int(p[5])
            except ValueError: when = 0
            sections.setdefault(p[1], [p[2], [], p[3]])[1].append((when, p[7], code))
        for target, rows, final in sections.values():
            n_sent += 1
            want = words_of(target)
            if len(want) < 3 or not all(WORD.match(w) for w in want): continue
            got = words_of(final)
            if got and all(TYPED.match(w) for w in got):
                if len(want) == len(got):
                    if all(close(a, b) for a, b in zip(want, got)):
                        f_final.write(" ".join(want) + "\t" + " ".join(got) + "\n")
                elif abs(len(want) - len(got)) <= 2:
                    f_space.write(" ".join(want) + "\t" + " ".join(got) + "\n")
            rows = [(l, c) for _, l, c in sorted(rows, key=lambda r: r[0])]
            first = words_of(" ".join(first_attempts(rows)))
            if len(first) == len(want) and all(TYPED.match(w) for w in first) and all(close(a, b) for a, b in zip(want, first)):
                f_first.write(" ".join(want) + "\t" + " ".join(first) + "\n")
print(f"participants {n_part}, sentences {n_sent}")

# Many typists were given the same sentence, so the split is by sentence: no sentence is in both halves.
random.seed(7)
by_prompt = collections.defaultdict(list)
for l in open(os.path.join(out_dir, "final.tsv")):
    l = l.rstrip("\n")
    if l: by_prompt[l.split("\t")[0].lower()].append(l)
prompts = sorted(by_prompt)
random.shuffle(prompts)
half = len(prompts) // 2
for name, chosen in (("dev", prompts[:half]), ("test", prompts[half:])):
    wrong, right = [], []
    for prompt in chosen:
        for l in by_prompt[prompt]:
            a, b = l.split("\t")
            (wrong if a.lower() != b.lower() else right).append(l)
    random.shuffle(wrong); random.shuffle(right)
    with open(os.path.join(out_dir, f"bench-{name}.tsv"), "w") as f:
        f.write("\n".join(wrong[:40000] + right[:40000]) + "\n")
    print(f"{name}: {len(chosen)} different sentences; {len(wrong)} typed with a mistake, {len(right)} without; wrote bench-{name}.tsv")
