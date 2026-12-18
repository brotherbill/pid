**c17_p77_4_string_wstring_dstring_are_immutable**

- A string has type const (char)\[ \]
- Characters in a string may not be changed/mutated
- A string may be shortened or lengthened
- A string may have characters appended to it
  - For this reason, there is no need for a C# StringBuilder class
- .dup makes a mutable duplicate
- .idup makes an immutable duplicate, which is preferred for strings