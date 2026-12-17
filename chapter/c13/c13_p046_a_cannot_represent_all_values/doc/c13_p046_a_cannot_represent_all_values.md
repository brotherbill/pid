**c13_p46_8_cannot_represent_all_values**

- Integer comparisons are exact.
  - 7 / 2 is exactly 3
- Floating point numbers are approximations, so don't use equality to compare them.
  - Adding 0.001 a thousand times does not exactly equal 1.0
  - Comparing floating point numbers with equality will not work well for your programs.