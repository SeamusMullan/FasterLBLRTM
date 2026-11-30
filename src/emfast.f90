! FasterLBLRTM: vectorizable form of the LTE emission/transmittance loop in
! XMERGE/EMIN (LBLRTM 12.11), for the common case: no aerosols (IAFBB = -1)
! (XKTA > 0, a layer temperature gradient, adds a second Planck per point).
!
! The original loop evaluates, for every grid point of every layer,
!     BB    = PLANCK(VI,XKT)               (one double-precision exp)
!     TR    = exp(-OD),  F = ...,  EM = (1-TR)*BB
! with VI accumulated by VI = VI + DVP. Written branch-free over an index
! (VI = VI0 + k*DVP) it vectorizes. The formulas are the original ones; the
! only numerical difference is the grid wavenumber (k*DVP instead of a running
! double-precision sum: ~1e-13 relative), far below single-precision output.
module emfast
  use phys_consts, only: radcn1
  use lblparams, only: od_lo
  implicit none
  private
  public :: emin_lte_fast
contains
  ! PLANCK(VI,XKT) of xmerge.f90, branch-free (returns REAL*4 like the original)
  pure elemental function planck_bf(vi, vkt, rc1) result(b)
    real(8), intent(in) :: vi, vkt, rc1
    real(4) :: b
    real(8) :: viokt, e, p_lo, p_hi, vp
    viokt = vi / vkt
    e = exp(-viokt)
    p_lo = (vi * vi) * vkt / (1. + 0.5 * viokt)
    p_hi = (vi * vi * vi) * e / (1d0 - e)
    if (viokt < 1d-2) then
      vp = p_lo
    else if (viokt <= 80d0) then
      vp = p_hi
    else
      vp = 0d0
    end if
    b = real(vp * rc1, 4)
  end function planck_bf

  subroutine emin_lte_fast(vi0, dvp, xkt, xkta, i1, i2, tr, em)
    real(8), intent(in) :: vi0
    real(4), intent(in) :: dvp, xkt, xkta
    integer, intent(in) :: i1, i2
    real(4), intent(inout) :: tr(*)
    real(4), intent(out) :: em(*)
    real(8) :: vkt, vkta, vi, rc1
    real(4) :: bb, bb_dif, odvi, tr_i, f_i, safe
    logical :: two_temps
    real(4), parameter :: rec_6 = 1. / 6.
    integer :: i

    rc1 = radcn1
    vkt = real(xkt, 8)
    two_temps = xkta > 0.
    vkta = real(max(xkta, 1.0), 8)
!$omp simd private(vi, bb, bb_dif, odvi, tr_i, f_i, safe)
    do i = i1, i2
      vi = vi0 + real(i - i1, 8) * real(dvp, 8)
      bb = planck_bf(vi, vkt, rc1)
      bb_dif = 0.
      if (two_temps) bb_dif = planck_bf(vi, vkta, rc1) - bb
      odvi = tr(i)
      if (odvi < -od_lo) odvi = -od_lo
      tr_i = exp(-odvi)
      safe = max(odvi, 1.0e-30)
      if (odvi <= od_lo) then
        f_i = rec_6 * odvi
      else
        f_i = 1. - 2. * (tr_i / (tr_i - 1.) + 1. / safe)
      end if
      tr(i) = tr_i
      em(i) = (1. - tr_i) * (bb + bb_dif * f_i)
    end do
  end subroutine emin_lte_fast
end module emfast

subroutine emin_lte_fast_ext(vi0, dvp, xkt, xkta, i1, i2, tr, em)
  use emfast
  real(8) :: vi0
  real(4) :: dvp, xkt, xkta, tr(*), em(*)
  integer :: i1, i2
  call emin_lte_fast(vi0, dvp, xkt, xkta, i1, i2, tr, em)
end subroutine emin_lte_fast_ext
