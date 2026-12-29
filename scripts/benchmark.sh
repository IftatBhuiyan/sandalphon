#!/bin/bash
# Measures correction quality. Downloads two public misspelling test sets on first run (not redistributed).
#   scripts/benchmark.sh            summary
#   scripts/benchmark.sh --verbose  with examples of each kind of failure
# SANDALPHON_DATA=DIR measures another copy of the Data folder (to try out new language data).
# SWIFT_BUILD_FLAGS is passed to swift build (for example --disable-keychain on a machine with no one at it).
# SANDALPHON_EVAL_BUILT=1 uses the sandalphon-eval that `swift test -c release` has just built (CI does this);
# building it again compiles the engine a second time, because the tests use different compiler flags.
set -euo pipefail
cd "$(dirname "$0")/.."
CACHE=.cache/benchmark
mkdir -p "$CACHE"
for f in spell-testset1.txt spell-testset2.txt; do
  [[ -s "$CACHE/$f" ]] || { curl -sfL -o "$CACHE/$f.part" "https://norvig.com/$f" && mv "$CACHE/$f.part" "$CACHE/$f"; }
done
[[ -s "$CACHE/holbrook-tagged.dat" ]] || { curl -sfL -o "$CACHE/holbrook-tagged.dat.part" "https://www.dcs.bbk.ac.uk/~ROGER/holbrook-tagged.dat" \
  && mv "$CACHE/holbrook-tagged.dat.part" "$CACHE/holbrook-tagged.dat"; }
# Valid words the dictionary does not know: lowercase first names, and a sample of rare dictionary words.
[[ -s "$CACHE/names_lower.txt" ]] || tr 'A-Z' 'a-z' < /usr/share/dict/propernames > "$CACHE/names_lower.txt"
[[ -s "$CACHE/rare.txt" ]] || awk 'length($0)>=5 && /^[a-z]+$/' /usr/share/dict/words | awk 'NR%60==0' > "$CACHE/rare.txt"
EVAL=.build/release/sandalphon-eval
[[ -n "${SANDALPHON_EVAL_BUILT:-}" && -x "$EVAL" ]] || swift build ${SWIFT_BUILD_FLAGS:-} -c release --product sandalphon-eval >/dev/null
DATA="${SANDALPHON_DATA:-Data}"
echo "== Slips of the fingers on common words (synthetic) =="
$EVAL "$DATA" | grep -E "real words changed|synthetic slips|per word|misspellings fixed" | cut -c1-160
echo "== Long words typed with several slips at once (synthetic) =="
$EVAL "$DATA" --multi "$@" | grep -A2 "slip(s)" | cut -c1-200
echo "== Human misspellings, no context (Birkbeck sets via norvig.com) =="
for f in spell-testset1.txt spell-testset2.txt; do $EVAL "$DATA" --testset "$CACHE/$f" "$@" | tail -n +2; done
echo "== Misspellings in context (Holbrook: schoolchildren's writing, a hard set) =="
$EVAL "$DATA" --context "$CACHE/holbrook-tagged.dat" "$@" | tail -n +3
echo "== Valid words it does not know (lower is better) =="
echo "first names, lowercase: $($EVAL "$DATA" --unknown "$CACHE/names_lower.txt" "$@" | tail -n +2)"
echo "rare dictionary words:  $($EVAL "$DATA" --unknown "$CACHE/rare.txt" "$@" | tail -n +2)"
if [[ -n "${SANDALPHON_HELDOUT:-}" ]]; then
  echo "== Typing without looking: random slips in held-out sentences, through a whole session =="
  $EVAL "$DATA" --blind "$SANDALPHON_HELDOUT" | tail -n +3
  echo "== Engine work per keystroke over a whole typing session (held-out sentences) =="
  $EVAL "$DATA" --session-speed "$SANDALPHON_HELDOUT" | tail -2
  echo "== Going back to fix earlier words (held-out sentences) =="
  $EVAL "$DATA" --retro "$SANDALPHON_HELDOUT" | grep -E "^correct|^planted"
  echo "== Confusable real words (their/there, your/you're...) in held-out sentences =="
  $EVAL "$DATA" --confusables "$SANDALPHON_HELDOUT" | tail -n +2
fi
if [[ -n "${SANDALPHON_REAL:-}" ]]; then
  echo "== Real typing: mistakes real people left in finished sentences =="
  $EVAL "$DATA" --real "$SANDALPHON_REAL" | tail -n +2
fi
