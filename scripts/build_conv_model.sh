#!/bin/bash
# Counts, mixes and packs the conversational model (conv_vocab.txt, conv2.bin, conv3.bin) from the files that
# scripts/fetch_corpora.sh downloaded and checked.
#   scripts/build_conv_model.sh CORPORA_DIR WORK_DIR [MIN_PAIR=181] [MIN_TRIPLE=167] [OUT=Data]
# WORK_DIR gets the complete counts of each source (dialogue/, wikipedia/) and the mix (counts/); it needs about
# 25 GB while the counting runs. Any failed step (a damaged archive, a failed chunk, a bad line) stops the build
# with a non-zero exit before anything is written to OUT.
set -euo pipefail
cd "$(dirname "$0")/.."
C=${1:?usage: scripts/build_conv_model.sh CORPORA_DIR WORK_DIR [MIN_PAIR] [MIN_TRIPLE] [OUT]}
WORK=${2:?usage: scripts/build_conv_model.sh CORPORA_DIR WORK_DIR [MIN_PAIR] [MIN_TRIPLE] [OUT]}
MIN2=${3:-181} MIN3=${4:-167} OUT=${5:-Data}
WIKI=("$C"/enwiki_content-*-000{00,05,10,15,20,25,30,35,40,45,50,55,60,65}.json.bz2)
for f in "$C/en.txt.gz" "${WIKI[@]}"; do
  [[ -f $f ]] || { echo "build_conv_model: missing $f (run scripts/fetch_corpora.sh $C)" >&2; exit 1; }
done
mkdir -p "$WORK"

# Every count of each source, with no cut-off: the cut-off comes after mixing. build_ngrams.py writes tri.txt
# only when a source is counted completely, so a source that has it is not counted again (delete the folder to
# recount, for example after the word list changes).
[[ -f $WORK/dialogue/tri.txt ]] || gunzip -c "$C/en.txt.gz" | python3 scripts/build_ngrams.py Data "$WORK/dialogue"
[[ -f $WORK/wikipedia/tri.txt ]] || for f in "${WIKI[@]}"; do bzip2 -dc "$f" || exit 1; done \
  | python3 scripts/wiki_text.py | python3 scripts/build_ngrams.py Data "$WORK/wikipedia" --jobs 2

# 70% dialogue, 30% encyclopedia, on the scale of the dialogue counts.
DIALOGUE_WORDS=$(awk '{n += $2} END {printf "%d", n}' "$WORK/dialogue/uni.txt")
python3 scripts/mix_counts.py Data "$WORK/counts" "$DIALOGUE_WORDS" "$WORK/dialogue:70" "$WORK/wikipedia:30"

# Keep pairs and triples seen MIN_PAIR and MIN_TRIPLE times, written on the scale of 126 million words.
python3 scripts/build_model.py "$WORK/counts" "$OUT" "$MIN2" "$MIN3" 125809898
ls -l "$OUT/conv_vocab.txt" "$OUT/conv2.bin" "$OUT/conv3.bin"
