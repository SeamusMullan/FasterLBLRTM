#!/bin/bash
# usage: mkcase.sh <name> <v1> <v2>
# Builds tests/cases/<name>/{TAPE5,TAPE3}: LNFL line database for [v1-25, v2+25]
# and a LBLRTM TAPE5 (US std atmosphere upwelling, PL=1 ASCII to TAPE27/28).
set -e
NAME=$1; V1=$2; V2=$3
H=$(cd "$(dirname "$0")/.." && pwd)
AER=${AER_DIR:?set AER_DIR to the AER line-data dir (contains line_file/, extra_brd_params/, spd_dep/)}
LNFL=${LNFL_BIN:?set LNFL_BIN to the lnfl executable}
OUT=$H/tests/cases/$NAME; mkdir -p "$OUT"
W=$(mktemp -d); cd "$W"
ln -s $(ls $AER/line_file/aer_v_* | head -1) TAPE1
for f in co2_co2_brd_param co2_h2o_brd_param o2_h2o_brd_param o2_o2_brd_param wv_co2_brd_param; do ln -s $AER/extra_brd_params/$f $f; done
ln -s $AER/spd_dep/spd_dep_param spd_dep; ln -s $AER/line_file/lncpl_lines lncpl_lines
LO=$(python3 -c "print(max(0,$V1-25))"); HI=$(python3 -c "print($V2+25)")
printf '$ case %s\n%10.3f%10.3f\n%47s    LNOUT F100\n%%%%%%%%%%%%%%%%%%\n1234567890123456789012345678901234567890123456789012345678901234567890123456789\n' $NAME $LO $HI 11111111111111111111111111111111111111111111111 > TAPE5
$LNFL > lnfl.out 2>&1
mv TAPE3 "$OUT/TAPE3.bin"; ln -sfn TAPE3.bin "$OUT/TAPE3"
python3 "$H/scripts/mkt5.py" "$V1" "$V2" > "$OUT/TAPE5"
rm -rf "$W"; ls -la "$OUT" | awk '{print $5,$9}' | tail -3
