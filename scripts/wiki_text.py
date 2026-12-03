#!/usr/bin/env python3
"""Turns a Wikipedia search-index dump into plain text, one sentence per line, for build_ngrams.py.

  curl -sL https://dumps.wikimedia.org/other/cirrus_search_index/DATE/index_name=enwiki_content/FILE.json.bz2 \
    | bzip2 -dc | python3 scripts/wiki_text.py | python3 scripts/build_ngrams.py Data OUT_DIR

The dump is JSON lines; each article has a "text" field that is already free of markup. Only articles
(namespace 0) are used. The text ends with the article's reference list, so lines of fewer than five words
and lines that start "Retrieved" or "Archived from" are left out. Wikipedia text is CC BY-SA 4.0 (https://dumps.wikimedia.org/legal.html).
A line that should be an article but is not valid JSON (a cut-short or damaged file) stops it with a non-zero exit.
"""
import json, re, sys

# A sentence ends at . ! or ? (and any closing quote or bracket) followed by a space and a capital or digit.
END = re.compile(r"""[.!?]["')\]]*\s+(?=["'(\[]?[A-Z0-9])""")
# ...unless the full stop belongs to an initial or one of these abbreviations.
ABBREVIATION = re.compile(r"(?:\b[A-Z]|\b(?:Mr|Mrs|Ms|Dr|St|Jr|Sr|Prof|Rev|Gen|Col|Lt|Sgt|Capt|Gov|Sen|Rep|Mt|Ft|"
                          r"No|vs|etc|Inc|Co|Ltd|Corp|ca|cf|approx|est|Bros|Ave|Blvd))\.$")


def sentences(text):
    for paragraph in text.split("\n"):
        start = 0
        for m in END.finditer(paragraph):
            if paragraph[m.start()] == "." and ABBREVIATION.search(paragraph, max(start, m.start() - 8), m.start() + 1):
                continue
            yield paragraph[start:m.end()]
            start = m.end()
        if start < len(paragraph): yield paragraph[start:]


def main():
    out = sys.stdout
    for line in sys.stdin.buffer:
        if not line.startswith(b'{"page_id"') and b'"text"' not in line: continue
        try: page = json.loads(line)
        except ValueError: sys.exit(f"wiki_text: a line of the dump is not valid JSON (damaged or cut short): {line[:80]!r}")
        text = page.get("text")
        if not text or page.get("namespace") not in (0, "0"): continue
        for s in sentences(text):
            s = s.strip()
            if s.count(" ") >= 4 and not s.startswith(("Retrieved ", "Archived from")): out.write(s + "\n")


if __name__ == "__main__":
    main()
