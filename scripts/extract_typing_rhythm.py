#!/usr/bin/env python3
"""Pulls the rhythm of real typing out of the Aalto 136M Keystrokes logs: for sentences typed straight through,
what was meant, what was typed, and the timing of every key.

  python3 scripts/extract_typing_rhythm.py Keystrokes.zip PREPARED_DIR OUT_DIR [MAX_PARTICIPANTS]

PREPARED_DIR is the output of scripts/prepare_real_typing.py (final.tsv, bench-dev.tsv, bench-test.tsv); the
split made there is repeated here, so a sentence that is in the unseen half stays unseen.

Only sentences typed with no Backspace are kept, whose keys add up to exactly the text left in the box, and whose
words line up one-to-one with the sentence asked for. Each line written is

  meant<TAB>typed<TAB>median gap (ms)<TAB>gaps<TAB>holds<TAB>overlaps

`gaps` has one group per typed word, groups separated by spaces, values by commas: for every character of the
word the time in ms since the key before it went down (-1 for the first key of the sentence), then one more
value for the key that ended the word. `holds` is how long each key was held, and `overlaps` is 1 where a key
went down before the one before it had come up. The median is over every gap in the sentence.

  learn.tsv  60% of the development sentences: to learn from
  tune.tsv   the other 40%: to measure against while developing
  test.tsv   every sentence of the unseen half: not to be looked at until a result is reported

The dataset (https://userinterfaces.aalto.fi/136Mkeystrokes/) is free for non-commercial use with attribution
(Dhakal, Feit, Kristensson and Oulasvirta, CHI 2018). Keep OUT_DIR outside the repository: nothing written here
belongs in it.
"""
import collections, os, random, re, statistics, sys, zipfile

src, prepared, out_dir = sys.argv[1], sys.argv[2], sys.argv[3]
limit = int(sys.argv[4]) if len(sys.argv) > 4 else None
os.makedirs(out_dir, exist_ok=True)
WORD = re.compile(r"^[A-Za-z]+(?:'[A-Za-z]+)*$")
TYPED = re.compile(r"^[A-Za-z';,.\[\]\\/-]*$")
EDGE = ".,!?;:\"()"
MODIFIERS = (16, 17, 18, 20, 91, 93)
MODIFIER_NAMES = ("SHIFT", "CAPS_LOCK", "CTRL", "ALT")


def strip(w):
    return w.strip(EDGE).replace("’", "'")


def words_of(text):
    return [w for w in (strip(w) for w in text.split()) if w]


def close(a, b):
    a, b = a.lower(), b.lower()
    if abs(len(a) - len(b)) > 3: return False
    common = sum((collections.Counter(a) & collections.Counter(b)).values())
    return common >= max(1, min(len(a), len(b)) - 3)


# The same split as prepare_real_typing.py: sentences in sorted order, shuffled with seed 7, first half to develop
# against. Anything that file put in bench-test.tsv is unseen whatever happens here.
random.seed(7)
prompts = sorted({l.split("\t")[0].lower() for l in open(os.path.join(prepared, "final.tsv")) if l.strip()})
random.shuffle(prompts)
half = len(prompts) // 2
dev, unseen = prompts[:half], set(prompts[half:])
in_test_file = {l.split("\t")[0].lower() for l in open(os.path.join(prepared, "bench-test.tsv")) if l.strip()}
in_dev_file = {l.split("\t")[0].lower() for l in open(os.path.join(prepared, "bench-dev.tsv")) if l.strip()}
assert in_test_file <= unseen and not (in_dev_file & unseen), "the split does not match prepare_real_typing.py"
unseen |= in_test_file
dev = [p for p in dev if p not in unseen]
random.seed(11)
random.shuffle(dev)
learn = set(dev[:len(dev) * 6 // 10])
tune = set(dev[len(dev) * 6 // 10:])

files = {name: open(os.path.join(out_dir, name + ".tsv"), "w") for name in ("learn", "tune", "test")}
counts = collections.Counter()
with zipfile.ZipFile(src) as z:
    names = [n for n in z.namelist() if n.endswith("_keystrokes.txt")]
    for name in names[:limit]:
        try:
            text = z.read(name).decode("utf-8", "replace")
        except Exception:
            continue
        sections = collections.OrderedDict()
        for line in text.split("\n")[1:]:
            p = line.rstrip("\r").split("\t")
            if len(p) < 9: continue
            try: press, release, code = int(p[5]), int(p[6]), int(p[8])
            except ValueError:
                sections.setdefault(p[1], [p[2], [], p[3], True])[3] = False
                continue
            sections.setdefault(p[1], [p[2], [], p[3], True])[1].append((press, release, p[7], code))
        for target, rows, final, sound in sections.values():
            counts["sentences"] += 1
            want = words_of(target)
            if not sound or len(want) < 3 or not all(WORD.match(w) for w in want): continue
            prompt = " ".join(want).lower()
            which = "test" if prompt in unseen else "learn" if prompt in learn else "tune" if prompt in tune else None
            if which is None: continue
            rows.sort(key=lambda r: r[0])
            if any(code in (8, 46) or letter == "BKSP" for _, _, letter, code in rows): continue
            counts["no backspace"] += 1
            keys = []  # (character, press, release)
            for press, release, letter, code in rows:
                if code in MODIFIERS or letter in MODIFIER_NAMES: continue
                ch = " " if code == 32 or letter == " " else letter
                if len(ch) != 1: keys = None; break
                keys.append((ch, press, release))
            if not keys or "".join(k[0] for k in keys).strip() != final.strip(): continue
            counts["keys add up to the text"] += 1
            gaps = [-1] + [keys[i][1] - keys[i - 1][1] for i in range(1, len(keys))]
            holds = [max(0, min(k[2] - k[1], 9999)) for k in keys]
            overlaps = [0] + [1 if keys[i][1] < keys[i - 1][2] else 0 for i in range(1, len(keys))]
            if len(gaps) < 8 or any(g < 0 for g in gaps[1:]): continue
            median = statistics.median(gaps[1:])
            if median <= 0: continue
            # Words with the positions of their characters, edge punctuation stripped as the benchmark does.
            got, i, n = [], 0, len(keys)
            while i < n:
                if keys[i][0].isspace(): i += 1; continue
                j = i
                while j < n and not keys[j][0].isspace(): j += 1
                a, b = i, j
                while a < b and keys[a][0] in EDGE: a += 1
                while b > a and keys[b - 1][0] in EDGE: b -= 1
                if b > a: got.append((a, b))
                i = j
            typed = ["".join(keys[k][0] for k in range(a, b)).replace("’", "'") for a, b in got]
            if len(typed) != len(want) or not all(TYPED.match(w) for w in typed): continue
            if not all(close(a, b) for a, b in zip(want, typed)): continue
            def column(values):
                return " ".join(",".join(str(min(values[k], 9999)) for k in range(a, b + 1) if k < n) for a, b in got)
            files[which].write("\t".join([" ".join(want), " ".join(typed), str(int(median)), column(gaps), column(holds),
                                          column(overlaps)]) + "\n")
            counts[which] += 1
            if [w.lower() for w in want] != [w.lower() for w in typed]: counts[which + " with a mistake"] += 1
for f in files.values(): f.close()
print(f"different sentences: learn {len(learn)}, tune {len(tune)}, unseen {len(unseen)}")
for key, value in counts.items(): print(f"{key}: {value}")
