! FasterLBLRTM: fast, byte-identical replacement for the PL=1 ASCII plot-data
! writer in pltlbl.f90 (FSCLIN):   FORMAT (3X,F15.8,4X,1P,G19.8E3)
!
! libgfortran's formatted WRITE costs ~0.7 us per line. This module formats
! whole panels into one buffer using exact integer arithmetic (128-bit,
! round-half-even, same as glibc printf), so output is identical.
! Anything unusual (zero, negative, NaN/Inf, extreme exponents, rounding
! carries across a format boundary) falls back to the original WRITE.
module fastfmt
  use iso_c_binding
  implicit none
  private
  public :: fmt_plot_block, fast_line, fmt_plot_flush

  interface
    function c_fork() bind(C, name='fork') result(pid)
      import :: c_int
      integer(c_int) :: pid
    end function c_fork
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
    function c_open2(path, flags) bind(C, name='open') result(fd)
      import :: c_int, c_char
      character(kind=c_char), dimension(*), intent(in) :: path
      integer(c_int), value :: flags
      integer(c_int) :: fd
    end function c_open2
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
  end interface

  ! deferred panels of the plot file currently being written
  integer, save :: dunit = -1
  integer, save :: npan = 0
  integer(8), save :: nlines = 0
  real(8), allocatable, save :: pv1(:)
  real(4), allocatable, save :: pdv(:)
  integer, allocatable, save :: pnlo(:), pn(:)
  integer(8), allocatable, save :: pcum(:), pyoff(:)
  real(4), allocatable, save :: ystore(:)
  integer(8), save :: ny = 0
  integer, save :: nwplot = -1
  integer(8), save :: tp0 = 0

  integer, parameter :: i8 = selected_int_kind(18)
  integer, parameter :: i16 = 16
  integer(i16), save :: pw(0:30)
  logical, save :: inited = .false.
  integer, parameter :: LINELEN = 41   ! 3 + 15 + 4 + 19
  integer, parameter :: MAXLINES = 4096
  character(len=(LINELEN+1)*MAXLINES), save :: buf

