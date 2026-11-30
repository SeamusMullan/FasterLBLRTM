#!/bin/bash
# usage: sweep.sh "<layer> <plot>" ...   runs molecfit_model with the fast LBLRTM for each setting
cd /home/sarah/Coding/Fizix/molecfit-runs
PY=/tmp/claude-1000/-home-sarah-Coding-Fizix/84386288-2dea-4e05-bd16-1d65a8719abd/scratchpad/venv/bin/python
for cfg in "$@"; do
  read L P <<< "$cfg"
  d=/home/sarah/Coding/Fizix/molecfit-runs/fast_l${L}_p${P}
  $PY mkrun.py $d "/home/sarah/Coding/Fizix/Example Files/HEN3-938/ADP.2024-02-29T08_05_55.704.fits" "/home/sarah/Coding/Fizix/Example Files/HEN3-938/ADP.2024-02-29T08_05_55.704_corrected.fits" >/dev/null
  rm -f $d/model.done
  ./run_model.sh $d LBL_BIN=/home/sarah/Coding/Fizix/molecfit-runs/bin/lblrtm.fast12_11 LBL_LOG=$d/calls.log FASTER_LBLRTM_LAYER_THREADS=$L FASTER_LBLRTM_PLOT_THREADS=$P
  echo "layer_threads=$L plot_threads=$P: $(cat $d/model.done) chi2=$(grep 'Loop Iteration' $d/model.out | tail -1 | sed 's/.*Chi2: *//')"
done
