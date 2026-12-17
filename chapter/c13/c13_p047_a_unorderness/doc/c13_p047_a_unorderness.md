**c13_p47_9_unorderness**

- Do not use == to check if a variable is nan (Not a number)
  - The answer is always false.
  - One cannot assume that two variables that are not numbers have the same value.
- Use std.math : isNaN to do this.