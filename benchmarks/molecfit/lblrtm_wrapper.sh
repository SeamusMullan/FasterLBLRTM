#!/bin/bash
# molecfit-benchmark wrapper: runs $LBL_BIN (default: stock 12.11), optionally captures inputs and logs wall time per call
M=/home/sarah/Coding/Fizix/molecfit-4.4.4
BIN=${LBL_BIN:-$M/install/bin/lblrtm.stock}
if [ -n "$LBL_CAPTURE" ] && [ -f TAPE5 ]; then
  n=$(ls "$LBL_CAPTURE" 2>/dev/null | grep -c '^call_')
  if [ "$n" -lt "${LBL_CAPTURE_MAX:-40}" ]; then
    d="$LBL_CAPTURE/call_$$_$RANDOM"; mkdir -p "$d" "$LBL_CAPTURE/tape3"
    cp TAPE5 "$d/"
    real=$(readlink -f TAPE3); key=$(echo "$real" | md5sum | cut -c1-12)
    [ -f "$LBL_CAPTURE/tape3/$key" ] || cp --reflink=auto "$real" "$LBL_CAPTURE/tape3/$key"
    ln -s "$LBL_CAPTURE/tape3/$key" "$d/TAPE3"
  fi
fi
t0=$(date +%s.%N)
"$BIN" "$@"; rc=$?
t1=$(date +%s.%N)
[ -n "$LBL_LOG" ] && awk -v a="$t0" -v b="$t1" -v p="$$" 'BEGIN{printf "%d %.4f\n", p, b-a}' >> "$LBL_LOG"
exit $rc
