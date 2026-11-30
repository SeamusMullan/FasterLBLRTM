! FasterLBLRTM: bit-exact, vectorizable emulation of a float32 running sum.
!
! LBLRTM builds abscissae by repeated single-precision addition
!     XJJ = XJJ + DVR4
! The accumulated rounding is part of the reference results, so we must
! reproduce it exactly. The serial dependency chain is slow, but within one
! binade [2^e, 2^(e+1)) the running sum s lies on the grid of spacing
! ulp = 2^(e-23), so  fl(s + d) = s + RN_ulp(d)  independent of s (unless d
! is an exact half-ulp tie). The sequence is therefore an arithmetic
! progression with step r = RN_ulp(d) until s leaves the binade. Binade
! crossings, ties, and s = 0 use one ordinary serial step.
!
!   out(k+1) = s_k - sub,   s_0 = x0,  s_{k+1} = fl(s_k + d),  k = 0..n-1
module accsum
  implicit none
  private
  public :: acc_fill
contains
  subroutine acc_fill(x0, d, n, sub, out)
    real(4), intent(in) :: x0, d, sub
    integer, intent(in) :: n
    real(4), intent(out) :: out(*)
    real(4) :: s, base, r
    real(8) :: q, ulp, top, ds, dr
    integer :: k, e, m, j

    if (n <= 0) return
    s = x0
    out(1) = s - sub
    k = 1
    do while (k < n)
      ! (a) closed-form run inside the current binade
      if (s > 0.0 .and. d > 0.0) then
        e = exponent(s) - 1                    ! 2^e <= s < 2^(e+1)
        ulp = scale(1.0d0, e - 23)
        q = real(d, 8) / ulp
        if (q - floor(q) /= 0.5d0) then        ! not an exact tie
          base = scale(1.0, e)
          r = (base + d) - base                ! RN_ulp(d), exact subtraction
          if (r > 0.0) then
            top = scale(1.0d0, e + 1)
            ds = real(s, 8)
            dr = real(r, 8)
            m = min(floor((top - ulp - ds) / dr), n - k)
            if (m > 0) then
              ! j*r and s + j*r are exact multiples of ulp below 2^(e+1),
              ! hence exact in float32 (FMA or not): vectorizes 8-wide.
!$omp simd
              do j = 1, m
                out(k + j) = (s + real(j, 4) * r) - sub
              end do
              s = real(ds + real(m, 8) * dr, 4)
              k = k + m
            end if
          else
            ! adding d no longer changes s: the sum has stalled
            do j = k + 1, n
              out(j) = s - sub
            end do
            return
          end if
        end if
      end if
      ! (b) one ordinary step (binade crossing, tie, or s == 0)
      if (k < n) then
        s = s + d
        k = k + 1
        out(k) = s - sub
      end if
    end do
  end subroutine acc_fill
end module accsum
