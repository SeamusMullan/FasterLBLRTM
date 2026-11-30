#!/bin/bash
# usage: run_model.sh <run_dir> [extra env assignments like FASTER_LBLRTM_LAYER_THREADS=1]
R=$1; shift
M=/home/sarah/Coding/Fizix/molecfit-4.4.4
export LD_LIBRARY_PATH=$M/install/lib PATH=$M/install/bin:$PATH
for a in "$@"; do export "$a"; done
cd $R
mapfile -t ARGS < params_model.txt
t0=$(date +%s.%N)
esorex --recipe-dir=$M/install/lib/esopipes-plugins --output-dir=$R --log-dir=$R molecfit_model "${ARGS[@]}" model.sof > model.out 2>&1
rc=$?
t1=$(date +%s.%N)
echo "exit=$rc wall=$(python3 -c "print(round($t1-$t0,2))")" > model.done
