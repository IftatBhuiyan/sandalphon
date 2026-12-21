#!/bin/bash
cd "$1"; E=.build/release/sandalphon-eval; A=$HOME/.cache/sandalphon-work/aalto/all
$E Data --real $A/bench-dev-small.tsv | awk '/typed is not a word/{printf "nonword %s/%s ", $9,$11} /typed is a word/{printf "realword %s/%s ", $9,$11} /^real typing/{printf "| ALL fixed %s wrong %s damaged %s %s ", $6,$8,$16,$17} /sentences with a mistake/{printf "| right %s untouched %s\n", $9, $17}'
