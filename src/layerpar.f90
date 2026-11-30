! FasterLBLRTM: layer-parallel optical-depth calculation (fork based).
!
! In the default (IMRG=0) layer loop of XLAYER, every layer does
!     OPPATH ; OPDPTH (expensive; writes the layer optical depths to KFILE) ;
!     XMERGE (cheap; merges the layer into the accumulated spectrum, in order)
! OPDPTH of one layer does not depend on any other layer, so NW forked
! workers compute OPDPTH for layers w, w+NW, w+2NW, ... into private files
! while the parent merges layers strictly in order, attaching each worker
! file as its KFILE. Results are the same optical depths the serial run
! computes.
!
! Forked children share open file descriptors (and offsets) with the parent,
! so each worker reopens private copies of the units OPDPTH touches: the line
! file (3), its shrunk-line scratch (9, LNFIL4), the print file (IPR, to
! /dev/null) and writes KFILE (10) to a per-layer file.
!
!   FASTER_LBLRTM_LAYER_THREADS = N   (N <= 1: off, the default)
!
! Anything unexpected (fork failure, dead worker) falls back to computing the
! layer serially in the parent.
module layerpar
  use iso_c_binding
  implicit none
  private
  public :: lp_init_m, lp_attach_m, lp_finish_m, lp_nw_m
  public :: lp_child_prep_m, lp_child_open_m, lp_child_done_m, lp_child_exit_m

  interface
    function c_fork() bind(C, name='fork') result(pid)
      import :: c_int
      integer(c_int) :: pid
    end function c_fork
    function c_getpid() bind(C, name='getpid') result(pid)
      import :: c_int
      integer(c_int) :: pid
    end function c_getpid
    subroutine c_exit(status) bind(C, name='_exit')
      import :: c_int
      integer(c_int), value :: status
    end subroutine c_exit
    function c_waitpid(pid, status, options) bind(C, name='waitpid') result(r)
      import :: c_int
      integer(c_int), value :: pid, options
      integer(c_int) :: status
      integer(c_int) :: r
    end function c_waitpid
    function c_usleep(us) bind(C, name='usleep') result(r)
      import :: c_int
      integer(c_int), value :: us
      integer(c_int) :: r
    end function c_usleep
  end interface

  integer, parameter :: MAXW = 64
  integer, save :: nw = 0
  integer, save :: pids(MAXW) = 0
  logical, save :: alive(MAXW) = .false.
  integer, save :: ppid = 0
  integer, save :: nlay = 0
  character(len=64), save :: attached = ' '
  integer, save :: iamworker = 0

