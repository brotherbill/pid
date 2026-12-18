**c17_p76_2a_formatted_read_for_parsing_string**

- After prompting and then reading in the line, we use formattedRead to split name and age from line, then write them out
  - This works as long as name is only one word

```
import std.stdio  : write, writeln, readln;
import std.string : strip;
import std.format : formattedRead;
void main()
{
    write("Please enter your name and age," ~ " separated with one or more spaces: ");
    string line = readln().strip();
    string name;
    int    age;
    formattedRead(line, " %s %s", name, age);
    writeln("Your name is ", name, " and your age is ", age, ".");
}
```