#!/bin/bash
# usage: check_case.sh <ref-work-dir> <new-work-dir> [tol]
H=$(dirname "$(readlink -f "$0")")/../tests/compare_spectra.py
rc=0
for t in TAPE27 TAPE28; do
  [ -f "$1/$t" ] || continue
  echo -n "$t: "; python3 -I "$H" "$1/$t" "$2/$t" ${3:+--tol $3} | tr '\n' ' '; echo
  python3 -I "$H" "$1/$t" "$2/$t" ${3:+--tol $3} >/dev/null || rc=1
done
exit $rc
