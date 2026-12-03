#!/bin/bash
# Downloads the text the conversational model is counted from, and checks every file before it is used.
#   scripts/fetch_corpora.sh DIR [WIKI_DATE]
# DIR gets en.txt.gz (all of OpenSubtitles 2018 English, 3.7 GB) and every fifth file of the English Wikipedia
# search-index dump of WIKI_DATE (14 files, about 8.8 GB). Each file is checked against the size the server gives,
# against its MD5 when the server publishes one (OPUS does, as the ETag; Wikimedia publishes none for these
# dumps), and for a clean end of archive (gzip -t, bzip2 -t). Only a file that passes gets its final name, and a
# file already under its final name is checked again the same way on every run, so a damaged or partial file is
# never counted. A download that fails or does not pass is deleted (NAME.part is not kept), and any failure
# stops the script with a non-zero exit.
set -euo pipefail
DIR=${1:?usage: scripts/fetch_corpora.sh DIR [WIKI_DATE]}
DATE=${2:-20261129}
OS=https://object.pouta.csc.fi/OPUS-OpenSubtitles/v2018/mono/en.txt.gz
W=https://dumps.wikimedia.org/other/cirrus_search_index/$DATE/index_name=enwiki_content
mkdir -p "$DIR"

PART=
trap 'if [[ -n $PART ]]; then rm -f "$PART"; fi' EXIT  # a download that did not pass every check is not kept
fail() { echo "fetch_corpora: $*" >&2; exit 1; }

# check URL FILE NAME: FILE has the size the server gives for URL, its MD5 if published, and a clean archive end.
check() {
  local url=$1 file=$2 name=$3 headers size etag got
  headers=$(curl -sfIL --retry 5 "$url" | tr -d '\r') || fail "cannot reach $url"
  size=$(awk 'tolower($1)=="content-length:" {n=$2} END {print n}' <<<"$headers")
  etag=$(awk 'tolower($1)=="etag:" {e=$2} END {gsub(/"/, "", e); print e}' <<<"$headers")
  [[ $size =~ ^[0-9]+$ ]] || fail "$url: the server gives no size, so a partial download could not be told apart"
  got=$(stat -f %z "$file")
  [[ $got == "$size" ]] || fail "$name: $got bytes, the server says $size"
  if [[ $etag =~ ^[0-9a-f]{32}$ ]]; then
    [[ $(md5 -q "$file") == "$etag" ]] || fail "$name: MD5 does not match the published $etag"
  fi
  case $file in
    *.gz|*.gz.part) gzip -t "$file" || fail "$name: not a complete gzip file" ;;
    *.bz2|*.bz2.part) bzip2 -t "$file" || fail "$name: not a complete bzip2 file" ;;
  esac
}

fetch() {
  local url=$1 out=$DIR/$2
  if [[ -f $out ]]; then
    check "$url" "$out" "$2 (already here; delete it to download it again)"
    echo "have $2, checked again" >&2
    return
  fi
  echo "downloading $2" >&2
  PART=$out.part
  curl -sSfL --retry 10 --retry-all-errors --retry-delay 5 -C - -o "$PART" "$url" || fail "$url: download failed"
  check "$url" "$PART" "$2"
  mv "$PART" "$out"
  PART=
  echo "checked $2" >&2
}

fetch "$OS" en.txt.gz
for i in 00 05 10 15 20 25 30 35 40 45 50 55 60 65; do
  fetch "$W/enwiki_content-$DATE-000$i.json.bz2" "enwiki_content-$DATE-000$i.json.bz2"
done
echo "all files downloaded and checked in $DIR" >&2
