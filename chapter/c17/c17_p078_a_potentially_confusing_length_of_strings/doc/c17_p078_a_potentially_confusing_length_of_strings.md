**c17_p78_5_potentially_confusing_length_of_strings**

- char\[\] are for Unicode-8 strings.  
  wchar\[\] are for Unicode-16 strings.
- dchar\[\] are Unicode-32 strings.
  - Using them for Unicode strings is 'Mother Dee approved'.
- This example is how NOT to do it.

```
import std.stdio;
void main()
{
    writeln("résumé.length is ", "résumé".length);
    char[] s = "résumé".dup;
    writeln("Before: ", s);
    s[1] = 'e';
    s[5] = 'e';
    writeln("After : ", s);
}
```