contains

  function lname(layer, tmp) result(s)
    integer, intent(in) :: layer
    logical, intent(in) :: tmp
    character(len=64) :: s
    write (s, '(A,I0,A,I4.4)') '.fl_od_', ppid, '_', layer
    if (tmp) s = trim(s)//'.tmp'
  end function lname

  integer function lp_nw_m()
    lp_nw_m = nw
  end function lp_nw_m

  ! iworker: -1 off, 0 parent (workers started), >0 worker number (in child)
  subroutine lp_init_m(nlayer, ipr, kfile, mfile, lfile, lnfil4, linfil, iworker)
    integer, intent(in) :: nlayer, ipr, kfile, mfile, lfile, lnfil4, linfil
    integer, intent(out) :: iworker
    character(len=16) :: envv
    integer :: el, ios, n, w, u
    integer(c_int) :: pid
    logical :: op

    iworker = -1
    nw = 0
    call get_environment_variable('FASTER_LBLRTM_LAYER_THREADS', envv, el)
    if (el <= 0) return
    read (envv(1:el), *, iostat=ios) n
    if (ios /= 0 .or. n <= 1 .or. nlayer < 2) return
    n = min(n, nlayer, MAXW)
    ppid = int(c_getpid())
    nlay = nlayer
    ! make sure no unwritten buffers are duplicated into the children
    do u = 1, 99
      inquire (unit=u, opened=op)
      if (op) flush (u)
    end do
    call flush(6)
    nw = 0
    do w = 1, n
      pid = c_fork()
      if (pid < 0) exit                       ! fork failed: use what we have
      if (pid == 0) then                      ! child
        iamworker = w
        nw = n
        iworker = w
        return
      end if
      nw = nw + 1
      pids(w) = int(pid)
      alive(w) = .true.
    end do
    if (nw < 1) return
    ! children were forked with the intended n; if some forks failed the
    ! layer->worker map uses nw actual workers only if all n started.
    if (nw /= n) then
      ! inconsistent mapping: do not use parallel mode
      call reap_all()
      nw = 0
      return
    end if
    iworker = 0
  end subroutine lp_init_m

  subroutine reap_all()
    integer :: w, st
    integer(c_int) :: r
    do w = 1, MAXW
      if (alive(w)) then
        r = c_waitpid(int(pids(w), c_int), st, 0)
        alive(w) = .false.
      end if
    end do
  end subroutine reap_all

  ! Parent: wait for layer's file, make it KFILE. ok=1 if attached.
  subroutine lp_attach_m(kfile, layer, ok)
    integer, intent(in) :: kfile, layer
    integer, intent(out) :: ok
    character(len=64) :: fn
    logical :: ex
    integer :: w, st, ios
    integer(c_int) :: r, dummy
    ok = 0
    if (nw < 1 .or. iamworker /= 0) return
    w = mod(layer - 1, nw) + 1
    fn = lname(layer, .false.)
    do
      inquire (file=trim(fn), exist=ex)
      if (ex) exit
      if (.not. alive(w)) return              ! worker gone and no file
      r = c_waitpid(int(pids(w), c_int), st, 1)   ! WNOHANG
      if (r == int(pids(w), c_int)) then
        alive(w) = .false.
        inquire (file=trim(fn), exist=ex)
        if (.not. ex) return
        exit
      end if
      dummy = c_usleep(300)
    end do
    ! drop the previously attached layer file, attach this one as KFILE
    close (kfile, status='delete', iostat=ios)
    open (unit=kfile, file=trim(fn), status='old', form='unformatted', iostat=ios)
    if (ios /= 0) return
    attached = fn
    ok = 1
  end subroutine lp_attach_m

  ! Parent, after the last layer: reap workers, restore KFILE = TAPE10.
  subroutine lp_finish_m(kfile)
    integer, intent(in) :: kfile
    integer :: ios
    if (nw < 1 .or. iamworker /= 0) return
    close (kfile, status='delete', iostat=ios)
    call reap_all()
    open (unit=kfile, file='TAPE10', status='unknown', form='unformatted', iostat=ios)
    nw = 0
    attached = ' '
  end subroutine lp_finish_m

  ! ---------------------------------------------------------------- child
  subroutine lp_child_prep_m(ipr, linfil, lnfil4)
    integer, intent(in) :: ipr, linfil, lnfil4
    character(len=256) :: nm
    character(len=64) :: t9
    integer :: ios
    ! prints: /dev/null (the parent's TAPE6 keeps the serial-merge output)
    close (ipr, iostat=ios)
    open (unit=ipr, file='/dev/null', status='unknown', iostat=ios)
    ! private descriptor for the line file (unit 3)
    nm = ' '
    inquire (unit=linfil, name=nm)
    close (linfil, iostat=ios)
    open (unit=linfil, file=trim(nm), status='old', form='unformatted', iostat=ios)
    ! private shrunk-line scratch (TAPE9)
    write (t9, '(A,I0,A,I0)') '.fl_t9_', ppid, '_', iamworker
    close (lnfil4, iostat=ios)
    open (unit=lnfil4, file=trim(t9), status='replace', form='unformatted', iostat=ios)
  end subroutine lp_child_prep_m

  subroutine lp_child_open_m(kfile, layer)
    integer, intent(in) :: kfile, layer
    integer :: ios
    close (kfile, iostat=ios)
    open (unit=kfile, file=trim(lname(layer, .true.)), status='replace', &
          form='unformatted', iostat=ios)
  end subroutine lp_child_open_m

  subroutine lp_child_done_m(kfile, layer)
    integer, intent(in) :: kfile, layer
    integer :: ios
    close (kfile, iostat=ios)
    call rename(trim(lname(layer, .true.)), trim(lname(layer, .false.)), ios)
  end subroutine lp_child_done_m

  subroutine lp_child_exit_m(lnfil4)
    integer, intent(in) :: lnfil4
    character(len=64) :: t9
    integer :: ios
    write (t9, '(A,I0,A,I0)') '.fl_t9_', ppid, '_', iamworker
    close (lnfil4, status='delete', iostat=ios)
    call c_exit(0_c_int)
  end subroutine lp_child_exit_m
end module layerpar

! ---- external wrappers (implicit-interface callers in the legacy code) ----
subroutine lp_init(nlayer, ipr, kfile, mfile, lfile, lnfil4, linfil, iworker)
  use layerpar
  integer :: nlayer, ipr, kfile, mfile, lfile, lnfil4, linfil, iworker
  call lp_init_m(nlayer, ipr, kfile, mfile, lfile, lnfil4, linfil, iworker)
end subroutine lp_init

subroutine lp_attach(kfile, layer, ok)
  use layerpar
  integer :: kfile, layer, ok
  call lp_attach_m(kfile, layer, ok)
end subroutine lp_attach

subroutine lp_finish(kfile)
  use layerpar
  integer :: kfile
  call lp_finish_m(kfile)
end subroutine lp_finish

integer function lp_nw()
  use layerpar
  lp_nw = lp_nw_m()
end function lp_nw

subroutine lp_child_prep(ipr, linfil, lnfil4)
  use layerpar
  integer :: ipr, linfil, lnfil4
  call lp_child_prep_m(ipr, linfil, lnfil4)
end subroutine lp_child_prep

subroutine lp_child_open(kfile, layer)
  use layerpar
  integer :: kfile, layer
  call lp_child_open_m(kfile, layer)
end subroutine lp_child_open

subroutine lp_child_done(kfile, layer)
  use layerpar
  integer :: kfile, layer
  call lp_child_done_m(kfile, layer)
end subroutine lp_child_done

subroutine lp_child_exit(lnfil4)
  use layerpar
  integer :: lnfil4
  call lp_child_exit_m(lnfil4)
end subroutine lp_child_exit
