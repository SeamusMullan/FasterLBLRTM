#!/usr/bin/env python3
"""Write a molecfit-like LBLRTM TAPE5 (US std atm upwelling, PL=1 -> TAPE27/28).
usage: mkt5.py V1 V2 [--sample 4 --alfal0 0.04 --avmass 36 --dptmin 2e-4 --dptfac 1e-3] > TAPE5
Record 1.2 values default to what molecfit 1.5.9 sends (mf_lblrtm.c)."""
import argparse
ap = argparse.ArgumentParser()
ap.add_argument("v1", type=float); ap.add_argument("v2", type=float)
ap.add_argument("--sample", type=float, default=4)
ap.add_argument("--alfal0", type=float, default=0.04)
ap.add_argument("--avmass", type=float, default=36)
ap.add_argument("--dptmin", type=float, default=2e-4)
ap.add_argument("--dptfac", type=float, default=1e-3)
ap.add_argument("--ilnflg", type=int, default=0)
a = ap.parse_args()
v1, v2 = a.v1, a.v2
print("$ Simple TAPE5")
print(" HI=1 F4=1 CN=1 AE=0 EM=1 SC=0 FI=0 PL=0 TS=0 AM=1 MG=0 LA=0 OD=0 XS=0   00   00")
# V1 V2 SAMPLE DVSET ALFAL0 AVMASS DPTMIN DPTFAC ILNFLG
print("%10.4f%10.4f%10.3f%10.3f%10.3f%10.3f%10.3e%10.3e    %1d" % (v1, v2, a.sample, 0.0, a.alfal0, a.avmass, a.dptmin, a.dptfac, a.ilnflg))
print("  294.2000    1.000  ")
print("    6    2    0    0    0        ")
print("   100.000     0.000   180.000")
print("")
print("-1.")
print("$ Transfer to ASCII plotting data")
print(" HI=0 F4=0 CN=0 AE=0 EM=0 SC=0 FI=0 PL=1 TS=0 AM=0 MG=0 LA=0 MS=0 XS=0    0    0")
print("# Plot title not used")
for unit, jemit in ((27, 1), (28, 0)):
    print("%10.4f%10.4f   10.2000  100.0000    5    0   12    0     1.000 0  0    0" % (v1, v2))
    print("    0.0000    1.2000    7.0200    0.2000    4    0    1    %d    0    0 0    3 %d" % (jemit, unit))
print("-1.")
print("% US STD Atmosphere: Nadir viewing from 100 km down to the surface")
