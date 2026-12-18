**c17_p76_1d_greetings_string_strip_final**

- The following is the 'best practices' for reading in a string in response to a prompt.
  1. Note that readln returns the response with whitespace
  2. Then strip removes the whitespace and assigns it to name
     - Line 1: prompt
     - Line 2: read response from console, strip whitespace, assign to name
     - Line 3: Write out formatted response

```
import std.stdio;
import std.string;
void main()
{
    write("What is your name? ");
    string name = readln().strip();
    writeln("Greetings ", name, "!");
}
```