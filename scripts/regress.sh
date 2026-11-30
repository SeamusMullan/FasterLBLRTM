#!/bin/bash
# Regression + timing against the molecfit-equivalent baseline binary
# (LBLRTM 12.8 gfortran sgl, no -O flag).  usage: regress.sh [case ...]
H=$(cd "$(dirname "$0")/.." && pwd)
BASE=${BASE_BIN:?set BASE_BIN to the STOCK lblrtm binary of the same LBLRTM version (for molecfit: lblrtm.stock in its bin dir)}
WORK=${WORK_DIR:-/tmp/fl_regress}; mkdir -p "$WORK"
CASES=${@:-$(ls "$H/tests/cases")}
rc=0
printf "%-16s %10s %10s %8s  %s\n" case baseline_s new_s speedup accuracy
for c in $CASES; do
  [ -e "$H/tests/cases/$c/TAPE3" ] || continue
  if [ ! -f "$WORK/base_$c/time.txt" ]; then "$H/scripts/run_case.sh" "$BASE" "$H/tests/cases/$c" "$WORK/base_$c" >/dev/null || { printf "%-16s BASELINE RUN FAILED\n" "$c"; rc=1; continue; }; fi
  tn=$("$H/scripts/run_case.sh" "$H/build/lblrtm" "$H/tests/cases/$c" "$WORK/new_$c") || { printf "%-16s RUN FAILED\n" "$c"; rc=1; continue; }
  tb=$(cat "$WORK/base_$c/time.txt")
  wb=$(echo "$tb" | sed 's/wall=\([0-9.]*\).*/\1/'); wn=$(echo "$tn" | sed 's/wall=\([0-9.]*\).*/\1/')
  acc=$("$H/scripts/check_case.sh" "$WORK/base_$c" "$WORK/new_$c" >"$WORK/acc_$c.txt" && echo PASS || { rc=1; echo FAIL; })
  printf "%-16s %10s %10s %7.1fx  %s\n" "$c" "$wb" "$wn" "$(python3 -c "print($wb/$wn)")" "$acc"
done
exit $rc
