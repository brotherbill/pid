**c13_p43_2_nan**

Not a Number

- Once you get to nan or -nan, future computations leave you with nan or -nan.
- It is the black hole of arithmetic.
- Any expression with nan results in nan.
- isnan(expression) returns true if nan or -nan, false otherwise.
- Weirdness of nan
  - 0.0 / 0.0 = -nan
  - 0.0 \* double.infinity = -nan
  - double.infinity / double.infinity = -nan
  - double.infinity – double.infinity = -nan
- FWIW, unless you work with particle physics, you are unlikely to work with nan in your code.
- 