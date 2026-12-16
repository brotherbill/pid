**c06_p12_c_declare_and_assign**

On line 6, studentCount is declared and assigned in one line.

On line 8, we write out the student count.

```
import std.stdio;
void main()
{
    // Definition and assignment at the same time:
    int studentCount = 100;
    writeln("There are ", studentCount, " students.");
}
```