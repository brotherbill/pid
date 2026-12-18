**c17_p80_8_comparing_strings**

- Like most languages, D compares strings and characters according to the Unicode code points, a natural number starting at 0.
  - Therefore 'Z' < 'a' as in the ASCII table.
- If you need: e < é and é < f, you will need to use some library functions that give the comparison that is dictionary oriented.