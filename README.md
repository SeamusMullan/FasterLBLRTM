# FasterLBLRTM

A faster, drop-in build of AER's **LBLRTM v12.8** (single precision, gfortran),
the line-by-line radiative transfer code used by ESO's molecfit.

Same executable name, same `TAPE5`/`TAPE3` inputs, same `TAPE27`/`TAPE28`
ASCII outputs. Nothing in molecfit has to change.

Derived from AER LBLRTM, (c) Atmospheric and Environmental Research, Inc.
See `LICENSE-AER.md`: research use only, keep the notice, no commercial use.

**Setting it up with your molecfit: see [INSTALL.md](INSTALL.md)** (Linux checklist).

## Versions

`main` is LBLRTM **v12.11** (what ESO's molecfit 4.4.4 bundles, with LNFL 3.2 and line database aer_v_3.8.1.2). The earlier **v12.8** port (molecfit 1.5.x) is the git tag `lblrtm-12.8`.

## molecfit 4.4.4 end-to-end

Real pipeline, real data (Hen 3-938, X-shooter NIR), compared with ESO's own
output for the same file. Details and reproduction in
[`benchmarks/molecfit`](benchmarks/molecfit/README.md).

| Stage | Stock LBLRTM | FasterLBLRTM |
|---|---:|---:|
| `molecfit_model` (fit, ~500 LBLRTM calls) | 435.6 s | 76.5 s (5.7x) |
| `molecfit_calctrans` | 59.2 s | 18.8 s (3.1x) |
| whole pipeline | 494.8 s | 95.3 s (5.2x) |

LBLRTM alone on 40 real molecfit calls: 8.9x. Model transmission differs from
the stock binary by at most 1.6e-4 (rms 1.7e-5); the corrected spectrum by a
median 3.5e-6 relative. The rest of the wall time is molecfit itself
(convolution, fitting, I/O), not LBLRTM. For molecfit use set
`FASTER_LBLRTM_LAYER_THREADS=4 FASTER_LBLRTM_PLOT_THREADS=4`, since molecfit
already runs several LBLRTM calls at once.

## Results (stand-alone LBLRTM 12.8 test cases)

AMD Ryzen 7 5800X (8 cores / 16 threads), gfortran 16. "Stock" is the build
molecfit makes (`gfortran -frecord-marker=4`, i.e. no optimization flag).
Test inputs use molecfit's own record 1.2 values (`SAMPLE=4`, `ALFAL0=0.04`,
`DPTMIN=2e-4`, `DPTFAC=1e-3`; see `scripts/mkt5.py`), US standard atmosphere,
41 layers, upwelling, `PL=1` ASCII output.

