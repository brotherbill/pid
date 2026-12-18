**c17_p76_1c_greetings_name_strip**

- readln is an improvement, but not sufficient
  1. Control-C is no longer required
  2. Exclamation point is on next line, which isn't what we want
- By importing std.string and using strip(name), we remove unwanted whitespace

```
import std.stdio;
import std.string;
void main()
{
    char[] name;
    write("What is your name? ");
    readln(name);
    name = strip(name);
    writeln("Hello ", name, "!");
}
```