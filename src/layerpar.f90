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
!   FASTER_LBLRTM_LAYER_THREADS = N | auto | 1
!       unset or 'auto': min(8, CPUs this process may use); 1 disables.
!
! Anything unexpected (fork failure, dead worker) falls back to computing the
! layer serially in the parent.
module layerpar
  use iso_c_binding
  use ramfile, only: rf_active_m, rf_attach_m, rf_detach_m, rf_reset_m, rf_dump_m
  implicit none
  private
  public :: lp_init_m, lp_attach_m, lp_finish_m, lp_nw_m
  public :: lp_claim_m, lp_mark_m, lp_t0_m, lp_log_m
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
    function c_mkdir(path, mode) bind(C, name='mkdir') result(r)
      import :: c_int, c_char
      character(kind=c_char), dimension(*), intent(in) :: path
      integer(c_int), value :: mode
      integer(c_int) :: r
    end function c_mkdir
    function c_unlink(path) bind(C, name='unlink') result(r)
      import :: c_int, c_char
      character(kind=c_char), dimension(*), intent(in) :: path
      integer(c_int) :: r
    end function c_unlink
    function c_rmdir(path) bind(C, name='rmdir') result(r)
      import :: c_int, c_char
      character(kind=c_char), dimension(*), intent(in) :: path
      integer(c_int) :: r
    end function c_rmdir
    function c_prctl(option, arg2) bind(C, name='prctl') result(r)
      import :: c_int, c_long
      integer(c_int), value :: option
      integer(c_long), value :: arg2
      integer(c_int) :: r
    end function c_prctl
    function c_sched_getaffinity(pid, size, mask) bind(C, name='sched_getaffinity') result(r)
      import :: c_int, c_size_t, c_int64_t
      integer(c_int), value :: pid
      integer(c_size_t), value :: size
      integer(c_int64_t), dimension(*) :: mask
      integer(c_int) :: r
    end function c_sched_getaffinity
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
  integer, save :: lastclaim = 0
  integer(8), save :: tmark = 0
  real(8), save :: tacc(0:9) = 0.0d0
  integer(8), save :: t0 = 0, trate = 1
  logical, save :: verbose = .false.

