#!/usr/bin/env python3
"""molecfit-style LBLRTM TAPE5 with a USER-DEFINED profile (MODEL=0, ITYPE=3 slant path to space).
usage: mkt5_user.py V1 V2 [--h1 2.635 --angle 30 --nlev 50 --mols 7]  > TAPE5
Record layout follows molecfit 1.5.9 (mf_lblrtm.c): 1.1 title, 1.2 flags, 1.3, 1.4, 3.1, 3.2, 3.3a, 3.4, 3.5/3.6.n
Profile is a synthetic standard-like atmosphere (exponential pressure, piecewise T, simple VMRs)."""
import argparse, math
ap = argparse.ArgumentParser()
ap.add_argument("v1", type=float); ap.add_argument("v2", type=float)
ap.add_argument("--h1", type=float, default=2.635)
ap.add_argument("--angle", type=float, default=30.0)
ap.add_argument("--nlev", type=int, default=50)
ap.add_argument("--mols", type=int, default=7)
ap.add_argument("--sample", type=float, default=4)
ap.add_argument("--alfal0", type=float, default=0.04)
ap.add_argument("--avmass", type=float, default=36)
ap.add_argument("--dptmin", type=float, default=2e-4)
ap.add_argument("--dptfac", type=float, default=1e-3)
a = ap.parse_args()
v1, v2 = a.v1, a.v2
nm = a.mols

def temp(z):
    if z < 11: return 288.15 - 6.5 * z
    if z < 20: return 216.65
    if z < 32: return 216.65 + (z - 20)
    if z < 47: return 228.65 + 2.8 * (z - 32)
    if z < 51: return 270.65
    if z < 71: return 270.65 - 2.8 * (z - 51)
    return max(186.0, 214.65 - 2.0 * (z - 71))

def vmr(z):   # ppmv: H2O CO2 O3 N2O CO CH4 O2
    h2o = max(3.0, 1.0e4 * math.exp(-z / 2.5))
    co2 = 400.0
    o3 = 0.03 + 8.0 * math.exp(-((z - 28.0) / 9.0) ** 2)
    n2o = 0.32 if z < 15 else 0.32 * math.exp(-(z - 15) / 8.0)
    co = 0.1 * math.exp(-z / 15.0) + 0.02
    ch4 = 1.75 if z < 15 else 1.75 * math.exp(-(z - 15) / 12.0)
    o2 = 209500.0
    return [h2o, co2, o3, n2o, co, ch4, o2][:nm]

# levels: dense near the ground, sparser aloft, 0..120 km
zs = []
n1 = max(2, a.nlev * 3 // 5)
zs += [i * (25.0 / (n1 - 1)) for i in range(n1)]
n2 = max(1, a.nlev - n1)
zs += [25.0 + (i + 1) * (95.0 / n2) for i in range(n2)]
zs[0] = 0.0
H = 7.0
print("$ created by lblrtm_start1 (user profile)")
print(" HI=1 F4=1 CN=1 AE=0 EM=1 SC=0 FI=0 PL=0 TS=0 AM=1 MG=0 LA=0 OD=0 XS=0   00   00")
print("%10.4f%10.4f%10.3f%10.3f%10.3f%10.3f%10.3e%10.3e    %1d" % (v1, v2, a.sample, 0.0, a.alfal0, a.avmass, a.dptmin, a.dptfac, 0))
print("%10.3e%10.3e%10.3e%10.3e%10.3e%10.3e%10.3e    %s" % (0, 0, 0, 0, 0, 0, 0, "s"))
# 3.1: MODEL ITYPE IBMAX NOZERO NOPRNT NMOL IPUNCH  [I2] [I2] RE HSPACE VBAR (10x) REF_LAT
print("%5i%5i%5i%5i%5i%5i%5i%2i %2i%10.3e%10.3e%10.3e          %10.3e" % (0, 3, 0, 1, 0, nm, 0, 0, 0, 0.0, 120.0, (v1 + v2) / 2, 0.0))
print("%10.3e%10.3e%10.3e%10.3e%10.3e%5i     %10.3e" % (a.h1, 0.0, a.angle, 0.0, 0.0, 0, 0.0))
print("%10.3e%10.3e%10.3e%10.3e%10.3e" % (1.5, 5.0, 8.0, 0.0, 120.0))
print("%5i%8s%8s%8s" % (len(zs), "", "", ""))
for z in zs:
    p = 1013.25 * math.exp(-z / H)
    print("%10.3e%10.3e%10.3e     AA   %s" % (z, p, temp(z), "A" * nm))
    vals = vmr(z)
    line = ""
    for i, v in enumerate(vals):
        line += "%10.3e" % v
        if (i + 1) % 8 == 0:
            print(line); line = ""
    if line: print(line)
print("-1")
print("$ Transfer to ASCII plotting data")
print(" HI=0 F4=0 CN=0 AE=0 EM=0 SC=0 FI=0 PL=1 TS=0 AM=0 MG=0 LA=0 MS=0 XS=0    0    0")
print("# Plot title not used")
for unit, jemit in ((27, 1), (28, 0)):
    print("%10.4f%10.4f   10.2000  100.0000    5    0   12    0     1.000 0  0    0" % (v1, v2))
    print("    0.0000    1.2000    7.0200    0.2000    4    0    1    %d    0    0 0    3 %d" % (jemit, unit))
print("-1.")
print("% user profile")
