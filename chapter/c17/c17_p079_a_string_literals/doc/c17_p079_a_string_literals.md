**c17_p79_6_string_literals**

- A string uses ASCII characters properly
  - Unicode characters become multiple ASCII characters
  - Use when having mostly ASCII characters or no string manipulation.
- A wstring uses ASCII and Unicode 16 bit characters properly
  - 32 bit Unicode characters become multiple wstring characters
  - Use when using ASCII or Unicode 16 bit characters only
  - String manipulation is challenging if has any Unicode-32 characters.
- A dstring uses ASCII, Unicode 16 bit and 32 bit characters properly
  - When playing with any Unicode-32 characters, this is your safest approach.

```
import std.stdio : writeln;
void main()
{
    String  s = "résumé"c; // same as "résumé"
    wstring w = "résumé"w;
    dstring d = "résumé"d;
    writeln(" string s.length: ", s.length);
    writeln("wstring w.length: ", w.length);
    writeln("dstring d.length: ", d.length);
}
```