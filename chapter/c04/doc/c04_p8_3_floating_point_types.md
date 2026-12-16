c04_p8_3_floating_point_types

- D has floating point types
  - float 32 bits
  - double 64 bits
    - This is a poorly named type. Blame FORTRAN when bigger computers could finally do 64 bit floating point arithmetic. "float" was already used for 32 bit floating point arithmetic. Since this was twice the size, they chose "double". A better alternative could have been "float64".
  - real at least 64 bits, typically 80 bits
- Unlike integers
  - there is no wraparound, like an odometer
  - nan (Not a number) acts like a black hole  
    nan + 3 is equal to nan
  - infinity + 3 is equal to infinity
  - generally, you don't deal with these anomalies