| Band | Stock | FasterLBLRTM | Speedup |
|---|---:|---:|---:|
| 4167-5263 cm-1 (molecfit's default window) | 10.6 s | 0.38 s | 28x |
| 650-800 cm-1 (CO2 15 um, 195 MB line file) | 37.2 s | 0.72 s | 52x |
| 1000-1200 cm-1 | 6.3 s | 0.27 s | 23x |
| 2300-2400 cm-1 (CO2 4.3 um) | 4.2 s | 0.13 s | 32x |
| 4200-4300 cm-1 | 0.57 s | 0.047 s | 12x |
| 4200-4400 cm-1, **user-defined 50-level profile, slant path** (molecfit's input shape) | 1.1 s | 0.07 s | 16x |

The user-profile rows (`tests/cases/user_nir_*`, built by `scripts/mkt5_user.py`)
use `MODEL=0, ITYPE=3` with explicit `AA...` molecule columns, `VBAR` at the
band centre, zenith angles 0/30/60 degrees and coarse profiles, i.e. the
`TAPE5` shape molecfit really writes.

On a single CPU (e.g. `taskset -c 0`) the same builds give 5-10x; the rest
comes from using the other cores (see below). The program detects how many
CPUs it may use.

## Accuracy

Reference = the stock binary on identical inputs. `tests/compare_spectra.py`
reports `max|diff| / max|ref|` (tolerance 1e-3, the single-precision noise
floor between compilers):

| Case | TAPE27 (radiance) | TAPE28 (transmittance) |
|---|---|---|
| 4167-5263 | 8.2e-5 | 2.0e-4 |
| 650-800 | 9e-5 | 3e-5 |
| 1000-1200 | 1.8e-4 | 5.9e-5 |

For scale, an unmodified `-O3` build already differs from the stock `-O0`
build by up to 1.3e-4 pointwise.

The figures above are for the earlier default flags (FMA contraction,
`-fopenmp-simd`, `-ffast-math` in `xmerge`). Under molecfit that per-call
difference (~4e-5) is amplified by the fit. On an X-shooter NIR spectrum
(Hen 3-938, molecfit 4.4.4), the fit stopped at a different H2O column (-0.2%)
and gave model transmission differing by up to 1.9e-3. The corrected flux moved
by up to 3 sigma where T >= 0.2 and by up to 21 sigma in deep bands. The default
build is therefore IEEE-faithful (`-O3 -march=x86-64-v3 -ffp-contract=off`,
no `-fopenmp-simd`, no fast-math). It matches the stock binary to ~7e-9 in
molecfit's final transmission, end to end, at ~25% more molecfit wall time.
`FPFLAGS`/`XMERGE_FLAGS` in the `Makefile` restore the faster settings.

**All speed-ups below are numerically exact** (see "Verification"): the
parallel, RAM-file and fast-output paths produce byte-identical `TAPE27` /
`TAPE28` to the plain serial path. With the default flags the binary also
matches the stock binary to ~1e-8 in molecfit's output (see above).

## What changed

| Change | Why it is safe |
|---|---|
| `-O3`, AVX2 (`x86-64-v3`), FMA contraction off | IEEE-faithful; matches stock to ~1e-8 |
| `CONVF4` inner loop rewritten branch-free (vectorizes) | same maths; abscissae kept bit-identical by `accsum` |
| `accsum`: closed-form bit-exact emulation of the float32 running sum `XJJ = XJJ + DVR4` | fuzzed against the serial loop, 3M cases |
| `linecache`: line file (TAPE3) `mmap`ped once instead of re-read ~77 times | same data |
| **Layer-parallel optical depths** (`layerpar`): `fork`ed workers compute the expensive `OPDPTH` for layers while the parent merges layers in order | `OPDPTH` of a layer does not depend on other layers; merge order unchanged |
| `ramfile`: the per-layer files (`TAPE10/11/12`) live in RAM during the layer loop; written back at exit in gfortran's on-disk format | same records, same semantics |
| `fastfmt`: bulk, exact (128-bit integer rounding) formatter for the `PL=1` ASCII plot lines, formatted by forked workers into a shared buffer | byte-identical text; fuzzed against libgfortran, 25M values |
| `CPUTIM` uses a vDSO clock instead of a syscall (called ~500k times) | only the CPU-time lines in `TAPE6` |
| `VMIN` in `RDLIN` initialised | fixes an upstream uninitialised read |

Note: `TAPE6` is not identical to stock. Layer progress lines from the worker
processes are not printed, and the timing lines report wall time.

## Using it

Build: `make` -> `build/lblrtm` (needs gfortran >= 10, x86-64 with AVX2/FMA;
`make OPT="-O3 -march=native"` tunes to the local CPU). `make dist` makes a
self-contained `dist/` (binary + `libgfortran.so.5` + `libquadmath.so.0`, found
via `rpath=$ORIGIN`): copy that directory to the target machine and use
`dist/lblrtm` in place of molecfit's `<molecfit>/bin/lblrtm`. LNFL (the
line-file builder) is unchanged.

Environment variables (all optional):

| Variable | Default | Effect |
|---|---|---|
| `FASTER_LBLRTM_LAYER_THREADS` | auto = min(8, usable CPUs) | layer workers; `1` = serial |
| `FASTER_LBLRTM_PLOT_THREADS` | auto = min(8, usable CPUs) | workers formatting ASCII output; `1` = serial |
| `FASTER_LBLRTM_NO_RAMFILES` | off | `1` keeps `TAPE10/11/12` on disk during the layer loop |
| `FASTER_LBLRTM_NO_LINECACHE` | off | `1` reads the line file the original way |
| `FASTER_LBLRTM_VERBOSE` | off | `1` prints a timeline to stderr |

If you launch several LBLRTM jobs at once (e.g. several molecfit processes),
set `FASTER_LBLRTM_LAYER_THREADS` and `FASTER_LBLRTM_PLOT_THREADS` so that
jobs x workers does not exceed your core count. Workers die with the parent
(`PR_SET_PDEATHSIG`); scratch files `.fl_*` are created in the working
directory and removed on exit.

## Verification

```
scripts/mkcase.sh my_case 1000 1200   # builds TAPE3 via LNFL + a molecfit-style TAPE5
scripts/regress.sh                    # every case vs the stock binary (time + accuracy)
scripts/identity.sh                   # every case: default fast path vs the plain serial path, byte for byte
python3 scripts/explore.py CASE ...   # speed/error of parameter variants
```

`tests/fuzz_fastfmt.f90` and `tests/fuzz_accsum.f90` fuzz the two
bit-exactness claims.

## What does not help (measured)

* **Accuracy knobs.** `SAMPLE` 4 -> 1 gives only 1.35x; raising `DPTMIN`/`DPTFAC`
  500x gives 1.03x; cutting the wing cutoff `BOUND4` 25 -> 5 cm-1 gives <=1.3x.
  With molecfit's real settings the cost is per-line-per-layer overhead and
  merging, not line count or grid density, and the error grows quickly.
* **Spectral chunking** (running sub-ranges in parallel) was tried and removed:
  every layer is sampled on a grid anchored at the run's start, so sub-ranges
  differ from the full run by ~1e-3-5e-3, for 1.4-2.9x. Layer-parallelism is
  exact and faster.
* `-ffast-math`, LTO, PGO: <= 2%.
* GPU: the hot loops (`convf4_`, `cnvfnv_`) are called thousands of times with
  tiny work per call, and `CONVF4`'s weak-line rejection depends on the running
  line sum. It would need LBLRTM restructured around batched layers and panels.

## Not done

* **LNFL** takes ~19-30 s per new spectral range (formatted parse of a 771 MB
  ASCII file whose lines are not globally sorted). Unchanged.
* Only the single-precision gfortran build is validated, and only the default
  `IMRG=0` layer loop is accelerated beyond the serial kernels.
