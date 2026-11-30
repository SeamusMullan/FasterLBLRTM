#!/bin/bash
# usage: check_case.sh <ref-work-dir> <new-work-dir> [tol]
# FAILS if no spectrum file pair was compared, or either file is missing/empty.
H=$(dirname "$(readlink -f "$0")")/../tests/compare_spectra.py
rc=0; n=0
for t in TAPE27 TAPE28; do
  if [ ! -s "$1/$t" ] || [ ! -s "$2/$t" ]; then echo "$t: MISSING or empty (ref=$([ -s "$1/$t" ] && echo ok || echo no) new=$([ -s "$2/$t" ] && echo ok || echo no))"; rc=1; continue; fi
  n=$((n+1))
  echo -n "$t: "; python3 -I "$H" "$1/$t" "$2/$t" ${3:+--tol $3} | tr '\n' ' '; echo
  python3 -I "$H" "$1/$t" "$2/$t" ${3:+--tol $3} >/dev/null || rc=1
done
[ $n -eq 2 ] || rc=1
exit $rc
