#!/bin/bash
# usage: run_case.sh <lblrtm-binary> <case-dir> <work-dir>
# case-dir holds TAPE5 and a TAPE3 file (or symlink). XS data come from $XS_DIR.
set -e
BIN=$(readlink -f "$1"); CASE=$(readlink -f "$2"); W=$3
XS_DIR=${XS_DIR:-}   # optional: LBLRTM cross-section dir (only needed if the TAPE5 uses XS=1)
rm -rf "$W"; mkdir -p "$W"; cd "$W"
cp "$CASE/TAPE5" .
ln -s "$(readlink -f "$CASE/TAPE3")" TAPE3
[ -n "$XS_DIR" ] && { ln -s "$XS_DIR" xs; ln -s xs/FSCDXS FSCDXS; }
TIMEFORMAT="wall=%R user=%U sys=%S"
{ time "$BIN" > stdout.txt 2> err.txt; } 2> time.txt || { cat err.txt time.txt; exit 1; }
cat time.txt