contains

  subroutine tlog(msg)
    character(len=*), intent(in) :: msg
    integer(8) :: t
    real :: cpu
    if (.not. verbose) return
    call system_clock(t, trate)
    call cpu_time(cpu)
    write (0, '(A,F8.3,A,F7.3,A)') '[layerpar] t=', real(t - t0) / real(trate), 's cpu(self)=', cpu, 's  '//msg
  end subroutine tlog

  subroutine lp_mark_m(id)
    integer, intent(in) :: id
    integer(8) :: t, r
    if (.not. verbose) return
    call system_clock(t, r)
    if (tmark /= 0 .and. id > 0) tacc(id) = tacc(id) + real(t - tmark, 8) / real(r, 8)
    tmark = t
    if (id == 9) then
      write (0, '(A,5F8.3)') '[layerpar] parent phases (s): oppath/attach/xmerge/other =', tacc(1), tacc(2), tacc(3), tacc(4)
    end if
  end subroutine lp_mark_m

  integer function allowed_cpus()
    integer(c_int64_t) :: mask(16)
    integer(c_int) :: r
    integer :: i
    mask = 0
    r = c_sched_getaffinity(0_c_int, 128_c_size_t, mask)
    allowed_cpus = 0
    if (r /= 0) then
      allowed_cpus = 1
      return
    end if
    do i = 1, 16
      allowed_cpus = allowed_cpus + popcnt(mask(i))
    end do
    if (allowed_cpus < 1) allowed_cpus = 1
  end function allowed_cpus

  subroutine lp_t0_m()
    character(len=16) :: envv
    integer :: el
    call get_environment_variable('FASTER_LBLRTM_VERBOSE', envv, el)
    verbose = (el > 0)
    call system_clock(t0, trate)
  end subroutine lp_t0_m

  subroutine lp_log_m(msg)
    character(len=*), intent(in) :: msg
    call tlog(msg)
  end subroutine lp_log_m

  function itoa(i) result(s)
    integer, intent(in) :: i
    character(len=12) :: s
    write (s, '(I0)') i
  end function itoa

  function lname(layer, tmp) result(s)
    integer, intent(in) :: layer
    logical, intent(in) :: tmp
    character(len=64) :: s
    write (s, '(A,I0,A,I4.4)') '.fl_od_', ppid, '_', layer
    if (tmp) s = trim(s)//'.tmp'
  end function lname

  function cname(layer) result(s)
    integer, intent(in) :: layer
    character(len=80) :: s
    write (s, '(A,I0,A,I4.4,A)') '.fl_claim_', ppid, '_', layer, char(0)
  end function cname

  ! worker: atomically claim the next unclaimed layer (0 = none left)
  integer function lp_claim_m()
    integer :: l
    integer(c_int) :: r
    lp_claim_m = 0
    do l = lastclaim + 1, nlay
      r = c_mkdir(cname(l), int(o'700', c_int))
      if (r == 0) then
        lastclaim = l
        lp_claim_m = l
        return
      end if
    end do
    lastclaim = nlay
  end function lp_claim_m

  subroutine rm_claims()
    integer :: l, w
    integer(c_int) :: r
    character(len=64) :: t9
    do l = 1, nlay
      r = c_rmdir(cname(l))
      ! scratch a killed worker could not remove
      r = c_unlink(trim(lname(l, .true.))//c_null_char)
      r = c_unlink(trim(lname(l, .false.))//c_null_char)
    end do
    do w = 1, MAXW
      write (t9, '(A,I0,A,I0)') '.fl_t9_', ppid, '_', w
      r = c_unlink(trim(t9)//c_null_char)
    end do
  end subroutine rm_claims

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
    call get_environment_variable('FASTER_LBLRTM_VERBOSE', envv, el)
    verbose = (el > 0)
    call get_environment_variable('FASTER_LBLRTM_LAYER_THREADS', envv, el)
    if (el <= 0 .or. envv(1:min(el,4)) == 'auto') then
      n = min(8, allowed_cpus())              ! default: auto
    else
      read (envv(1:el), *, iostat=ios) n
      if (ios /= 0) return
    end if
    if (n <= 1 .or. nlayer < 4) return
    n = min(n, nlayer, MAXW)
    ppid = int(c_getpid())
    nlay = nlayer
    if (t0 == 0) call system_clock(t0, trate)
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
        pid = c_prctl(1_c_int, 9_c_long)     ! PR_SET_PDEATHSIG, SIGKILL: die with the parent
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
      call rm_claims()
      nw = 0
      return
    end if
    iworker = 0
    call tlog('workers forked')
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
    logical :: anyalive
    ok = 0
    if (nw < 1 .or. iamworker /= 0) return
    fn = lname(layer, .false.)
    do
      inquire (file=trim(fn), exist=ex)
      if (ex) exit
      anyalive = .false.
      do w = 1, nw
        if (alive(w)) then
          r = c_waitpid(int(pids(w), c_int), st, 1)   ! WNOHANG
          if (r == int(pids(w), c_int)) then
            alive(w) = .false.
          else
            anyalive = .true.
          end if
        end if
      end do
      if (.not. anyalive) then
        inquire (file=trim(fn), exist=ex)
        if (.not. ex) return                      ! all workers gone: serial fallback
        exit
      end if
      dummy = c_usleep(200)
    end do
    if (rf_active_m(kfile)) then
      call rf_attach_m(kfile, trim(fn), ok)       ! mmap the worker's RAM image
      if (verbose .and. (layer == 1 .or. layer == nlay)) call tlog('attached layer')
      return
    end if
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
    call tlog('last layer merged; reaping')
    if (rf_active_m(kfile)) then
      call rf_detach_m(kfile)
    else
      close (kfile, status='delete', iostat=ios)
    end if
    call reap_all()
    call rm_claims()
    call tlog('workers reaped')
    if (.not. rf_active_m(kfile)) open (unit=kfile, file='TAPE10', status='unknown', form='unformatted', iostat=ios)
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
    if (rf_active_m(kfile)) then
      call rf_reset_m(kfile)
    else
      close (kfile, iostat=ios)
      open (unit=kfile, file=trim(lname(layer, .true.)), status='replace', &
            form='unformatted', iostat=ios)
    end if
    call tlog('worker start layer '//itoa(layer))
  end subroutine lp_child_open_m

  subroutine lp_child_done_m(kfile, layer)
    integer, intent(in) :: kfile, layer
    integer :: ios
    call tlog('worker opdpth finished '//itoa(layer))
    if (rf_active_m(kfile)) then
      call rf_dump_m(kfile, trim(lname(layer, .true.)))
    else
      close (kfile, iostat=ios)
    end if
    call rename(trim(lname(layer, .true.)), trim(lname(layer, .false.)), ios)
    call tlog('worker done  layer '//itoa(layer))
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

integer function lp_claim()
  use layerpar
  lp_claim = lp_claim_m()
end function lp_claim

subroutine lp_mark(id)
  use layerpar
  integer :: id
  call lp_mark_m(id)
end subroutine lp_mark

subroutine lp_t0()
  use layerpar
  call lp_t0_m()
end subroutine lp_t0

subroutine lp_log(msg)
  use layerpar
  character(len=*) :: msg
  call lp_log_m(msg)
end subroutine lp_log
