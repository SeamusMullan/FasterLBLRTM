! Fuzz accsum::acc_fill for bit-exact equality with the serial float32 loop.
program fuzz_acc
  use accsum
  implicit none
  integer, parameter :: NMAX = 2502
  real(4) :: out(NMAX), ref(NMAX), x0, d, sub, s, u
  integer :: n, i, it, mode, nbad, nrun
  real(8) :: ud
  nbad = 0; nrun = 0
  do it = 1, 3000000
    call random_number(ud); u = real(ud, 4)
    mode = mod(it, 8)
    select case (mode)
    case (0); d = 2.4972e-4 * (0.5 + u)                 ! realistic DVR4
    case (1); d = 10.0**(-5.0 + 4.0*u)
    case (2); d = real(1 + int(u*4095.0), 4) * 2.0**(-20)   ! few mantissa bits -> ties likely
    case (3); d = real(1 + int(u*1023.0), 4) * 2.0**(-14)
    case (4); d = 1.0 + u
    case (5); d = real(1 + int(u*63.0), 4) * 2.0**(-12)
    case default; d = 1.0e-4 * (1.0 + 9.0*u)
    end select
    call random_number(ud); u = real(ud, 4)
    select case (mod(it/8, 5))
    case (0); x0 = 0.0
    case (1); x0 = u * 0.5
    case (2); x0 = u * 30.0
    case (3); x0 = real(int(u*2500.0), 4) * 2.4972e-4
    case default; x0 = real(int(u*2500.0), 4) * d
    end select
    call random_number(ud)
    n = 1 + int(ud * NMAX)
    sub = real(ud, 4) * 20.0
    s = x0
    do i = 1, n
      ref(i) = s - sub
      s = s + d
    end do
    call acc_fill(x0, d, n, sub, out)
    nrun = nrun + 1
    do i = 1, n
      if (transfer(out(i), 0) /= transfer(ref(i), 0)) then
        nbad = nbad + 1
        if (nbad <= 10) print '(A,I0,A,ES14.7,A,ES14.7,A,I0,A,ES14.7,A,ES14.7)', 'MISMATCH it=', it, ' x0=', x0, ' d=', d, ' i=', i, ' got=', out(i), ' ref=', ref(i)
        exit
      end if
    end do
  end do
  print '(A,I0,A,I0)', 'cases=', nrun, ' mismatching cases=', nbad
end program fuzz_acc
