! FasterLBLRTM: fast, byte-identical replacement for the PL=1 ASCII plot-data
! writer in pltlbl.f90 (FSCLIN):   FORMAT (3X,F15.8,4X,1P,G19.8E3)
!
! libgfortran's formatted WRITE costs ~0.7 us per line. This module formats
! whole panels into one buffer using exact integer arithmetic (128-bit,
! round-half-even, same as glibc printf), so output is identical.
! Anything unusual (zero, negative, NaN/Inf, extreme exponents, rounding
! carries across a format boundary) falls back to the original WRITE.
module fastfmt
  implicit none
  private
  public :: fmt_plot_block, fast_line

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
    if (.not. (yd >= 1.0d-20 .and. yd < 1.0d9)) return
    yb = transfer(y, 0_4)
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

  ! Drop-in for:  DO II=NLO,NPTS ; VOUT=V1P+REAL(II-NLO)*DVP ; WRITE(IU,900) VOUT,YY(II)
  subroutine fmt_plot_block(iu, v1p, dvp, nlo, npts, yy)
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
  end subroutine fmt_plot_block

end module fastfmt
