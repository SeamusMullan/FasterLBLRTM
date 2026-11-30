# Using FasterLBLRTM with your molecfit (Linux)

Short checklist. FasterLBLRTM replaces the single `lblrtm` executable that
molecfit calls. Nothing else in molecfit changes.

**Tested with:** molecfit 4.4.4 (LBLRTM 12.11), X-shooter NIR data, Linux
x86-64, gfortran 16. Other molecfit versions, instruments and CPUs have not
been tested.

## 0. Check you can use it

- [ ] **x86-64 with AVX2 + FMA:** `grep -c avx2 /proc/cpuinfo` prints a number
      above 0 (any CPU from ~2013 on). Otherwise see "Illegal instruction" below.
- [ ] **Linux** (it uses `fork`, `mmap`, `prctl`; no macOS/Windows).
- [ ] **gfortran 10 or newer and make:** `gfortran --version`.
- [ ] **Which LBLRTM does your molecfit use?** The binary has no version
      string, but molecfit installs the matching line database next to it:
      `ls <molecfit prefix>/share/molecfit/data/hitran/ | grep aer_v`

  | You see | LBLRTM inside | molecfit (as tested) | Use |
  |---|---|---|---|
  | `aer_v_3.8.1.2` | 12.11 | 4.4.4 | **`main`** |
  | `aer_v_3.6` | 12.8 | 1.5.x | tag `lblrtm-12.8` |
  | anything else | unknown | untested | do not swap it in without a stock-vs-new comparison (step 5) |

  (molecfit's source kit also names it: `aerlbl_v12.11.tar.gz` /
  `aerlbl_v12.8.tar.gz` in `molecfit_third_party-*.tar`.)

## 1. Build

```bash
git clone https://github.com/SeamusMullan/FasterLBLRTM.git
cd FasterLBLRTM
# main = LBLRTM 12.11 (molecfit 4.x). For 12.8 (molecfit 1.5.x): git checkout lblrtm-12.8
make dist                        # -> dist/lblrtm (+ libgfortran/libquadmath)
```

`make dist` bundles the gfortran runtime next to the binary (found through
`rpath=$ORIGIN`). `make` alone builds `build/lblrtm` without the libraries.

## 2. Install (keep a way back)

```bash
cd <molecfit prefix>/bin                # where molecfit's lblrtm lives
mv lblrtm lblrtm.stock                  # keep the original
cp /path/to/FasterLBLRTM/dist/lblrtm .
ldd ./lblrtm | grep 'not found'         # must print nothing
```

If `ldd` reports a missing `libgfortran.so.5` / `libquadmath.so.0`, copy those
two files from `dist/` into the same directory.

## 3. Set the worker counts (important)

molecfit already runs several LBLRTM calls at the same time, so each call
should use only a few workers. In the shell (or launcher) that starts molecfit,
esorex or Reflex:

```bash
export FASTER_LBLRTM_LAYER_THREADS=4
export FASTER_LBLRTM_PLOT_THREADS=4
```

- On a 16-thread machine 4 was fastest (76 s vs 88 s with the auto default,
  106 s with 1). Try 2, 4 and 8 on yours; roughly cores/4 is a good start.
- Single-CPU machine or cluster job with 1 core: set both to `1`.
- Unset = automatic (up to 8 workers per call), which over-subscribes when
  molecfit runs many calls at once.

## 4. Run molecfit as usual

Nothing else changes. Output files are the same format.

## 5. Check it (do this once)

- [ ] Run one spectrum with `lblrtm.stock` and once with the new binary
      (`mv`/symlink the binary in `bin/`). Compare `BEST_FIT_PARAMETERS`:
      `best_chi2` and the fitted column densities should agree to ~1e-5 (we
      saw chi2 922077.9 vs 922081.7). Model transmission should agree to ~2e-4.
- [ ] Optional, stricter: capture real calls and compare each one
      (`benchmarks/molecfit/lblrtm_wrapper.sh` captures,
      `scripts/regress_molecfit.sh` compares; see `benchmarks/molecfit/README.md`).
- [ ] If anything looks off, turn the speed-ups off and compare again:

  ```bash
  export FASTER_LBLRTM_LAYER_THREADS=1 FASTER_LBLRTM_PLOT_THREADS=1
  export FASTER_LBLRTM_NO_RAMFILES=1 FASTER_LBLRTM_NO_LINECACHE=1
  ```

  That is the plain serial path (output is identical to the fast path).

## Roll back

```bash
cd <molecfit prefix>/bin && mv lblrtm.stock lblrtm
```

## Troubleshooting

| Symptom | Fix |
|---|---|
| `Illegal instruction` | CPU lacks AVX2/FMA. Rebuild: `make clean && make OPT="-O3 -march=x86-64"` (slower), or `-march=native`. |
| `libgfortran.so.5: cannot open shared object` | Copy the `.so` files from `dist/` next to `lblrtm`. |
| Slower than expected under molecfit | Too many workers. Lower the two `FASTER_LBLRTM_*_THREADS` values. |
| `.fl_*` files left in a working directory | Only after a crash/kill. Safe to delete. |
| Out of memory with a huge line file | `FASTER_LBLRTM_NO_LINECACHE=1` (files over 6 GB are never cached anyway). |

Full option list: README.md ("Using it").
