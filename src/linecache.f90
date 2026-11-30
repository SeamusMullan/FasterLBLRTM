! FasterLBLRTM: in-memory cache for the line database (TAPE3).
!
! Upstream LBLRTM re-reads TAPE3 from disk (through the OS page cache) twice
! per layer: ~77 passes over a 50 MB file = 3.9 GB of read() traffic in the
! reference example. We load the file once into RAM and serve BUFIN_sgl()
! requests for the line-file unit from memory, tracking a record cursor that
! mirrors the Fortran sequential-unformatted position.
!
! Header records are still read through the real unit; callers advance the
! cache cursor past them with LC_SKIP. Every REWIND of the line file is
! mirrored by LC_REWIND.
!
! Set environment variable FASTER_LBLRTM_NO_LINECACHE=1 to disable.
! Files larger than MAXBYTES are not cached (original behaviour is kept).
module linecache
  use iso_c_binding
  implicit none
  integer(1), allocatable, target, save :: img(:)
  integer(8), save :: nbytes = 0, pos = 0
  integer, save :: cunit = -1
  logical, save :: active = .false.
  character(len=1024), save :: cname = ' '
  integer(8), parameter :: MAXBYTES = 6000000000_8
contains
  subroutine lc_init_m(u)
    integer, intent(in) :: u
    character(len=1024) :: fname
    character(len=8) :: envv
    integer(8) :: sz
    integer :: iu, ios, el
    call get_environment_variable('FASTER_LBLRTM_NO_LINECACHE', envv, el)
    if (el > 0) then
      active = .false.
      return
    end if
    fname = ' '
    inquire (unit=u, name=fname)
    if (len_trim(fname) == 0) then
      call lc_disable_m()
      return
    end if
    inquire (file=trim(fname), size=sz)
    ! same file as already cached (a TAPE5 can hold several jobs)? keep image
    if (active .and. u == cunit .and. trim(fname) == trim(cname) .and. sz == nbytes) then
      pos = 0
      return
    end if
    call lc_disable_m()
    if (sz <= 8 .or. sz > MAXBYTES) return
    open (newunit=iu, file=trim(fname), access='stream', form='unformatted', &
          action='read', status='old', iostat=ios)
    if (ios /= 0) return
    allocate (img(sz), stat=ios)
    if (ios /= 0) then
      close (iu)
      return
    end if
    read (iu, iostat=ios) img
    close (iu)
    if (ios /= 0) then
      deallocate (img)
      return
    end if
    nbytes = sz
    pos = 0
    cunit = u
    cname = fname
    active = .true.
  end subroutine lc_init_m

  subroutine lc_disable_m()
    if (allocated(img)) deallocate (img)
    active = .false.
    nbytes = 0
    pos = 0
    cname = ' '
  end subroutine lc_disable_m

  ! advance cursor over nrec records
  subroutine lc_skip_m(nrec)
    integer, intent(in) :: nrec
    integer :: k
    integer(4) :: rl
    do k = 1, nrec
      if (pos + 4 > nbytes) return
      rl = transfer(img(pos+1:pos+4), rl)
      if (rl < 0) then
        pos = nbytes
        return
      end if
      pos = pos + 8_8 + int(rl, 8)
    end do
  end subroutine lc_skip_m

  ! read next record into iarray (at most iwords 4-byte words); ieof=0 at EOF
  subroutine lc_read_m(iarray, iwords, ieof)
    real(4), intent(out) :: iarray(*)
    integer, intent(in) :: iwords
    integer, intent(out) :: ieof
    integer(4) :: rl
    integer(8) :: nb, nw
    real(4), pointer :: src(:)
    if (pos + 4 > nbytes) then
      ieof = 0
      return
    end if
    rl = transfer(img(pos+1:pos+4), rl)
    if (rl < 0) then
      ieof = 0
      return
    end if
    nb = min(int(rl, 8), 4_8 * int(iwords, 8))
    nw = nb / 4_8
    if (nw > 0) then
      call c_f_pointer(c_loc(img(pos+5)), src, [nw])
      iarray(1:nw) = src(1:nw)
    end if
    pos = pos + 8_8 + int(rl, 8)
    ieof = 1
  end subroutine lc_read_m
end module linecache

! ---- external wrappers (implicit-interface callers in the legacy code) ----
subroutine lc_init(u)
  use linecache
  integer :: u
  call lc_init_m(u)
end subroutine lc_init

subroutine lc_disable()
  use linecache
  call lc_disable_m()
end subroutine lc_disable

subroutine lc_rewind(u)
  use linecache
  integer :: u
  if (active .and. u == cunit) pos = 0
end subroutine lc_rewind

subroutine lc_skip(u, nrec)
  use linecache
  integer :: u, nrec
  if (active .and. u == cunit) call lc_skip_m(nrec)
end subroutine lc_skip

logical function lc_is(u)
  use linecache
  integer :: u
  lc_is = active .and. (u == cunit)
end function lc_is

subroutine lc_read(iarray, iwords, ieof)
  use linecache
  real(4) :: iarray(*)
  integer :: iwords, ieof
  call lc_read_m(iarray, iwords, ieof)
end subroutine lc_read
