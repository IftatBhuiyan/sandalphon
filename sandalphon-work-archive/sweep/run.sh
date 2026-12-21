#!/bin/bash
# usage: run.sh NAME "ENV=..."   -> one summary line
cd ~/.cache/sandalphon-work/slips
E=.build/release/sandalphon-eval; C=~/Sandalphon/.cache/benchmark; [ -d $C ] || C=.cache/benchmark
name=$1; shift
r=$(env $1 $E Data --real ~/.cache/sandalphon-work/aalto/all/bench-dev-small.tsv | grep -E "^real typing|several slips" | sed -E 's/ +/ /g' | tr '\n' '|')
f=$(env $1 $E Data --real ~/.cache/sandalphon-work/aalto/all/first-dev-small.tsv | grep -E "^real typing|several slips" | sed -E 's/ +/ /g' | tr '\n' '|')
n=$(env $1 $E Data --unknown $C/names_lower.txt | tail -1)
ra=$(env $1 $E Data --unknown $C/rare.txt | tail -1)
echo "$name [$1]
  final: $r
  first: $f
  names:$n rare:$ra"