contains

  subroutine init_tables()
    integer :: i
    pw(0) = 1_i16
    do i = 1, 30
      pw(i) = pw(i-1) * 10_i16
    end do
    inited = .true.
  end subroutine init_tables

  ! round_half_even(m * 2^e * 10^p), p >= 0, p <= 28, result fits default int
  pure function scale_round(m, e, p) result(q)
    integer(i8), intent(in) :: m
    integer, intent(in) :: e, p
    integer(i16) :: q
    integer(i16) :: num, r, half
    integer :: s
    num = int(m, i16) * pw(p)
    if (e >= 0) then
      q = ishft(num, e)
    else
      s = -e
      q = ishft(num, -s)
      r = num - ishft(q, s)
      half = ishft(1_i16, s - 1)
      if (r > half) then
        q = q + 1_i16
      else if (r == half) then
        if (iand(q, 1_i16) == 1_i16) q = q + 1_i16
      end if
    end if
  end function scale_round

  ! write n digits of v (zero padded) into s(pos:pos+n-1)
  pure subroutine put_digits(s, pos, v, n)
    character(len=*), intent(inout) :: s
    integer, intent(in) :: pos, n
    integer(i8), intent(in) :: v
    integer(i8) :: t
    integer :: k
    t = v
    do k = n, 1, -1
      s(pos+k-1:pos+k-1) = achar(48 + int(mod(t, 10_i8)))
      t = t / 10_i8
    end do
  end subroutine put_digits

  ! Format one plot line. ok=.false. if the fast path does not apply.
  subroutine fast_line(vout, y, line, ok)
    real(8), intent(in) :: vout
    real(4), intent(in) :: y
    character(len=LINELEN), intent(out) :: line
    logical, intent(out) :: ok
    integer(i8) :: vb, ym, q8, ip, fp, n9, n8
    integer :: ve, ye, k, E, nd, p, pos, ndig, ipn
    integer(4) :: yb
    integer(i16) :: qq
    real(8) :: yd

    ok = .false.
    if (.not. inited) call init_tables()

    ! ---------- F15.8 for the wavenumber (1 <= v < 1e6) ----------
    if (.not. (vout >= 1.0d0 .and. vout < 1.0d6)) return
    vb = transfer(vout, 0_i8)
    ve = int(ibits(vb, 52, 11)) - 1075
    ym = ibits(vb, 0, 52) + ishft(1_i8, 52)
    qq = scale_round(ym, ve, 8)
    q8 = int(qq, i8)
    ip = q8 / 100000000_i8
    fp = mod(q8, 100000000_i8)
    if (ip >= 1000000_i8) return
    if (ip >= 100000_i8) then
      ipn = 6
    else if (ip >= 10000_i8) then
      ipn = 5
    else if (ip >= 1000_i8) then
      ipn = 4
    else if (ip >= 100_i8) then
      ipn = 3
    else if (ip >= 10_i8) then
      ipn = 2
    else
      ipn = 1
    end if

    ! ---------- G19.8E3 for y (1e-20 <= y < 1e9, positive, normal) ----------
    yd = real(y, 8)
    yb = transfer(y, 0_4)
    if (yb == 0_4) then
      ! +0.0 prints as F14.7 "0.0000000" (+5 trailing blanks)
      line = ' '
      pos = 4 + 15 - (ipn + 9)
      call put_digits(line, pos, ip, ipn)
      line(pos+ipn:pos+ipn) = '.'
      call put_digits(line, pos+ipn+1, fp, 8)
      line(28:36) = '0.0000000'
      ok = .true.
      return
    end if
    if (.not. (yd >= 1.0d-20 .and. yd < 1.0d9)) return
    ye = int(ibits(yb, 23, 8))
    if (ye == 0 .or. ye == 255) return
    ym = int(ibits(yb, 0, 23), i8) + 8388608_i8
    ye = ye - 150

    E = floor(log10(yd))
    do k = 1, 3
      qq = scale_round(ym, ye, 8 - E)
      n9 = int(qq, i8)
      if (n9 >= 1000000000_i8) then
        E = E + 1
      else if (n9 < 100000000_i8) then
        E = E - 1
      else
        exit
      end if
      if (k == 3) return
    end do
    if (8 - E < 0 .or. 8 - E > 28) return

    line = ' '
    pos = 4
    ! F15.8: right aligned in cols 4..18
    pos = 4 + 15 - (ipn + 9)
    call put_digits(line, pos, ip, ipn)
    line(pos+ipn:pos+ipn) = '.'
    call put_digits(line, pos+ipn+1, fp, 8)

    ! cols 19..22 blanks, G field cols 23..41
    if (E >= -1 .and. E <= 6) then
      ! F14.(7-E) followed by 5 blanks. Need 8-sig-digit rounding.
      nd = 7 - E
      qq = scale_round(ym, ye, nd)
      n8 = int(qq, i8)
      if (n8 >= 100000000_i8) return          ! carry -> let libgfortran decide
      ndig = E + 1                            ! digits before the point (0 for E=-1)
      ! total printed chars = (ndig or 1) + 1 + nd ; right aligned in 14
      if (E >= 0) then
        k = ndig + 1 + nd
        pos = 23 + 14 - k
        ip = n8 / pw_i8(nd)
        fp = mod(n8, pw_i8(nd))
        call put_digits(line, pos, ip, ndig)
        line(pos+ndig:pos+ndig) = '.'
        call put_digits(line, pos+ndig+1, fp, nd)
      else
        k = 1 + 1 + nd                        ! "0." + nd digits
        pos = 23 + 14 - k
        line(pos:pos) = '0'
        line(pos+1:pos+1) = '.'
        call put_digits(line, pos+2, n8, nd)
      end if
    else
      ! 1P E19.8E3  ->  d.dddddddd E sign ddd
      if (E == -2 .and. n9 >= 999999995_i8) return   ! 8-digit rounding may carry into F range
      if (E == 7) return
      pos = 23 + 19 - 15
      call put_digits(line, pos, n9 / 100000000_i8, 1)
      line(pos+1:pos+1) = '.'
      call put_digits(line, pos+2, mod(n9, 100000000_i8), 8)
      line(pos+10:pos+10) = 'E'
      if (E < 0) then
        line(pos+11:pos+11) = '-'
      else
        line(pos+11:pos+11) = '+'
      end if
      call put_digits(line, pos+12, int(abs(E), i8), 3)
    end if
    ok = .true.
  end subroutine fast_line

  pure function pw_i8(n) result(r)
    integer, intent(in) :: n
    integer(i8) :: r
    r = int(pw(n), i8)
  end function pw_i8

  integer function plot_workers()
    integer(c_int64_t) :: mask(16)
    integer(c_int) :: r
    integer :: i, n, el, ios
    character(len=16) :: envv
    if (nwplot >= 0) then
      plot_workers = nwplot
      return
    end if
    mask = 0
    r = c_sched_getaffinity(0_c_int, 128_c_size_t, mask)
    n = 0
    if (r == 0) then
      do i = 1, 16
        n = n + popcnt(mask(i))
      end do
    end if
    n = min(8, max(1, n))
    call get_environment_variable('FASTER_LBLRTM_PLOT_THREADS', envv, el)
    if (el > 0 .and. envv(1:min(el,4)) /= 'auto') then
      read (envv(1:el), *, iostat=ios) i
      if (ios == 0) n = max(1, i)
    end if
    nwplot = n
    plot_workers = n
  end function plot_workers

  ! format global lines [a,b) of the deferred panels into out(...) (42 bytes per line)
  subroutine format_range(a, b, out)
    integer(8), intent(in) :: a, b
    character(len=1), intent(inout) :: out(*)
    integer(8) :: g
    integer :: k, lo, hi, mid, ii
    character(len=LINELEN) :: line
    logical :: ok
    real(8) :: vout
    real(4) :: y
    integer(8) :: o, idx
    ! panel containing global line a: pcum(k) <= a < pcum(k+1)
    lo = 1; hi = npan
    do while (lo < hi)
      mid = (lo + hi + 1) / 2
      if (pcum(mid) <= a) then
        lo = mid
      else
        hi = mid - 1
      end if
    end do
    k = lo
    do g = a, b - 1
      do while (g >= pcum(k + 1))
        k = k + 1
      end do
      ii = pnlo(k) + int(g - pcum(k))
      vout = pv1(k) + real(real(ii - pnlo(k)) * pdv(k), 8)
      y = ystore(pyoff(k) + (ii - pnlo(k)) + 1)
      call fast_line(vout, y, line, ok)
      if (.not. ok) write (line, 900) vout, y
      o = g * 42_8
      do idx = 1, LINELEN
        out(o + idx) = line(idx:idx)
      end do
      out(o + 42) = achar(10)
    end do
