! FasterLBLRTM: in-RAM replacement for the sequential unformatted files that
! carry layer optical depths / accumulated spectra through the default
! (IMRG=0) layer loop of XLAYER: KFILE (10), LFILE (11), MFILE (12).
!
! LBLRTM moves all of this through BUFIN/BUFOUT, i.e. one Fortran I/O
! statement (~4 us of libgfortran overhead plus a syscall-backed copy) per
! panel record, ~100k records per run. While the loop runs, BUFIN/BUFOUT on
! these units operate on memory instead, with the same sequential-record
! semantics (a write truncates the file after the written record; REWIND
! resets the position; reading past the end or past a record's length gives
! IEOF = 0). At loop exit the contents are written back to the real files in
! ordinary Fortran record format so later jobs see exactly what they always
! saw.
!
! A unit can also be attached to a read-only mmap of a raw image written by
! a layer worker (see layerpar), so the parent reads records in place.
!
! Disable with FASTER_LBLRTM_NO_RAMFILES=1.
module ramfile
  use iso_c_binding
  implicit none
  private
  public :: rf_begin_m, rf_end_m, rf_active_m, rf_out_m, rf_in_m, rf_rewind_m
  public :: rf_reset_m, rf_attach_m, rf_detach_m, rf_dump_m

  interface
    function c_open(path, flags) bind(C, name='open') result(fd)
      import :: c_int, c_char
      character(kind=c_char), dimension(*), intent(in) :: path
      integer(c_int), value :: flags
      integer(c_int) :: fd
    end function c_open
    function c_open3(path, flags, mode) bind(C, name='open') result(fd)
      import :: c_int, c_char
      character(kind=c_char), dimension(*), intent(in) :: path
      integer(c_int), value :: flags, mode
      integer(c_int) :: fd
    end function c_open3
    function c_write(fd, buf, count) bind(C, name='write') result(r)
      import :: c_int, c_ptr, c_size_t, c_long
      integer(c_int), value :: fd
      type(c_ptr), value :: buf
      integer(c_size_t), value :: count
      integer(c_long) :: r
    end function c_write
    function c_close(fd) bind(C, name='close') result(r)
      import :: c_int
      integer(c_int), value :: fd
      integer(c_int) :: r
    end function c_close
    function c_mmap(addr, length, prot, flags, fd, offset) bind(C, name='mmap') result(p)
      import :: c_ptr, c_size_t, c_int, c_long
      type(c_ptr), value :: addr
      integer(c_size_t), value :: length
      integer(c_int), value :: prot, flags, fd
      integer(c_long), value :: offset
      type(c_ptr) :: p
    end function c_mmap
    function c_munmap(addr, length) bind(C, name='munmap') result(r)
      import :: c_ptr, c_size_t, c_int
      type(c_ptr), value :: addr
      integer(c_size_t), value :: length
      integer(c_int) :: r
    end function c_munmap
    function c_unlink(path) bind(C, name='unlink') result(r)
      import :: c_int, c_char
      character(kind=c_char), dimension(*), intent(in) :: path
      integer(c_int) :: r
    end function c_unlink
  end interface

  integer, parameter :: MAXU = 16
  type rfile
    logical :: on = .false.
    logical :: mapped = .false.
    integer(1), allocatable :: d(:)
    integer(1), pointer :: p(:) => null()   ! points at d or at the mmap
    integer(8) :: n = 0                     ! bytes in use
    integer(8) :: pos = 0
    type(c_ptr) :: maddr = c_null_ptr
    integer(8) :: msize = 0
    character(len=96) :: mpath = ' '
  end type rfile
  type(rfile), target, save :: rf(MAXU)
  logical, save :: enabled = .true.
  logical, save :: checked = .false.
  integer, parameter :: UBEG = 10, UEND = 12

