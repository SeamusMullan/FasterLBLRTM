#!/bin/bash
# Validate a FasterLBLRTM (12.11) binary against the stock molecfit LBLRTM on REAL captured molecfit calls.
# usage: STOCK=<stock lblrtm> CAP=<capture dir> [OURS=<binary>] regress_molecfit.sh
# CAP holds call_*/ dirs each with TAPE5 and a TAPE3 link, captured with benchmarks/molecfit/lblrtm_wrapper.sh
# (LBL_CAPTURE=<dir> LBL_CAPTURE_MAX=40 while running molecfit_model).
F=$(cd "$(dirname "$0")/.." && pwd)
OURS=${OURS:-$F/build/lblrtm}
STOCK=${STOCK:?set STOCK to the stock molecfit lblrtm (renamed lblrtm.stock)}
CAP=${CAP:?set CAP to the directory of captured call_*/ dirs}
W=/tmp/fl_fullcap; mkdir -p $W
n=0; acc_fail=0; id_fail=0; ts=0; to=0; worst=0
for d in $CAP/call_*; do
  c=$(basename $d); n=$((n+1))
  s=$($F/scripts/run_case.sh $STOCK $d $W/s) || { echo "stock fail $c"; continue; }
  o=$($F/scripts/run_case.sh $OURS $d $W/o) || { echo "ours fail $c"; acc_fail=$((acc_fail+1)); continue; }
  FASTER_LBLRTM_LAYER_THREADS=1 FASTER_LBLRTM_NO_RAMFILES=1 FASTER_LBLRTM_PLOT_THREADS=1 $F/scripts/run_case.sh $OURS $d $W/p >/dev/null || { echo "serial fail $c"; id_fail=$((id_fail+1)); continue; }
  $F/scripts/check_case.sh $W/s $W/o > $W/acc.txt 2>&1 || { acc_fail=$((acc_fail+1)); echo "ACC FAIL $c"; cat $W/acc.txt; }
  cmp <(sed '2d' $W/p/TAPE28) <(sed '2d' $W/o/TAPE28) >/dev/null || { id_fail=$((id_fail+1)); echo "NOT IDENTICAL $c"; }
  w=$(grep -o 'max|dV|/max|V|=[0-9.e+-]*' $W/acc.txt | head -1 | sed 's/.*=//'); worst=$(python3 -c "print(max($worst,${w:-0}))")
  ts=$(python3 -c "print($ts+$(echo $s | sed 's/wall=\([0-9.]*\).*/\1/'))"); to=$(python3 -c "print($to+$(echo $o | sed 's/wall=\([0-9.]*\).*/\1/'))")
done
echo "calls=$n  accuracy failures=$acc_fail  identity failures=$id_fail  worst max|dV|/max|V|=$worst"
echo "total wall: stock $(python3 -c "print(round($ts,1))")s  fast(default workers, run one at a time) $(python3 -c "print(round($to,1))")s"
