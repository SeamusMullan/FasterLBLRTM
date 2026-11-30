#!/bin/bash
# usage: mkcase.sh <name> <v1> <v2>
# Builds tests/cases/<name>/{TAPE5,TAPE3}: LNFL line database for [v1-25, v2+25]
# and a LBLRTM TAPE5 (US std atmosphere upwelling, PL=1 ASCII to TAPE27/28).
set -e
NAME=$1; V1=$2; V2=$3
H=$(cd "$(dirname "$0")/.." && pwd)
AER=${AER_DIR:-/home/sarah/Coding/Fizix/third-party/aer/aer}
LNFL=${LNFL_BIN:-/home/sarah/Coding/Fizix/third-party/lnfl/lnfl/lnfl_v3.1_linux_gnu_sgl}
OUT=$H/tests/cases/$NAME; mkdir -p "$OUT"
W=$(mktemp -d); cd "$W"
ln -s $AER/line_file/aer_v_3.6 TAPE1
for f in co2_co2_brd_param co2_h2o_brd_param o2_h2o_brd_param o2_o2_brd_param wv_co2_brd_param; do ln -s $AER/extra_brd_params/$f $f; done
ln -s $AER/spd_dep/spd_dep_param spd_dep; ln -s $AER/line_file/lncpl_lines lncpl_lines
LO=$(python3 -c "print(max(0,$V1-25))"); HI=$(python3 -c "print($V2+25)")
printf '$ case %s\n%10.3f%10.3f\n%47s    LNOUT F100\n%%%%%%%%%%%%%%%%%%\n1234567890123456789012345678901234567890123456789012345678901234567890123456789\n' $NAME $LO $HI 11111111111111111111111111111111111111111111111 > TAPE5
$LNFL > lnfl.out 2>&1
mv TAPE3 "$OUT/TAPE3.bin"; ln -sfn TAPE3.bin "$OUT/TAPE3"
python3 - "$V1" "$V2" "$OUT/TAPE5" <<'PY'
import sys
v1,v2,out=float(sys.argv[1]),float(sys.argv[2]),sys.argv[3]
t=f""" $ Simple TAPE5
 HI=1 F4=1 CN=1 AE=0 EM=1 SC=0 FI=0 PL=0 TS=0 AM=1 MG=0 LA=0 OD=0 XS=0   00   00
{v1:10.4f}{v2:10.4f}       0.0                 0.0       0.0    0.0000     0.000    0            0.0
  294.2000    1.000  
    6    2    0    0    0        
   100.000     0.000   180.000

-1.
$ Transfer to ASCII plotting data
 HI=0 F4=0 CN=0 AE=0 EM=0 SC=0 FI=0 PL=1 TS=0 AM=0 MG=0 LA=0 MS=0 XS=0    0    0
# Plot title not used
{v1:10.4f}{v2:10.4f}   10.2000  100.0000    5    0   12    0     1.000 0  0    0
    0.0000    1.2000    7.0200    0.2000    4    0    1    1    0    0 0    3 27
{v1:10.4f}{v2:10.4f}   10.2000  100.0000    5    0   12    0     1.000 0  0    0
    0.0000    1.2000    7.0200    0.2000    4    0    1    1    1    0 0    3 28
-1.
% US STD Atmosphere: Nadir viewing from 100 km down to the surface
"""
open(out,"w").write(t.replace(" $ Simple TAPE5","$ Simple TAPE5",1))
PY
rm -rf "$W"; ls -la "$OUT" | awk '{print $5,$9}' | tail -3
