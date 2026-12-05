#!/bin/bash
# Measures every square of the grid Sandalphon can lean over (Sources/TypeEngine/Steering.swift) and writes the figures the skill
# map in the settings window draws: Sources/TypeEngine/SkillMapFigures.swift.
#
#   scripts/skill-map.sh BENCH.tsv      the real-typing benchmark file, development half (never the test half)
#
# Run it again whenever the engine or its data changed what it corrects, and before every release, so the map
# shows what this version does. The figures come from public typing research; nothing in them is about a user.
# JOBS=n runs n measurements at once (default 6). 49 measurements: about an hour on eight cores.
set -euo pipefail
cd "$(dirname "$0")/.."
BENCH="${1:?usage: scripts/skill-map.sh BENCH.tsv (the development half of the real-typing benchmark)}"
[[ -s "$BENCH" ]] || { echo "cannot read $BENCH" >&2; exit 1; }
case "$BENCH" in *test*) echo "that looks like the test half; it is read once per release, by the scorecard only" >&2; exit 1;; esac
# The grid: bold or careful with typos, by bold or careful with wrong words, -3 to 3 each.
LEANINGS=""
for t in -3 -2 -1 0 1 2 3; do for w in -3 -2 -1 0 1 2 3; do LEANINGS="$LEANINGS t${t}w${w}"; done; done

CACHE=.cache/benchmark
mkdir -p "$CACHE"
# The same two lists scripts/benchmark.sh uses: first names in lowercase, and a sample of rare dictionary words.
[[ -s "$CACHE/names_lower.txt" ]] || tr 'A-Z' 'a-z' < /usr/share/dict/propernames > "$CACHE/names_lower.txt"
[[ -s "$CACHE/rare.txt" ]] || awk 'length($0)>=5 && /^[a-z]+$/' /usr/share/dict/words | awk 'NR%60==0' > "$CACHE/rare.txt"

swift build ${SWIFT_BUILD_FLAGS:-} -c release --product sandalphon-eval >/dev/null
export EVAL=.build/release/sandalphon-eval BENCH CACHE
export WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
# The reader of sentences is part of what the app does, so it is part of what is measured.
xcrun coremlcompiler compile Data/judge.mlpackage "$WORK" >/dev/null
cp Data/judge_vocab.txt "$WORK/"

measure() {
  local name="$1" out
  out="$("$EVAL" Data --real "$BENCH" --judge "$WORK" --steer "$name")"
  local typos wrong messy changes names rare
  typos="$(awk '/mistakes that are not words, fixed/ {print $7+0}' <<<"$out")"
  wrong="$(awk '/mistakes that are real words, fixed/ {print $7+0}' <<<"$out")"
  messy="$(awk '/^  several slips/ {print $5+0}' <<<"$out")"
  changes="$(awk '/wrong changes per 1,000 words typed/ {print $7+0}' <<<"$out")"
  names="$("$EVAL" Data --unknown "$CACHE/names_lower.txt" --steer "$name" | tail -1 | sed -E 's/.*\(([0-9.]+)%\).*/\1/')"
  rare="$("$EVAL" Data --unknown "$CACHE/rare.txt" --steer "$name" | tail -1 | sed -E 's/.*\(([0-9.]+)%\).*/\1/')"
  for v in "$typos" "$wrong" "$messy" "$changes" "$names" "$rare"; do
    [[ "$v" =~ ^[0-9]+(\.[0-9]+)?$ ]] || { echo "$name: a figure is missing" >&2; exit 1; }
  done
  printf '        "%s": SkillFigures(typos: %s, wrongWords: %s, messyWords: %s, wrongChanges: %s, namesChanged: %s, rareChanged: %s),\n' \
    "$name" "$typos" "$wrong" "$messy" "$changes" "$names" "$rare" > "$WORK/$name.line"
}
export -f measure
echo $LEANINGS | tr ' ' '\n' | xargs -P "${JOBS:-6}" -I{} bash -c 'measure {}'

OUT=Sources/TypeEngine/SkillMapFigures.swift
{
  cat <<'EOF'
// Written by scripts/skill-map.sh: do not edit by hand. Each square of the grid Sandalphon can lean over, measured on the
// development half of the real-typing benchmark (136M Keystrokes dataset, Dhakal et al., CHI 2018) with the
// reader of sentences, and on two lists of words the dictionary does not know. See docs/BENCHMARKS.md.

extension SkillMap {
    public static let figures: [String: SkillFigures] = [
EOF
  for name in $LEANINGS; do
    [[ -s "$WORK/$name.line" ]] || { echo "no figures for $name" >&2; exit 1; }
    cat "$WORK/$name.line"
  done
  echo "    ]"
  echo "}"
} > "$OUT.part"
mv "$OUT.part" "$OUT"
echo "wrote $OUT"
