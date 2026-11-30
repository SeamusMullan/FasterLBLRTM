# FasterLBLRTM

A faster, drop-in build of AER's **LBLRTM v12.8** (single precision, gfortran),
the line-by-line radiative transfer code used by ESO's molecfit.

Same executable name, same `TAPE5`/`TAPE3` inputs, same `TAPE27`/`TAPE28`
ASCII outputs. Nothing in molecfit has to change.

Derived from AER LBLRTM, (c) Atmospheric and Environmental Research, Inc.
See `LICENSE-AER.md`: research use only, keep the notice, no commercial use.

## Results

Single thread, AMD Ryzen 7 5800X, gfortran 16. "Baseline" is the exact build
molecfit makes (`gfortran -frecord-marker=4`, i.e. no optimization flag).

| Case (US std atm, upwelling, PL=1 output) | Baseline | FasterLBLRTM | Speedup |
|---|---:|---:|---:|
| 650-800 cm-1 (CO2 15 um, 195 MB line file) | 44.2 s | 3.9 s | 11.2x |
| 1000-1200 cm-1 (AER example) | 14.1 s | 1.9 s | 7.4x |
| 2300-2400 cm-1 (CO2 4.3 um) | 5.24 s | 0.63 s | 8.3x |

## What changed (and why it is safe)

| Change | Effect | Numerics |
|---|---|---|
| `-O3`, AVX2/FMA (`x86-64-v3`), `-fno-trapping-math` | 2.6x | rounding-level only |
| `CONVF4` inner loop rewritten branch-free so it vectorizes | ~1.5x | same maths; abscissae bit-identical (see `accsum`) |
| `accsum`: closed-form, vectorized, **bit-exact** emulation of the float32 running sum `XJJ = XJJ + DVR4` | keeps the vector loop fast | bit-identical to the serial loop (fuzzed, 3M cases) |
| `linecache`: line database (TAPE3) held in RAM instead of re-read ~77 times per run | 4.2 GB -> 0.4 GB of `read()` | identical data |
| `fastfmt`: bulk formatter for the `PL=1` ASCII output | ~1.1 s on the 1000-1200 case | **byte-identical** text (fuzzed against libgfortran, 25M values) |
| `CPUTIM` uses a vDSO clock instead of a syscall (called ~500k times) | ~0.2 s | only the CPU-time figures in `TAPE6` |
| `VMIN` in `RDLIN` initialised | - | fixes an upstream uninitialised read (stack garbage at `-O0`) |

`TAPE6` timing lines now report wall time since start rather than CPU time.

## Accuracy

Reference = the molecfit-equivalent baseline binary run on identical inputs.
`tests/compare_spectra.py` reports `max|diff| / max|ref|` (tolerance 1e-3, the
single-precision noise floor between compilers) and the worst pointwise
relative difference where `|ref| > 1e-3 max|ref|`.

| Case | TAPE27 range-rel / pointwise | TAPE28 range-rel / pointwise |
|---|---|---|
| 650-800 | 9.5e-5 / 1.7e-4 | 3.3e-5 / 3.8e-5 |
| 1000-1200 | 1.8e-4 / 3.9e-4 | 5.9e-5 / 6.7e-5 |
| 2300-2400 | 1.5e-4 / 3.0e-4 | 2.1e-5 / 2.3e-5 |

For scale: an *unmodified* `-O3` build differs from the `-O0` baseline by up
to 1.3e-4 pointwise on the 2300-2400 case.

## Build

```
make            # -> build/lblrtm
make OPT="-O3 -march=native"   # tune to this CPU (not portable)
```

Needs gfortran >= 10 (uses `-std=legacy`). Not statically linked: copy
`libgfortran.so.5` along if the target machine lacks it.

Use with molecfit: replace `<molecfit>/bin/lblrtm` with `build/lblrtm`.
LNFL (the line-file builder) is unchanged; use molecfit's own.

Set `FASTER_LBLRTM_NO_LINECACHE=1` to disable the in-RAM line cache
(files over 6 GB are never cached).

## Test

```
scripts/mkcase.sh my_case 1000 1200   # builds TAPE3 via LNFL + a TAPE5
scripts/regress.sh                    # all cases vs the baseline binary
```

`tests/fuzz_fastfmt.f90` and `tests/fuzz_accsum.f90` fuzz the two
bit-exactness claims.

## Using more than one core

**Exact, recommended: run independent LBLRTM jobs concurrently.** One job is
single-threaded, but separate jobs (e.g. molecfit's separate spectral ranges,
or separate targets) do not interact and scale almost linearly. Measured on
the 1000-1200 cm-1 case, 8-core / 16-thread CPU:

| Concurrent jobs | Wall | Throughput vs one exact job at a time |
|---:|---:|---:|
| 1 | 2.0 s | 1.0x |
| 4 | 2.0 s | 3.7x |
| 8 | 2.3 s | 6.7x |
| 16 | 3.9 s | 7.9x |

Results are identical to a single run. (Stock molecfit launches its ranges one
after another, so this needs a driver or a patched molecfit; not done here.)

**Experimental, off by default: spectral-chunk driver** (`wrapper/lblrtm`).
Splits one run's wavenumber range into sub-ranges, runs them in parallel and
stitches `TAPE27`/`TAPE28`. Enable with `FASTER_LBLRTM_THREADS=N`. Install the
exact binary as `lblrtm.exact` next to the driver, which is installed as
`lblrtm`. It is **not exact** and I would not use it for anything you cannot
re-check:

* LBLRTM samples every layer on a grid anchored at the start of the run, so a
  sub-range samples each layer at a different phase. Raw spectra differ from
  the full run by ~1e-3 to 5e-3 of the maximum; after Gaussian convolution
  (`tests/compare_convolved.py`) the max difference is 1e-4 to 4e-3 depending
  on band and resolution (worst case: 4.3 um band, FWHM 0.02 cm-1: 1.6e-3
  on TAPE28, 4.4e-3 on TAPE27). That is 10-40x the noise floor of the exact
  build. The first chunk is identical to the full run; the error comes from
  the shifted grid origin, not from the seams.
* Gain is small because every chunk re-processes +-25 cm-1 of line wings:
  1.4x (2300-2400 cm-1), 2.1x (650-800 cm-1), 2.9x (1000-1200 cm-1) at 8
  threads, vs 6-8x for running jobs concurrently.
* The driver passes the full range's centre to each chunk
  (`FASTER_LBLRTM_VCENTER`) so all chunks use the full run's output spacing
  `DV`; without it, one chunk picked a different `DV`.
* Anything other than "one calculation job + one PL=1 plot job" falls back to
  a plain exact run.

## Not done yet

* **GPU.** Hot spots are `convf4_` and `cnvfnv_` (~45% of time) but they are
  called thousands of times with tiny work per call; `CONVF4` also rejects weak
  lines using the *running* line sum, so its line loop cannot be split without
  changing results. A GPU port would need LBLRTM restructured around batched
  layers and panels.
* **LNFL** takes ~19 s per new spectral range (formatted parse of a 771 MB
  ASCII file). Unchanged.
* Only the single-precision gfortran build is validated.
