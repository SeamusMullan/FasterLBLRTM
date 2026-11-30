! FasterLBLRTM: optional override of the spectral-range centre used to pick
! the per-layer grid spacing DV (Doppler width ~ centre wavenumber).
! Used by the spectral-chunk parallel driver so that every sub-range run
! picks the same DV set as the full-range run. Unset = original behaviour.
real(8) function get_vcenter(default)
  implicit none
  real(8), intent(in) :: default
  logical, save :: init = .false.
  logical, save :: have = .false.
  real(8), save :: val = 0.0d0
  character(len=64) :: s
  integer :: el, ios
  if (.not. init) then
    init = .true.
    call get_environment_variable('FASTER_LBLRTM_VCENTER', s, el)
    if (el > 0) then
      read (s(1:el), *, iostat=ios) val
      have = (ios == 0)
    end if
  end if
  if (have) then
    get_vcenter = val
  else
    get_vcenter = default
  end if
end function get_vcenter

! single-precision twin for callers with implicit REAL*4 typing (name starts with G)
real(4) function get_vcen4(default)
  implicit none
  real(8), intent(in) :: default
  real(8), external :: get_vcenter
  get_vcen4 = real(get_vcenter(default), 4)
end function get_vcen4

! generic tunable: FASTER_LBLRTM_<name> (real), else default
real(8) function get_flparam(name, default)
  implicit none
  character(len=*), intent(in) :: name
  real(8), intent(in) :: default
  character(len=64) :: s
  integer :: el, ios
  real(8) :: v
  get_flparam = default
  call get_environment_variable('FASTER_LBLRTM_'//trim(name), s, el)
  if (el > 0) then
    read (s(1:el), *, iostat=ios) v
    if (ios == 0) get_flparam = v
  end if
end function get_flparam

real(4) function get_flparam4(name, default)
  implicit none
  character(len=*), intent(in) :: name
  real(4), intent(in) :: default
  real(8), external :: get_flparam
  get_flparam4 = real(get_flparam(name, real(default, 8)), 4)
end function get_flparam4
