#!/bin/bash
cd $HOME/.cache/sandalphon-work/long
E=.build/release/sandalphon-eval; C=.cache/benchmark
mu=$($E Data --multi | grep "slip(s)" | awk '{printf "%s/%s ", $9,$11}')
m=$($E Data --testset $C/missp-set.txt --lengths | grep -E "5-7|8-10|11\+" | awk '{printf "%s/%s ", $5,$7}')
a=$($E Data --testset $C/aspell-set.txt | tail -1 | awk '{print $5 $11}')
t2=$($E Data --testset $C/spell-testset2.txt | tail -1 | awk '{print $5 $11}')
n=$($E Data --unknown $C/names_lower.txt | tail -1 | grep -o "([0-9.]*%)")
r=$($E Data --unknown $C/rare.txt | tail -1 | grep -o "([0-9.]*%)")
j=$($E Data --unknown ../rare-long.txt | tail -1 | grep -o "([0-9.]*%)")
s=$($E Data | grep -E "synthetic|per word" | awk '{printf "%s %s %s|", $1,$5,$7}')
echo "multi1/2/3 fix/wrong: $mu| missp5-7,8-10,11+: $m| aspell $a t2 $t2 | names $n rare $r rare-long $j | $s"
