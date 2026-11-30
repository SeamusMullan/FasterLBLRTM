#!/bin/bash
# usage: run_stage.sh <calctrans|correct> <run_dir> [ENV=val ...]
ST=$1; R=$2; shift 2
M=/home/sarah/Coding/Fizix/molecfit-4.4.4
export LD_LIBRARY_PATH=$M/install/lib PATH=$M/install/bin:$PATH
for a in "$@"; do export "$a"; done
cd $R
mapfile -t ARGS < params_$ST.txt
if [ $ST = calctrans ]; then
cat > $ST.sof <<SOF
$R/science.fits SCIENCE
$R/ATM_PARAMETERS.fits ATM_PARAMETERS
$R/BEST_FIT_PARAMETERS.fits BEST_FIT_PARAMETERS
$M/cal/XSHOOTER_NIR_mapping_atmospheric.fits MAPPING_ATMOSPHERIC
$M/cal/XSHOOTER_NIR_mapping_convolve.fits MAPPING_CONVOLVE
$R/MODEL_MOLECULES.fits MODEL_MOLECULES
SOF
else
cat > $ST.sof <<SOF
$R/science.fits SCIENCE
$R/TELLURIC_CORR.fits TELLURIC_CORR
$M/cal/XSHOOTER_NIR_mapping_correct.fits MAPPING_CORRECT
SOF
fi
t0=$(date +%s.%N)
esorex --recipe-dir=$M/install/lib/esopipes-plugins --output-dir=$R --log-dir=$R molecfit_$ST "${ARGS[@]}" $ST.sof > $ST.out 2>&1
rc=$?
t1=$(date +%s.%N)
echo "exit=$rc wall=$(python3 -c "print(round($t1-$t0,2))")" > $ST.done
