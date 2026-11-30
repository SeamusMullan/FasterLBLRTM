! Fuzz fastfmt::fast_line against libgfortran's  (3X,F15.8,4X,1P,G19.8E3)
program fuzz
  use fastfmt
  implicit none
  integer(8) :: n, nbad, nfast, ntot
  character(len=41) :: a, b
  logical :: ok
  real(8) :: v, u
  real(4) :: y
  integer :: mode, i
  integer(4) :: bits
  real(4) :: special(24)
  nbad = 0; nfast = 0; ntot = 0
  special = [0.1, 0.5, 1.0, 9.99999995, 9.9999999, 0.099999999, 0.0999999996, 99999999.0, 1.0e7, 9999999.5, &
             1.0e-5, 1.0e-19, 7.72375370e-6, 0.99999999, 0.999999995, 123456.789, 5.0e-1, 2.5, 1.0e8, 99999999.5, &
             3.4e8, 1.17549435e-38, 1.0e-20, 8388608.5]
  call random_seed()
  do n = 1, 30000000_8
    mode = int(mod(n, 6_8))
    call random_number(u)
    select case (mode)
    case (0); y = real(10.0d0**(-22.0d0 + 32.0d0*u), 4)          ! log-uniform
    case (1); y = real(u, 4)                                     ! (0,1)
    case (2); y = real(u*10.0d0, 4)
    case (3)
      bits = int(ishft(int(u*2.0d0**31, 8), 0), 4)               ! random bit patterns
      y = transfer(bits, y)
    case (4); i = 1 + int(mod(n/6_8, 24_8)); y = special(i)
      if (mod(n,5_8) == 0) y = 0.0
      if (u > 0.5d0) y = nearest(y, 1.0) 
      if (u > 0.75d0) y = nearest(y, -1.0)
    case default; y = real(10.0d0**(-1.5d0 + 2.0d0*u), 4)         ! around the 0.1..10 F zone
    end select
    call random_number(u)
    v = 900.0d0 + u*1500.0d0
    if (mod(n,7_8) == 0) v = 1.0d0 + u*999999.0d0
    if (mod(n,11_8) == 0) v = 1000.0d0 + real(mod(n,2450_8))*0.00024972d0
    ntot = ntot + 1
    call fast_line(v, y, a, ok)
    if (ok) then
      nfast = nfast + 1
      write (b, 900) v, y
      if (a /= b) then
        nbad = nbad + 1
        if (nbad <= 15) print '(A,ES16.9,A,ES16.9,/,A,A,A,/,A,A,A)', 'MISMATCH v=', v, ' y=', y, '  fast=[', a, ']', '  gfor=[', b, ']'
      end if
    end if
  end do
  print '(A,I0,A,I0,A,I0)', 'total=', ntot, ' fastpath=', nfast, ' mismatches=', nbad
900 format (3X,F15.8,4X,1p,G19.8E3)
end program fuzz
