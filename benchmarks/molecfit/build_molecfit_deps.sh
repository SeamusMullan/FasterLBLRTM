#!/bin/bash
# Build molecfit 4.4.4 dependency chain into a private prefix. usage: build_deps.sh <stage...>
set -e
R=/home/sarah/Coding/Fizix/molecfit-4.4.4
K=$R/src/molecfit-kit-4.4.4
P=$R/install
B=$R/build
J=-j16
mkdir -p $P $B
export PATH=$P/bin:$PATH
export PKG_CONFIG_PATH=$P/lib/pkgconfig
export LD_LIBRARY_PATH=$P/lib
export CPPFLAGS="-I$P/include"
export CFLAGS="-O2 -std=gnu17 -Wno-error"
export CXXFLAGS="-O2 -std=gnu++17"
export LDFLAGS="-L$P/lib"
stage() { echo "=== STAGE $1 $(date +%T)"; }
for s in "$@"; do case $s in
cfitsio)
  stage cfitsio; rm -rf $B/cfitsio-4.5.0; tar -xzf $K/cfitsio-4.5.0.tar.gz -C $B; cd $B/cfitsio-4.5.0
  ./configure --prefix=$P --enable-sse2 --enable-ssse3 --enable-reentrant > $B/cfitsio.log 2>&1
  make $J >> $B/cfitsio.log 2>&1; make shared >> $B/cfitsio.log 2>&1 || true; make install >> $B/cfitsio.log 2>&1 ;;
wcslib)
  stage wcslib; rm -rf $B/wcslib-8.2.2; tar -xjf $K/wcslib-8.2.2.tar.bz2 -C $B; cd $B/wcslib-8.2.2
  ./configure --prefix=$P --disable-fortran --without-pgplot --with-cfitsiolib=$P/lib --with-cfitsioinc=$P/include FLEX=: > $B/wcslib.log 2>&1
  make $J >> $B/wcslib.log 2>&1; make install >> $B/wcslib.log 2>&1 ;;
fftw)
  stage fftw; rm -rf $B/fftw-3.3.10; tar -xzf $K/fftw-3.3.10.tar.gz -C $B; cd $B/fftw-3.3.10
  ./configure --prefix=$P --disable-fortran --enable-shared --enable-sse2 --enable-avx > $B/fftw.log 2>&1
  make $J >> $B/fftw.log 2>&1; make install >> $B/fftw.log 2>&1
  make distclean >> $B/fftw.log 2>&1
  ./configure --prefix=$P --disable-fortran --enable-shared --enable-float --enable-sse --enable-avx >> $B/fftw.log 2>&1
  make $J >> $B/fftw.log 2>&1; make install >> $B/fftw.log 2>&1 ;;
cpl)
  stage cpl; rm -rf $B/cpl-7.3.2; tar -xzf $K/cpl-7.3.2.tar.gz -C $B; cd $B/cpl-7.3.2
  ./configure --prefix=$P --with-wcslib=$P --with-cfitsio=$P --with-fftw=$P --enable-gasgano=no CPPFLAGS="-I$P/include -DCX_DISABLE_ASSERT -DL2_CACHE_BYTES=0" > $B/cpl.log 2>&1
  make $J >> $B/cpl.log 2>&1; make install >> $B/cpl.log 2>&1 ;;
esorex)
  stage esorex; rm -rf $B/esorex-3.13.10; tar -xzf $K/esorex-3.13.10.tar.gz -C $B; cd $B/esorex-3.13.10
  ./configure --prefix=$P --with-cpl=$P --with-cext=$P > $B/esorex.log 2>&1
  make $J >> $B/esorex.log 2>&1; make install >> $B/esorex.log 2>&1 ;;
telluriccorr)
  stage telluriccorr; cd $B/tc/telluriccorr-4.3.3
  ./configure --prefix=$P --with-cpl=$P > $B/tc.log 2>&1
  make $J >> $B/tc.log 2>&1; make install >> $B/tc.log 2>&1 ;;
molecfit)
  stage molecfit; rm -rf $B/molecfit-4.4.4; tar -xzf $K/molecfit-4.4.4.tar.gz -C $B; cd $B/molecfit-4.4.4
  ./configure --prefix=$P --with-cpl=$P --with-telluriccorr=$P > $B/mf.log 2>&1
  make $J >> $B/mf.log 2>&1; make install >> $B/mf.log 2>&1 ;;
esac; done
echo "=== DONE $*"
