#!/usr/bin/env python3
"""Speed/accuracy exploration. usage: explore.py CASE [variant ...]
variant = name:key=val,key=val   keys: sample dptmin dptfac alfal0  (TAPE5)  or  ENV_<NAME>=val
The first variant ("ref" if none given) is the reference. Reports wall time and
transmittance (TAPE28) error vs the reference: max |dT| raw, and max |dT| after
Gaussian convolution at R = 2e4 and 1e5. Also radiance (TAPE27) max rel diff."""
import os, subprocess, sys, time, shutil, tempfile
import numpy as np
H = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
sys.path.insert(0, os.path.join(H, "tests"))
from compare_convolved import load, gconv
BIN = os.environ.get("FL_BIN", os.path.join(H, "build", "lblrtm"))
XS = os.environ.get("XS_DIR")   # optional cross-section dir

def run(case, params, env, workdir):
    cdir = os.path.join(H, "tests", "cases", case)
    t5 = open(os.path.join(cdir, "TAPE5")).read().split("\n")
    v1, v2 = float(t5[2][:10]), float(t5[2][10:20])
    shutil.rmtree(workdir, ignore_errors=True); os.makedirs(workdir)
    args = ["python3", os.path.join(H, "scripts", "mkt5.py"), str(v1), str(v2)]
    for k, v in params.items():
        args += ["--" + k, str(v)]
    out = subprocess.run(args, capture_output=True, text=True, check=True).stdout
    # keep variant lines of the original (F4/CN flags) if the case had them
    ol = open(os.path.join(cdir, "TAPE5")).read().split("\n")
    nl = out.split("\n"); nl[1] = ol[1]
    open(os.path.join(workdir, "TAPE5"), "w").write("\n".join(nl))
    os.symlink(os.path.realpath(os.path.join(cdir, "TAPE3")), os.path.join(workdir, "TAPE3"))
    if XS:
        os.symlink(XS, os.path.join(workdir, "xs")); os.symlink("xs/FSCDXS", os.path.join(workdir, "FSCDXS"))
    e = dict(os.environ); e.update(env)
    t0 = time.time()
    subprocess.run([BIN], cwd=workdir, env=e, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
    return time.time() - t0, (v1 + v2) / 2

def parse(v):
    name, _, kv = v.partition(":")
    params, env = {}, {}
    for item in filter(None, kv.split(",")):
        k, _, x = item.partition("=")
        if k.startswith("ENV_"): env["FASTER_LBLRTM_" + k[4:]] = x
        else: params[k] = x
    return name, params, env

def main():
    case = sys.argv[1]
    variants = [parse(v) for v in (sys.argv[2:] or ["ref:"])]
    if variants[0][0] != "ref": variants.insert(0, ("ref", {}, {}))
    tmp = tempfile.mkdtemp(prefix="fl_explore_")
    ref = None
    print(f"{'variant':<22}{'time_s':>8}{'speedup':>9}  {'dT raw':>9}{'dT R2e4':>9}{'dT R1e5':>9}  {'dRad R2e4':>10}")
    for name, params, env in variants:
        wd = os.path.join(tmp, name)
        t, vc = run(case, params, env, wd)
        T = load(os.path.join(wd, "TAPE28")); L = load(os.path.join(wd, "TAPE27"))
        if ref is None: ref = (t, T, L)
        row = [name, f"{t:.2f}", f"{ref[0]/t:.2f}x"]
        def err(a, b, fw, rel):
            w0, y0 = a; w1, y1 = b
            if fw:
                w0, y0 = gconv(w0, y0, fw); w1, y1 = gconv(w1, y1, fw)
            lo, hi = max(w0[0], w1[0]), min(w0[-1], w1[-1])
            m = (w0 >= lo) & (w0 <= hi)
            d = np.abs(np.interp(w0[m], w1, y1) - y0[m])
            return (d.max() / np.abs(y0).max()) if rel else d.max()
        r = []
        for fw in (0, vc / 2e4, vc / 1e5):
            r.append(err(ref[1], T, fw, False))
        rr = err(ref[2], L, vc / 2e4, True)
        print(f"{row[0]:<22}{row[1]:>8}{row[2]:>9}  {r[0]:9.2e}{r[1]:9.2e}{r[2]:9.2e}  {rr:10.2e}")
    shutil.rmtree(tmp, ignore_errors=True)
main()