contains

  logical function rf_active_m(u)
    integer, intent(in) :: u
    rf_active_m = .false.
    if (u < 1 .or. u > MAXU) return
    rf_active_m = rf(u)%on
  end function rf_active_m

  subroutine grow(u, need)
    integer, intent(in) :: u
    integer(8), intent(in) :: need
    integer(1), allocatable :: tmp(:)
    integer(8) :: cap
    if (.not. allocated(rf(u)%d)) then
      cap = max(need, 1048576_8)
      allocate (rf(u)%d(cap))
      rf(u)%p => rf(u)%d
      return
    end if
    if (need <= size(rf(u)%d, kind=8)) return
    cap = max(need, 2_8 * size(rf(u)%d, kind=8))
    allocate (tmp(cap))
    if (rf(u)%n > 0) tmp(1:rf(u)%n) = rf(u)%d(1:rf(u)%n)
    call move_alloc(tmp, rf(u)%d)
    rf(u)%p => rf(u)%d
  end subroutine grow

  subroutine rf_begin_m()
    integer :: u
    character(len=8) :: envv
    integer :: el
    if (.not. checked) then
      checked = .true.
      call get_environment_variable('FASTER_LBLRTM_NO_RAMFILES', envv, el)
      if (el > 0) enabled = .false.
    end if
    if (.not. enabled) return
    do u = UBEG, UEND
      rf(u)%on = .true.
      rf(u)%mapped = .false.
      rf(u)%n = 0
      rf(u)%pos = 0
    end do
  end subroutine rf_begin_m

  subroutine rf_reset_m(u)
    integer, intent(in) :: u
    if (.not. rf_active_m(u)) return
    if (rf(u)%mapped) call rf_detach_m(u)
    rf(u)%n = 0
    rf(u)%pos = 0
  end subroutine rf_reset_m

  subroutine rf_rewind_m(u)
    integer, intent(in) :: u
    if (rf_active_m(u)) rf(u)%pos = 0
  end subroutine rf_rewind_m

  ! BUFOUT: write one record of nw 4-byte words
  subroutine rf_out_m(u, arr, nw)
    integer, intent(in) :: u, nw
    integer(4), intent(in) :: arr(*)
    integer(8) :: nb, need
    integer(4), pointer :: dst(:)
    integer(4) :: hdr
    nb = 4_8 * int(nw, 8)
    if (rf(u)%mapped) call rf_detach_m(u)    ! writing: leave read-only mode
    need = rf(u)%pos + 4_8 + nb
    call grow(u, need)
    hdr = int(nb, 4)
    rf(u)%p(rf(u)%pos + 1: rf(u)%pos + 4) = transfer(hdr, rf(u)%p(1:4))
    if (nw > 0) then
      call c_f_pointer(c_loc(rf(u)%p(rf(u)%pos + 5)), dst, [nw])
      dst(1:nw) = arr(1:nw)
    end if
    rf(u)%pos = need
    rf(u)%n = need                           ! a write truncates what follows
  end subroutine rf_out_m

  ! BUFIN: read next record into arr (nw words). ieof = 0 at end / error.
  subroutine rf_in_m(u, arr, nw, ieof)
    integer, intent(in) :: u, nw
    integer(4), intent(out) :: arr(*)
    integer, intent(out) :: ieof
    integer(4) :: hdr
    integer(8) :: nb
    integer(4), pointer :: src(:)
    ieof = 1
    if (rf(u)%pos + 4 > rf(u)%n) then
      ieof = 0
      return
    end if
    hdr = transfer(rf(u)%p(rf(u)%pos + 1: rf(u)%pos + 4), hdr)
    nb = 4_8 * int(nw, 8)
    if (nb > int(hdr, 8)) then               ! asking for more than the record holds
      rf(u)%pos = rf(u)%pos + 4_8 + int(hdr, 8)
      ieof = 0
      return
    end if
    if (nw > 0) then
      call c_f_pointer(c_loc(rf(u)%p(rf(u)%pos + 5)), src, [nw])
      arr(1:nw) = src(1:nw)
    end if
    rf(u)%pos = rf(u)%pos + 4_8 + int(hdr, 8)
  end subroutine rf_in_m

  ! ---- raw image <-> file (worker -> parent hand-over) ----
  subroutine rf_dump_m(u, path)
    integer, intent(in) :: u
    character(len=*), intent(in) :: path
    integer(c_int) :: fd, r
    integer(c_long) :: w
    integer(8) :: done
    fd = c_open3(trim(path)//c_null_char, int(z'241', c_int), int(o'644', c_int))  ! O_WRONLY|O_CREAT|O_TRUNC
    if (fd < 0) return
    done = 0
    do while (done < rf(u)%n)
      w = c_write(fd, c_loc(rf(u)%p(done + 1)), int(rf(u)%n - done, c_size_t))
      if (w <= 0) exit
      done = done + w
    end do
    r = c_close(fd)
  end subroutine rf_dump_m

  subroutine rf_attach_m(u, path, ok)
    integer, intent(in) :: u
    character(len=*), intent(in) :: path
    integer, intent(out) :: ok
    integer(c_int) :: fd, r
    integer(8) :: sz
    ok = 0
    if (.not. rf_active_m(u)) return
    call rf_detach_m(u)
    inquire (file=trim(path), size=sz)
    if (sz < 0) return
    if (sz == 0) then
      rf(u)%n = 0; rf(u)%pos = 0; rf(u)%mpath = path
      ok = 1
      return
    end if
    fd = c_open(trim(path)//c_null_char, 0_c_int)
    if (fd < 0) return
    rf(u)%maddr = c_mmap(c_null_ptr, int(sz, c_size_t), 1_c_int, int(z'8001', c_int), fd, 0_c_long)
    r = c_close(fd)
    if (.not. c_associated(rf(u)%maddr) .or. transfer(rf(u)%maddr, 0_c_intptr_t) == -1_c_intptr_t) return
    call c_f_pointer(rf(u)%maddr, rf(u)%p, [sz])
    rf(u)%mapped = .true.
    rf(u)%msize = sz
    rf(u)%n = sz
    rf(u)%pos = 0
    rf(u)%mpath = path
    ok = 1
  end subroutine rf_attach_m

  ! unmap and delete the raw image of a previously attached layer file
  subroutine rf_detach_m(u)
    integer, intent(in) :: u
    integer(c_int) :: r
    if (rf(u)%mapped) then
      r = c_munmap(rf(u)%maddr, int(rf(u)%msize, c_size_t))
      rf(u)%mapped = .false.
      nullify (rf(u)%p)
      if (allocated(rf(u)%d)) rf(u)%p => rf(u)%d
      rf(u)%n = 0
      rf(u)%pos = 0
    end if
    if (len_trim(rf(u)%mpath) > 0) then
      r = c_unlink(trim(rf(u)%mpath)//c_null_char)
      rf(u)%mpath = ' '
    end if
  end subroutine rf_detach_m

  ! Write the RAM contents back into the real files in gfortran's unformatted
  ! sequential format (4-byte record markers, -frecord-marker=4): the exact
  ! image the original Fortran WRITEs would have produced.
  subroutine rf_end_m()
    integer :: u, ios, nrec
    integer(8) :: pos, o, total, done
    integer(4) :: hdr
    integer(1), allocatable, target :: img(:)
    character(len=256) :: fn
    integer(c_int) :: fd, r
    integer(c_long) :: w
    do u = UBEG, UEND
      if (.not. rf(u)%on) cycle
      fn = ' '
      inquire (unit=u, name=fn)
      ! size of the on-disk image: each record gains a trailing marker
      nrec = 0
      pos = 0
      do while (pos + 4 <= rf(u)%n)
        hdr = transfer(rf(u)%p(pos + 1: pos + 4), hdr)
        nrec = nrec + 1
        pos = pos + 4_8 + int(hdr, 8)
      end do
      total = rf(u)%n + 4_8 * nrec
      if (nrec > 0 .and. len_trim(fn) > 0) then
        close (u, iostat=ios)
        allocate (img(total))
        pos = 0; o = 0
        do while (pos + 4 <= rf(u)%n)
          hdr = transfer(rf(u)%p(pos + 1: pos + 4), hdr)
          img(o + 1: o + 4) = rf(u)%p(pos + 1: pos + 4)               ! leading marker
          if (hdr > 0) img(o + 5: o + 4 + hdr) = rf(u)%p(pos + 5: pos + 4 + hdr)
          img(o + 5 + hdr: o + 8 + hdr) = rf(u)%p(pos + 1: pos + 4)   ! trailing marker
          pos = pos + 4_8 + int(hdr, 8)
          o = o + 8_8 + int(hdr, 8)
        end do
        fd = c_open3(trim(fn)//c_null_char, int(z'241', c_int), int(o'644', c_int))
        if (fd >= 0) then
          done = 0
          do while (done < total)
            w = c_write(fd, c_loc(img(done + 1)), int(total - done, c_size_t))
            if (w <= 0) exit
            done = done + w
          end do
          r = c_close(fd)
        end if
        deallocate (img)
        open (unit=u, file=trim(fn), status='old', form='unformatted', position='append', iostat=ios)
      end if
      if (rf(u)%mapped .or. len_trim(rf(u)%mpath) > 0) call rf_detach_m(u)
      if (allocated(rf(u)%d)) deallocate (rf(u)%d)
      nullify (rf(u)%p)
      rf(u)%n = 0
      rf(u)%pos = 0
      rf(u)%on = .false.
    end do
  end subroutine rf_end_m
end module ramfile

! ---- external wrappers (implicit-interface callers in the legacy code) ----
subroutine rf_begin()
  use ramfile
  call rf_begin_m()
end subroutine rf_begin

subroutine rf_end()
  use ramfile
  call rf_end_m()
end subroutine rf_end

logical function rf_active(u)
  use ramfile
  integer :: u
  rf_active = rf_active_m(u)
end function rf_active

subroutine rf_out(u, arr, nw)
  use ramfile
  integer :: u, nw
  integer(4) :: arr(*)
  call rf_out_m(u, arr, nw)
end subroutine rf_out

subroutine rf_in(u, arr, nw, ieof)
  use ramfile
  integer :: u, nw, ieof
  integer(4) :: arr(*)
  call rf_in_m(u, arr, nw, ieof)
end subroutine rf_in

subroutine rf_rewind(u)
  use ramfile
  integer :: u
  call rf_rewind_m(u)
end subroutine rf_rewind

subroutine rf_reset(u)
  use ramfile
  integer :: u
  call rf_reset_m(u)
end subroutine rf_reset

subroutine rf_attach(u, path, ok)
  use ramfile
  integer :: u, ok
  character(len=*) :: path
  call rf_attach_m(u, path, ok)
end subroutine rf_attach

subroutine rf_detach(u)
  use ramfile
  integer :: u
  call rf_detach_m(u)
end subroutine rf_detach

subroutine rf_dump(u, path)
  use ramfile
  integer :: u
  character(len=*) :: path
  call rf_dump_m(u, path)
end subroutine rf_dump
