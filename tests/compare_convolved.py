#!/usr/bin/env python3
"""Compare two LBLRTM ASCII spectra after Gaussian (instrument-like) convolution.

usage: compare_convolved.py REF NEW [--fwhm 0.005 0.02 0.1]
Both spectra are convolved on their own (near-uniform) grid, then NEW is
interpolated onto REF's wavenumbers. Prints max|d|/max|ref| and rms/max|ref|
away from the ends. Exit 0 always (informational); see --tol.
"""
import argparse
import sys

import numpy as np


def load(path):
    w, v = [], []
    with open(path, "r", errors="replace") as fh:
        for line in fh:
            t = line.split()
            if len(t) == 2:
                try:
                    w.append(float(t[0])); v.append(float(t[1]))
                except ValueError:
                    pass
    return np.array(w), np.array(v)


def gconv(w, y, fwhm):
    dv = (w[-1] - w[0]) / (len(w) - 1)
    sig = fwhm / 2.3548 / dv
    n = int(8 * sig) | 1
    k = np.exp(-0.5 * ((np.arange(n) - n // 2) / sig) ** 2)
    k /= k.sum()
    return w[n // 2: len(w) - n // 2], np.convolve(y, k, mode="valid")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ref"); ap.add_argument("new")
    ap.add_argument("--fwhm", type=float, nargs="+", default=[0.005, 0.02, 0.1])
    ap.add_argument("--tol", type=float, default=None,
                    help="exit 1 if max|d|/max|ref| exceeds this at the LARGEST fwhm")
    a = ap.parse_args()
    rw, rv = load(a.ref); nw, nv = load(a.new)
    worst = 0.0
    for f in a.fwhm:
        cw, cr = gconv(rw, rv, f)
        dw, dn = gconv(nw, nv, f)
        lo, hi = max(cw[0], dw[0]), min(cw[-1], dw[-1])
        m = (cw >= lo) & (cw <= hi)
        d = np.abs(np.interp(cw[m], dw, dn) - cr[m]) / np.abs(cr).max()
        print(f"  FWHM {f:6.3f} cm-1: max|d|/max = {d.max():.2e}   rms/max = {np.sqrt(np.mean(d**2)):.2e}")
        worst = d.max()
    if a.tol is not None and worst > a.tol:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