900 format (3X,F15.8,4X,1p,G19.8E3)
  end subroutine format_range

  ! write all deferred panels of unit iu (call before CLOSE)
  subroutine pstamp(msg)
    character(len=*), intent(in) :: msg
    integer(8) :: t, r
    character(len=8) :: ev
    integer :: el
    call get_environment_variable('FASTER_LBLRTM_VERBOSE', ev, el)
    if (el <= 0) return
    call system_clock(t, r)
    if (tp0 == 0) tp0 = t
    write (0, '(A,F8.3,A)') '[plot] t=', real(t - tp0) / real(r), 's '//msg
  end subroutine pstamp

  subroutine fmt_plot_flush(iu)
    integer, intent(in) :: iu
    type(c_ptr) :: addr
    character(len=1), pointer :: out(:)
    character(len=1) :: lastc
    integer(8) :: total, bytes, a, b, ofs, blk
    integer :: nw, w, st
    integer(c_int) :: pid, r
    integer(c_int), allocatable :: pids(:)
    logical :: failed
    integer :: k
    real(4), allocatable :: yy2(:)
    character(len=42*1024), pointer :: blocks(:)

    if (npan == 0 .or. iu /= dunit) return
    call pstamp('flush start')
    total = nlines
    nw = plot_workers()
    failed = .false.
    if (nw > 1 .and. total >= 200000_8) then
      bytes = total * 42_8
      addr = c_mmap(c_null_ptr, int(bytes, c_size_t), 3_c_int, int(z'21', c_int), -1_c_int, 0_c_long)  ! RW, SHARED|ANONYMOUS
      if (transfer(addr, 0_c_intptr_t) == -1_c_intptr_t .or. .not. c_associated(addr)) then
        failed = .true.
      else
        call c_f_pointer(addr, out, [bytes])
        allocate (pids(nw))
        pids = -1
        do w = 1, nw
          pid = c_fork()
          if (pid == 0) then
            r = c_prctl(1_c_int, 9_c_long)
            a = total * (w - 1) / nw
            b = total * w / nw
            call format_range(a, b, out)
            call c_exit(0_c_int)
          else if (pid > 0) then
            pids(w) = pid
          else
            failed = .true.
          end if
        end do
        do w = 1, nw
          if (pids(w) > 0) then
            r = c_waitpid(pids(w), st, 0)
            if (r /= pids(w) .or. st /= 0) failed = .true.
          end if
        end do
        deallocate (pids)
        call pstamp('formatted by workers')
        if (.not. failed) then
          call append_raw(iu, addr, bytes, failed)
        end if
        r = c_munmap(addr, int(bytes, c_size_t))
      end if
    else
      failed = .true.
    end if
    if (failed) then
      ! serial fallback: exactly the immediate-mode path
      do k = 1, npan
        ! write_panel indexes yy by the absolute point number ii = nlo..npts
        allocate (yy2(pn(k)))
        yy2(pnlo(k):pn(k)) = ystore(pyoff(k) + 1: pyoff(k) + (pn(k) - pnlo(k) + 1))
        call write_panel(iu, pv1(k), pdv(k), pnlo(k), pn(k), yy2)
        deallocate (yy2)
      end do
    end if
    call pstamp('written')
    npan = 0; nlines = 0; ny = 0; dunit = -1
  end subroutine fmt_plot_flush

  ! Flush and close the (formatted) unit, then append the finished text with
  ! write(2): the file already holds the header lines; the text ends in the LF
  ! that the final advancing WRITE would have added.
  subroutine append_raw(iu, addr, bytes, failed)
    integer, intent(in) :: iu
    type(c_ptr), intent(in) :: addr
    integer(8), intent(in) :: bytes
    logical, intent(inout) :: failed
    character(len=256) :: fn
    integer(c_int) :: fd, r
    integer(c_long) :: w
    integer(8) :: done
    character(len=1), pointer :: out(:)
    integer :: ios
    fn = ' '
    inquire (unit=iu, name=fn)
    if (len_trim(fn) == 0) then
      failed = .true.
      return
    end if
    flush (iu)
    close (iu, iostat=ios)
    fd = c_open2(trim(fn)//c_null_char, int(z'401', c_int))       ! O_WRONLY|O_APPEND
    if (fd < 0) then
      ! cannot append: reopen the unit and fall back to Fortran writes of the text
      open (unit=iu, file=trim(fn), status='old', position='append', iostat=ios)
      call c_f_pointer(addr, out, [bytes])
      call write_tail(iu, out, 0_8, bytes)
      return
    end if
    done = 0
    do while (done < bytes)
      w = c_write(fd, transfer(transfer(addr, 0_c_intptr_t) + done, addr), int(bytes - done, c_size_t))
      if (w <= 0) exit
      done = done + w
    end do
    r = c_close(fd)
    if (done < bytes) failed = .true.
  end subroutine append_raw

  subroutine write_tail(iu, out, ofs, bytes)
    integer, intent(in) :: iu
    character(len=1), intent(in) :: out(*)
    integer(8), intent(in) :: ofs, bytes
    character(len=:), allocatable :: tail
    integer(8) :: i, m
    m = bytes - ofs - 1                           ! drop the final LF
    allocate (character(len=m) :: tail)
    do i = 1, m
      tail(i:i) = out(ofs + i)
    end do
    write (iu, '(A)') tail
  end subroutine write_tail

  ! Drop-in for:  DO II=NLO,NPTS ; VOUT=V1P+REAL(II-NLO)*DVP ; WRITE(IU,900) VOUT,YY(II)
  subroutine write_panel(iu, v1p, dvp, nlo, npts, yy)
    integer, intent(in) :: iu, nlo, npts
    real(8), intent(in) :: v1p
    real(4), intent(in) :: dvp
    real(4), intent(in) :: yy(*)
    character(len=LINELEN) :: line
    logical :: ok
    integer :: ii, n, pos, i0, i1
    real(8) :: vout

    if (npts < nlo) return
    i0 = nlo
    do while (i0 <= npts)
      i1 = min(npts, i0 + MAXLINES - 1)
      pos = 0
      do ii = i0, i1
        vout = v1p + real(real(ii - nlo) * dvp, 8)   ! product is single precision, as in the original
        call fast_line(vout, yy(ii), line, ok)
        if (.not. ok) write (line, 900) vout, yy(ii)
        buf(pos+1:pos+LINELEN) = line
        pos = pos + LINELEN
        if (ii < npts) then
          pos = pos + 1
          buf(pos:pos) = achar(10)
        end if
      end do
      n = pos
      if (i1 < npts) then
        ! more blocks follow: keep the trailing newline handling uniform
        write (iu, '(A)', advance='no') buf(1:n)
      else
        write (iu, '(A)') buf(1:n)
      end if
      i0 = i1 + 1
    end do
900 format (3X,F15.8,4X,1p,G19.8E3)
  end subroutine write_panel

  ! Drop-in for the per-line WRITE loop in FSCLIN. Panels are collected and
  ! formatted/written by fmt_plot_flush (in parallel) when the file closes.
  subroutine fmt_plot_block(iu, v1p, dvp, nlo, npts, yy)
    integer, intent(in) :: iu, nlo, npts
    real(8), intent(in) :: v1p
    real(4), intent(in) :: dvp
    real(4), intent(in) :: yy(*)
    integer :: cnt, cap
    integer(8) :: capy
    real(8), allocatable :: t8(:)
    real(4), allocatable :: t4(:)
    integer, allocatable :: ti(:)
    integer(8), allocatable :: tl(:)

    if (npts < nlo) return
    if (plot_workers() <= 1) then
      call write_panel(iu, v1p, dvp, nlo, npts, yy)
      return
    end if
    if (npan > 0 .and. dunit /= iu) call fmt_plot_flush(dunit)
    cnt = npts - nlo + 1
    if (.not. allocated(pv1)) then
      cap = 4096
      allocate (pv1(cap), pdv(cap), pnlo(cap), pn(cap), pcum(cap + 1), pyoff(cap))
      allocate (ystore(4_8 * 1024_8 * 1024_8))
      pcum(1) = 0
    end if
    if (npan + 1 > size(pv1)) then
      cap = 2 * size(pv1)
      allocate (t8(cap)); t8(1:npan) = pv1(1:npan); call move_alloc(t8, pv1)
      allocate (t4(cap)); t4(1:npan) = pdv(1:npan); call move_alloc(t4, pdv)
      allocate (ti(cap)); ti(1:npan) = pnlo(1:npan); call move_alloc(ti, pnlo)
      allocate (ti(cap)); ti(1:npan) = pn(1:npan); call move_alloc(ti, pn)
      allocate (tl(cap + 1)); tl(1:npan + 1) = pcum(1:npan + 1); call move_alloc(tl, pcum)
      allocate (tl(cap)); tl(1:npan) = pyoff(1:npan); call move_alloc(tl, pyoff)
    end if
    if (ny + cnt > size(ystore, kind=8)) then
      capy = max(2_8 * size(ystore, kind=8), ny + cnt)
      allocate (t4(capy)); t4(1:ny) = ystore(1:ny); call move_alloc(t4, ystore)
    end if
    if (npan == 0) then
      dunit = iu
      pcum(1) = 0
    end if
    npan = npan + 1
    pv1(npan) = v1p; pdv(npan) = dvp; pnlo(npan) = nlo; pn(npan) = npts
    pyoff(npan) = ny
    ystore(ny + 1: ny + cnt) = yy(nlo: npts)
    ny = ny + cnt
    pcum(npan + 1) = pcum(npan) + cnt
    nlines = pcum(npan + 1)
  end subroutine fmt_plot_block

end module fastfmt

subroutine fmt_plot_flush_ext(iu)
  use fastfmt
  integer :: iu
  call fmt_plot_flush(iu)
end subroutine fmt_plot_flush_ext
