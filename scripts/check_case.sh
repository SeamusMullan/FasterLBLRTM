#!/bin/bash
# usage: check_case.sh <ref-work-dir> <new-work-dir> [tol]
# Compares every spectrum file the REFERENCE produced (TAPE27 and/or TAPE28).
# FAILS if the reference produced none, or if a reference file is missing/empty in the new output.
H=$(dirname "$(readlink -f "$0")")/../tests/compare_spectra.py
rc=0; n=0
for t in TAPE27 TAPE28; do
  [ -s "$1/$t" ] || continue                       # reference did not produce this file: nothing to compare
  if [ ! -s "$2/$t" ]; then echo "$t: MISSING or empty in new output"; rc=1; continue; fi
  n=$((n+1))
  echo -n "$t: "; python3 -I "$H" "$1/$t" "$2/$t" ${3:+--tol $3} | tr '\n' ' '; echo
  python3 -I "$H" "$1/$t" "$2/$t" ${3:+--tol $3} >/dev/null || rc=1
done
[ $n -ge 1 ] || { echo "no reference spectrum files"; rc=1; }
exit $rc
