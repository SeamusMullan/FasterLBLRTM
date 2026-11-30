! FasterLBLRTM: bit-exact, vectorizable emulation of a float32 running sum.
!
! LBLRTM builds abscissae by repeated single-precision addition
!     XJJ = XJJ + DVR4
! The accumulated rounding is part of the reference results, so we must
! reproduce it exactly. The serial dependency chain is slow, but within one
! binade [2^e, 2^(e+1)) the running sum s lies on the grid of spacing
! ulp = 2^(e-23), so  fl(s + d) = s + RN_ulp(d)  independent of s (unless d
! is an exact half-ulp tie). The sequence is therefore an arithmetic
! progression with step r(e) = RN_ulp(d) until s leaves the binade.
! Binade crossings, ties and s = 0 use one ordinary serial step.
!
! d is constant over many calls (DVR4 of a layer), so r(e), 1/r(e) and the
! tie flags are tabulated once per distinct d.
!
!   out(k+1) = s_k - sub,   s_0 = x0,  s_{k+1} = fl(s_k + d),  k = 0..n-1
module accsum
  implicit none
  private
  public :: acc_fill

  integer, parameter :: EMIN = -60, EMAX = 30
  real(4), save :: dcache = -1.0
  real(4), save :: rtab(EMIN:EMAX), rinv(EMIN:EMAX), topm(EMIN:EMAX)
  logical, save :: oktab(EMIN:EMAX)     ! closed form allowed (no tie, r > 0)
  logical, save :: stall(EMIN:EMAX)     ! r == 0: sum no longer changes
!$omp threadprivate(dcache, rtab, rinv, topm, oktab, stall)
contains

  subroutine build_tab(d)
    real(4), intent(in) :: d
    integer :: e
    real(8) :: ulp, q
    real(4) :: base
    do e = EMIN, EMAX
      ulp = scale(1.0d0, e - 23)
      q = real(d, 8) / ulp
      base = scale(1.0, e)
      rtab(e) = (base + d) - base
      topm(e) = scale(1.0, e + 1) - real(ulp, 4)
      oktab(e) = (q - floor(q) /= 0.5d0) .and. (rtab(e) > 0.0)
      stall(e) = (rtab(e) <= 0.0) .and. (q - floor(q) /= 0.5d0)
      if (rtab(e) > 0.0) then
        rinv(e) = 1.0 / rtab(e)
      else
        rinv(e) = 0.0
      end if
    end do
    dcache = d
  end subroutine build_tab

  subroutine acc_fill(x0, d, n, sub, out)
    real(4), intent(in) :: x0, d, sub
    integer, intent(in) :: n
    real(4), intent(out) :: out(*)
    real(4) :: s, r, tm, x
    integer :: k, e, m, j

    if (n <= 0) return
    if (d /= dcache) call build_tab(d)
    s = x0
    out(1) = s - sub
    k = 1
    do while (k < n)
      if (s > 0.0 .and. d > 0.0) then
        e = int(ishft(transfer(s, 0), -23)) - 127       ! 2^e <= s < 2^(e+1)
        if (e >= EMIN .and. e <= EMAX) then
          if (oktab(e)) then
            r = rtab(e)
            tm = topm(e)
            ! in-binade steps m with s + m*r <= tm (all exact in float32)
            x = tm - s
            m = int(x * rinv(e))
            if (s + real(m + 1, 4) * r <= tm) m = m + 1
            if (s + real(m, 4) * r > tm) m = m - 1
            m = min(m, n - k)
            if (m > 0) then
!$omp simd
              do j = 1, m
                out(k + j) = (s + real(j, 4) * r) - sub
              end do
              s = s + real(m, 4) * r
              k = k + m
            end if
          else if (stall(e)) then
            ! adding d no longer changes s: the sum has stalled
            do j = k + 1, n
              out(j) = s - sub
            end do
            return
          end if
        end if
      end if
      ! one ordinary step (binade crossing, tie, or s == 0)
      if (k < n) then
        s = s + d
        k = k + 1
        out(k) = s - sub
      end if
    end do
  end subroutine acc_fill
end module accsum
