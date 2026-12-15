# FasterLBLRTM - optimized build of AER LBLRTM v12.8 (single precision, gfortran)
# Derived from AER LBLRTM; see LICENSE-AER.md. Research use only.
FC       = gfortran
# Default floating point is IEEE-faithful: no FMA contraction, no -fopenmp-simd, no
# -ffast-math. The result then matches the stock -O0 binary to ~1e-8. The older
# settings are ~25% faster under molecfit but differ by ~4e-5 per call, which
# molecfit's fit amplifies to ~2e-3 in transmission. To get them back:
#   make FPFLAGS="-ffp-contract=fast -fno-trapping-math -fopenmp-simd" XMERGE_FLAGS=-ffast-math
OPT      ?= -O3 -march=x86-64-v3
FPFLAGS  ?= -ffp-contract=off
FCFLAGS  ?= $(OPT) $(FPFLAGS) -frecord-marker=4 -std=legacy -w
BUILD    ?= build
BIN      ?= $(BUILD)/lblrtm

MODS = phys_consts lblparams struct_types solar_cycle planet_earth fastfmt linecache accsum ramfile emfast
SRCS = lblrtm oprop contnm xmerge testmm lblatm lbllow postsub pltlbl \
       lbldum solar nonlte fftscn util_gfortran layerpar
OBJS = $(addprefix $(BUILD)/,$(addsuffix .o,$(MODS) $(SRCS)))

all: $(BIN)

$(BIN): $(OBJS)
	$(FC) $(FCFLAGS) -Wl,-rpath,'$$ORIGIN' -o $@ $^

# module sources first (they produce .mod files used by the rest)
$(BUILD)/phys_consts.o $(BUILD)/lblparams.o $(BUILD)/struct_types.o $(BUILD)/solar_cycle.o $(BUILD)/fastfmt.o $(BUILD)/linecache.o $(BUILD)/accsum.o $(BUILD)/ramfile.o: $(BUILD)/%.o: src/%.f90 | $(BUILD)
	$(FC) -c $(FCFLAGS) -J$(BUILD) -I$(BUILD) $< -o $@
$(BUILD)/planet_earth.o: src/planet_earth.f90 $(BUILD)/phys_consts.o | $(BUILD)
	$(FC) -c $(FCFLAGS) -J$(BUILD) -I$(BUILD) $< -o $@
$(BUILD)/emfast.o: src/emfast.f90 $(BUILD)/phys_consts.o $(BUILD)/lblparams.o | $(BUILD)
	$(FC) -c $(FCFLAGS) -J$(BUILD) -I$(BUILD) $< -o $@

MODOBJS = $(addprefix $(BUILD)/,$(addsuffix .o,$(MODS)))
$(addprefix $(BUILD)/,$(addsuffix .o,$(SRCS))): $(BUILD)/%.o: src/%.f90 $(MODOBJS) | $(BUILD)
	$(FC) -c $(FCFLAGS) -J$(BUILD) -I$(BUILD) $< -o $@

# XMERGE does two exp() per grid point per layer (Planck + transmittance); with
# fast-math the compiler can use vector exp from libmvec. Only this file. Off by
# default (see FPFLAGS above).
XMERGE_FLAGS ?=
$(BUILD)/xmerge.o: FCFLAGS += $(XMERGE_FLAGS)

$(BUILD):
	mkdir -p $(BUILD)

clean:
	rm -rf $(BUILD)

# Self-contained directory: the binary plus the gfortran runtime it needs
# (the binary has rpath=$ORIGIN). Copy the whole directory; use $(DIST)/lblrtm
# in place of molecfit's bin/lblrtm.
DIST ?= dist
dist: $(BIN)
	mkdir -p $(DIST)
	cp -f $(BIN) $(DIST)/lblrtm
	for lib in libgfortran.so.5 libquadmath.so.0; do \
	  f=$$($(FC) -print-file-name=$$lib); \
	  if [ -f "$$f" ]; then cp -fL "$$f" $(DIST)/; fi; \
	done
	@echo "built $(DIST)/lblrtm"

.PHONY: all clean dist
