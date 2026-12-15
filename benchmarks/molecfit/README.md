# molecfit 4.4.4 benchmark (HEN3-938, X-shooter NIR)

End-to-end comparison of the **stock** LBLRTM 12.11 that ships with ESO's
molecfit 4.4.4 against **FasterLBLRTM (branch `lblrtm-12.11`)**, running the
real pipeline (`molecfit_model` -> `molecfit_calctrans` -> `molecfit_correct`)
on the ESO Phase-3 spectrum `ADP.2024-02-29T08:05:55.704` (Hen 3-938, 600 s,
X-shooter NIR, 994-2479 nm, 24,750 pixels). The reference is ESO's own
molecfit 4.4.4 output for the same file (`..._corrected.fits`), whose header
records every setting used; `mkrun.py` rebuilds those settings.

Machine: AMD Ryzen 7 5800X (8 cores / 16 threads), gfortran 16, molecfit kit
4.4.4 (telluriccorr 4.3.3, CPL 7.3.2, LBLRTM 12.11, LNFL 3.2, line database
aer_v_3.8.1.2) built from source.

## Results

Measured with the earlier default flags (FMA, `-fopenmp-simd`, `-ffast-math`).
With the current IEEE-faithful default, the same pipeline is 117 s (4.3x) on a
different machine, and molecfit's output matches stock to ~7e-9. See the main
README, "Accuracy".

| Stage | Stock LBLRTM | FasterLBLRTM | Speed-up |
|---|---:|---:|---:|
| `molecfit_model` (fit; ~500 LBLRTM calls) | 435.6 s | 76.5 s | 5.7x |
| `molecfit_calctrans` (4 large LBLRTM calls) | 59.2 s | 18.8 s | 3.1x |
| `molecfit_correct` | 0.03 s | 0.03 s | - |
| **Whole pipeline** | **494.8 s** | **95.3 s** | **5.2x** |

LBLRTM alone, 40 real captured molecfit calls run back to back
(`scripts/regress_molecfit.sh`): 70.2 s -> 7.9 s (8.9x). In `calctrans` the
four LBLRTM calls fall from 5.9-18.4 s each to 1.0-1.6 s each.

The pipeline speed-up is smaller than the LBLRTM speed-up because molecfit
itself (convolution, the MPFIT fit, ASCII/FITS I/O, profile handling) is not
LBLRTM. It alternates short parallel bursts of LBLRTM calls with serial work,
which shows up as spiky CPU use. That part is molecfit, not LBLRTM.

Fit quality is unchanged. Final chi^2: ESO benchmark 922,087.5, stock rebuild
922,077.9, FasterLBLRTM 922,081.7 (identical for 1, 2, 4 and 8 workers).

### Worker count under molecfit

molecfit launches several LBLRTM calls at once (one per spectral range), so
each call should not also grab every core:

| `FASTER_LBLRTM_LAYER_THREADS` / `PLOT_THREADS` | `molecfit_model` wall |
|---:|---:|
| 1 | 105.8 s |
| 2 | 78.8 s |
| **4** | **76.5 s** |
| 8 (auto default) | 87.7 s |

On a 16-thread machine, 4 is best. Set both variables for molecfit runs.

## Accuracy vs the references

Model transmission (`mtrans`, 24,750 px) and corrected flux:

| Comparison | transmission max abs diff | transmission rms | corrected flux (T>0.2) median / 99th pct rel diff |
|---|---:|---:|---:|
| ESO benchmark vs stock rebuild | 2.2e-3 | 4.1e-4 | 6.5e-5 / 4.5e-3 |
| ESO benchmark vs **FasterLBLRTM** | 2.1e-3 | 3.9e-4 | 6.1e-5 / 4.3e-3 |
| stock rebuild vs **FasterLBLRTM** | **1.6e-4** | **1.7e-5** | **3.5e-6 / 1.9e-4** |

FasterLBLRTM differs from the stock binary by far less than either differs
from ESO's file; the remaining ~4e-4 gap to the benchmark is the pipeline
(GDAS profile retrieval, input rescaling, build), not LBLRTM.

On all 40 captured real calls: 0 accuracy failures (worst
max|d|/max = 8.2e-5), and the fast path is byte-identical to the plain
serial path of the same binary (0 failures).

## Reproducing

1. `build_molecfit_deps.sh`: builds cfitsio, wcslib, fftw, CPL, esorex,
   telluriccorr, molecfit from the ESO kit into a private prefix. Needs gcc
   with `-std=gnu17` (the old C sources use `nullptr` as an identifier) and
   `FLEX=:` for wcslib. The kit's `molecfit_third_party` target builds stock
   LBLRTM/LNFL and installs the line database.
2. Move the stock binary to `lblrtm.stock` and install `lblrtm_wrapper.sh`
   as `lblrtm`. It runs `$LBL_BIN`, logs per-call wall time to `$LBL_LOG`, and
   can capture inputs (`LBL_CAPTURE`).
3. `mkrun.py` creates a run directory (SOF + parameters) from the benchmark's
   header; `run_model.sh` / `run_stage.sh` run the recipes; `sweep.sh` varies
   worker counts; `compare_runs.py` compares outputs.

Paths in these scripts are for the layout used here; edit them.
