#!/usr/bin/env python3
"""Compare two LBLRTM ASCII spectral outputs (TAPE27/TAPE28 style, PL=1).

Data lines are "wavenumber value". Header lines are skipped. Compares the
value column; reports max abs diff, max diff relative to the spectrum's
dynamic range, and max pointwise relative diff where |ref| > floor*max|ref|.

usage: compare_spectra.py REF NEW [--tol 1e-3]
exit 0 if within tolerance, 1 otherwise.
"""
import argparse
import sys

import numpy as np


def load(path):
    wn, val = [], []
    with open(path, "r", errors="replace") as fh:
        for line in fh:
            parts = line.split()
            if len(parts) != 2:
                continue
            try:
                a, b = float(parts[0]), float(parts[1])
            except ValueError:
                continue
            # header lines like "0 PRESS(MB)" never parse as two floats
            wn.append(a)
            val.append(b)
    return np.array(wn), np.array(val)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ref")
    ap.add_argument("new")
    ap.add_argument("--tol", type=float, default=1e-3,
                    help="max allowed |diff| / max|ref| (default 1e-3: sgl noise floor)")
    ap.add_argument("--floor", type=float, default=1e-3,
                    help="pointwise rel diff only where |ref| > floor*max|ref|")
    args = ap.parse_args()

    wr, vr = load(args.ref)
    wn, vn = load(args.new)
    if wr.size == 0 or wr.size != wn.size:
        print(f"FAIL: point count ref={wr.size} new={wn.size}")
        return 1
    dw = np.max(np.abs(wr - wn))
    d = np.abs(vr - vn)
    scale = np.max(np.abs(vr))
    big = np.abs(vr) > args.floor * scale
    rel_point = np.max(d[big] / np.abs(vr[big])) if big.any() else 0.0
    rel_range = d.max() / scale
    print(f"points={wr.size}  max|dWN|={dw:.3g}  max|dV|={d.max():.3g}  "
          f"max|dV|/max|V|={rel_range:.3g}  max pointwise rel (|V|>{args.floor}*max)={rel_point:.3g}")
    ok = rel_range <= args.tol and dw < 1e-6
    print("PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
