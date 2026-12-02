#!/bin/bash
# Downloads the text the conversational model is counted from, and checks every file before it is used.
#   scripts/fetch_corpora.sh DIR [WIKI_DATE]
# DIR gets en.txt.gz (all of OpenSubtitles 2018 English, 3.7 GB) and every fifth file of the English Wikipedia
# search-index dump of WIKI_DATE (14 files, about 8.8 GB). Each file is checked against the size the server gives,
# against its MD5 when the server publishes one (OPUS does, as the ETag; Wikimedia publishes none for these
# dumps), and for a clean end of archive (gzip -t, bzip2 -t). Only a file that passes gets its final name, so a
# partial or broken download is never counted; it stays as NAME.part and the next run resumes it. Any failure
# stops the script with a non-zero exit.
set -euo pipefail
DIR=${1:?usage: scripts/fetch_corpora.sh DIR [WIKI_DATE]}
DATE=${2:-20261129}
OS=https://object.pouta.csc.fi/OPUS-OpenSubtitles/v2018/mono/en.txt.gz
W=https://dumps.wikimedia.org/other/cirrus_search_index/$DATE/index_name=enwiki_content
mkdir -p "$DIR"

fail() { echo "fetch_corpora: $*" >&2; exit 1; }

fetch() {
  local url=$1 out=$DIR/$2 headers size etag got
  if [[ -f $out ]]; then echo "have $2 (checked when it was downloaded)" >&2; return; fi
  headers=$(curl -sfIL --retry 5 "$url" | tr -d '\r') || fail "cannot reach $url"
  size=$(awk 'tolower($1)=="content-length:" {n=$2} END {print n}' <<<"$headers")
  etag=$(awk 'tolower($1)=="etag:" {e=$2} END {gsub(/"/, "", e); print e}' <<<"$headers")
  [[ $size =~ ^[0-9]+$ ]] || fail "$url: the server gives no size, so a partial download could not be told apart"
  echo "downloading $2 ($size bytes)" >&2
  curl -sSfL --retry 10 --retry-all-errors --retry-delay 5 -C - -o "$out.part" "$url" || fail "$url: download failed"
  got=$(stat -f %z "$out.part")
  [[ $got == "$size" ]] || fail "$2: $got bytes, the server says $size"
  if [[ $etag =~ ^[0-9a-f]{32}$ ]]; then
    [[ $(md5 -q "$out.part") == "$etag" ]] || fail "$2: MD5 does not match the published $etag"
  fi
  case $out in
    *.gz) gzip -t "$out.part" || fail "$2: not a complete gzip file" ;;
    *.bz2) bzip2 -t "$out.part" || fail "$2: not a complete bzip2 file" ;;
  esac
  mv "$out.part" "$out"
  echo "checked $2" >&2
}

fetch "$OS" en.txt.gz
for i in 00 05 10 15 20 25 30 35 40 45 50 55 60 65; do
  fetch "$W/enwiki_content-$DATE-000$i.json.bz2" "enwiki_content-$DATE-000$i.json.bz2"
done
echo "all files downloaded and checked in $DIR" >&2
