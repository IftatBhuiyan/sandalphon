#!/bin/bash
# Counts, mixes and packs the conversational model (conv_vocab.txt, conv2.bin, conv3.bin) from the files that
# scripts/fetch_corpora.sh downloaded and checked.
#   [WIKI_DATE=20261129] scripts/build_conv_model.sh CORPORA_DIR WORK_DIR [MIN_PAIR=181] [MIN_TRIPLE=167] [OUT=Data]
# CORPORA_DIR must hold one Wikipedia snapshot; if it holds files of more than one, name it with WIKI_DATE.
# WORK_DIR gets the complete counts of each source (dialogue/, wikipedia/) and the mix (counts/), up to about
# 25 GB while the counting runs. Nothing in it is needed once the model is built, so it can then be deleted.
# Any failed step (a damaged archive, a failed chunk, a bad line) stops the build with a non-zero exit before
# anything is written to OUT.
set -euo pipefail
cd "$(dirname "$0")/.."
C=${1:?usage: scripts/build_conv_model.sh CORPORA_DIR WORK_DIR [MIN_PAIR] [MIN_TRIPLE] [OUT]}
WORK=${2:?usage: scripts/build_conv_model.sh CORPORA_DIR WORK_DIR [MIN_PAIR] [MIN_TRIPLE] [OUT]}
MIN2=${3:-181} MIN3=${4:-167} OUT=${5:-Data}
fail() { echo "build_conv_model: $*" >&2; exit 1; }

DATES=$(find "$C" -maxdepth 1 -name 'enwiki_content-*.json.bz2' | sed -E 's/.*enwiki_content-([0-9]+)-.*/\1/' | sort -u)
DATE=${WIKI_DATE:-$DATES}
[[ -n $DATE ]] || fail "no Wikipedia files in $C (run scripts/fetch_corpora.sh $C)"
[[ $DATE =~ ^[0-9]+$ ]] || fail "$C holds more than one Wikipedia snapshot ($(echo $DATES)); name one with WIKI_DATE=..."
WIKI=("$C"/enwiki_content-"$DATE"-000{00,05,10,15,20,25,30,35,40,45,50,55,60,65}.json.bz2)
for f in "$C/en.txt.gz" "${WIKI[@]}"; do
  [[ -f $f ]] || fail "missing $f (run scripts/fetch_corpora.sh $C $DATE)"
done
mkdir -p "$WORK"

# Counts are given their final name (WORK/SOURCE) only after the whole source was read and counted without an
# error, next to a manifest of what they were counted from: the snapshot, the vocabulary files and every input
# (name, size, MD5). They are reused only while that manifest still matches; otherwise they are counted again.
# Only folders that build_ngrams.py made (they hold a .build_ngrams file) are ever deleted.
remove() {
  [[ -e $1 ]] || return 0
  [[ -f $1/.build_ngrams ]] || fail "$1 was not made by build_ngrams.py; move it away and run again"
  rm -rf "$1"
}
trap 'for d in "$WORK/dialogue.part" "$WORK/wikipedia.part"; do [[ -f $d/.build_ngrams ]] && rm -rf "$d"; done; true' EXIT  # a failed count is not kept
manifest() {
  echo "source $1"; shift
  for f in Data/unigrams.txt Data/wordlist.txt Data/extra.txt Data/modern.txt "$@"; do
    echo "$(basename "$f") $(stat -f %z "$f") $(md5 -q "$f")"
  done
}
current() { [[ -f $WORK/$1/.build_ngrams && -f $WORK/$1/tri.txt && $(cat "$WORK/$1/manifest.txt" 2>/dev/null) == "$2" ]]; }
publish() { printf '%s\n' "$2" > "$WORK/$1.part/manifest.txt"; remove "$WORK/$1"; mv "$WORK/$1.part" "$WORK/$1"; }

# Every count of each source, with no cut-off: the cut-off comes after mixing.
M=$(manifest "OpenSubtitles v2018 en" "$C/en.txt.gz")
if current dialogue "$M"; then echo "dialogue: counts match their manifest, reused" >&2; else
  remove "$WORK/dialogue.part"
  gunzip -c "$C/en.txt.gz" | python3 scripts/build_ngrams.py Data "$WORK/dialogue.part"
  publish dialogue "$M"
fi
M=$(manifest "enwiki_content $DATE" "${WIKI[@]}")
if current wikipedia "$M"; then echo "wikipedia: counts match their manifest, reused" >&2; else
  remove "$WORK/wikipedia.part"
  for f in "${WIKI[@]}"; do bzip2 -dc "$f" || exit 1; done \
    | python3 scripts/wiki_text.py | python3 scripts/build_ngrams.py Data "$WORK/wikipedia.part" --jobs 2
  publish wikipedia "$M"
fi

# 70% dialogue, 30% encyclopedia, on the scale of the dialogue counts.
DIALOGUE_WORDS=$(awk '{n += $2} END {printf "%d", n}' "$WORK/dialogue/uni.txt")
python3 scripts/mix_counts.py Data "$WORK/counts" "$DIALOGUE_WORDS" "$WORK/dialogue:70" "$WORK/wikipedia:30"

# Keep pairs and triples seen MIN_PAIR and MIN_TRIPLE times, written on the scale of 126 million words.
python3 scripts/build_model.py "$WORK/counts" "$OUT" "$MIN2" "$MIN3" 125809898
ls -l "$OUT/conv_vocab.txt" "$OUT/conv2.bin" "$OUT/conv3.bin"
