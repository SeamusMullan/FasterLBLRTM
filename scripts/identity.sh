#!/bin/bash
# Byte-identity of default mode (layer workers + RAM files + parallel plot) against the
# plain serial path (1 worker, no RAM files, 1 plot thread) for every case.
H=$(cd "$(dirname "$0")/.." && pwd)
W=${WORK_DIR:-/tmp/fl_identity}; mkdir -p "$W"
rc=0
for d in "$H"/tests/cases/*/; do
  c=$(basename "$d"); [ -e "$d/TAPE3" ] || continue
  FASTER_LBLRTM_LAYER_THREADS=1 FASTER_LBLRTM_NO_RAMFILES=1 FASTER_LBLRTM_PLOT_THREADS=1 "$H/scripts/run_case.sh" "$H/build/lblrtm" "$d" "$W/a_$c" >/dev/null
  "$H/scripts/run_case.sh" "$H/build/lblrtm" "$d" "$W/b_$c" >/dev/null
  ok=yes
  for t in TAPE27 TAPE28; do
    if [ ! -s "$W/a_$c/$t" ] || [ ! -s "$W/b_$c/$t" ]; then ok="NO(missing output)"; continue; fi
    cmp <(sed '2d' "$W/a_$c/$t") <(sed '2d' "$W/b_$c/$t") >/dev/null || ok=NO
  done
  [ $ok = yes ] || rc=1
  printf "%-22s identical=%s\n" "$c" "$ok"
done
exit $rc
