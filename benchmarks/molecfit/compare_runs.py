#!/usr/bin/env python3
"""Compare molecfit outputs between runs. usage: compare_runs.py bench_corrected.fits label=dir [label=dir ...]
mtrans = model transmission (TELLURIC_DATA), cflux = corrected spectrum (SPECTRUM FLUX)."""
import sys, numpy as np
from astropy.io import fits
def load_bench(p):
    h = fits.open(p)
    t = h["TELLURIC_DATA"].data
    return np.array(t["mtrans"], float), np.array(h["SPECTRUM"].data["FLUX"][0], float), np.array(t["lambda"], float)
def load_run(d):
    t = fits.open(d + "/TELLURIC_DATA.fits")[1].data
    f = fits.open(d + "/SCIENCE_TELLURIC_CORR_science.fits")[1].data["FLUX"][0]
    return np.array(t["mtrans"], float), np.array(f, float), np.array(t["lambda"], float)
sets = {"benchmark": load_bench(sys.argv[1])}
for a in sys.argv[2:]:
    k, d = a.split("=", 1); sets[k] = load_run(d)
def rep(n1, n2):
    m1, f1, lam = sets[n1]; m2, f2, _ = sets[n2]
    dm = np.abs(m1 - m2)
    good = (m1 > 0.2) & np.isfinite(f1) & np.isfinite(f2) & (f1 != 0)
    rel = np.abs(f1[good] - f2[good]) / np.abs(f1[good])
    print(f"{n1:>10s} vs {n2:<12s} mtrans: max|d|={dm.max():.2e} rms={np.sqrt(np.mean(dm**2)):.2e} "
          f"| corrected flux (T>0.2, n={good.sum()}): median rel={np.median(rel):.2e} p99={np.percentile(rel,99):.2e}")
names = list(sets)
for i in range(len(names)):
    for j in range(i + 1, len(names)):
        rep(names[i], names[j])
