#!/bin/bash
cd $HOME/.cache/sandalphon-work/short
E=.build/release/sandalphon-eval; C=.cache/benchmark
b=$($E Data --blind ../held.txt | tail -5 | awk '/letters/{printf "%s:%s/%s ", $1,$6,$8} /blind/{printf "| ALL %s/%s dmg %s", $6,$8,$14}')
n=$($E Data --unknown $C/names_lower.txt | tail -1 | grep -o "([0-9.]*%)")
r=$($E Data --unknown $C/rare.txt | tail -1 | grep -o "([0-9.]*%)")
a=$($E Data --unknown ../abbr.txt --verbose | tail -2 | tr '\n' ' ' | cut -c1-160)
s=$($E Data | grep -E "synthetic" | awk '{printf "%s %s|", $5,$7}')
t2=$($E Data --testset $C/spell-testset2.txt | tail -1 | awk '{print $5 $11}')
echo "$b | names $n rare $r | t2 $t2 | syn $s"
echo "    abbr: $a"
