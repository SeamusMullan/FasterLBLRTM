#!/usr/bin/env python3
"""Create a molecfit_model run dir that reproduces the benchmark's recorded settings.
usage: mkrun.py <run_dir> <input.fits> <benchmark_corrected.fits>"""
import sys, os, shutil
from astropy.io import fits
run, inp, bench = sys.argv[1:4]
os.makedirs(run, exist_ok=True)
shutil.copyfile(inp, os.path.join(run, "science.fits"))
hd = fits.getheader(bench, 0)
CAL = "/home/sarah/Coding/Fizix/molecfit-4.4.4/cal"
skip = {"REL_COL", "WAVE_INCLUDE", "PIXEL_EXCLUDE"}      # truncated in the header; supplied via SOF files
def params(rec):
    out = {}
    n = 1
    while f"ESO PRO REC{rec} PARAM{n} NAME" in hd:
        out[hd[f"ESO PRO REC{rec} PARAM{n} NAME"]] = str(hd[f"ESO PRO REC{rec} PARAM{n} VALUE"])
        n += 1
    return out
for rec, name in ((3, "model"), (4, "calctrans"), (5, "correct")):
    p = params(rec)
    with open(os.path.join(run, f"params_{name}.txt"), "w") as f:
        for k, v in p.items():
            if k in skip or k in ("TELLURICCORR_PATH", "TELLURICCORR_DATA_PATH", "TMP_PATH"): continue
            f.write(f"--{k}={v}\n")
with open(os.path.join(run, "model.sof"), "w") as f:
    f.write(f"{run}/science.fits SCIENCE\n")
    f.write(f"{CAL}/XSHOOTER_NIR_molecules.fits MOLECULES\n")
    f.write(f"{CAL}/XSHOOTER_NIR_range_wl_inc.fits WAVE_INCLUDE\n")
    f.write(f"{CAL}/XSHOOTER_NIR_range_pix_exc.fits PIXEL_EXCLUDE\n")
print("run dir", run)
