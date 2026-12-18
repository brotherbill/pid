**c17_p77_2b_formatting_read_checking_count**

- formattedRead will return the number of items entered, up to the number of items in the pattern.
  - In this case, this will be 0, 1 or 2
  - If you enter more than 2 items, the excess items will be read by a later formattedRead
- In this example, there are no loops, so there are no retries.

```
import std.stdio : write, writeln, readln;
import std.string : strip;
import std.format : formattedRead;
void main()
{
    write("Please enter your name and age," ~ " separated with a space: ");
    string line = readln().strip();
    string name;
    string occupation;
    int    age;
    uint items = formattedRead(line, " %s %s", name, age);
    writeln("You entered: ", items, " items.");
    if (items != 2)
    {
        writeln("Invalid input. Please enter your name followed by your age.");
    }
    else
    {
        writeln("Your name is ", name, " and your age is ", age, ".");
    }
    // Cheating: I know third item is occupation
    items = formattedRead(line, " %s", occupation);
    writeln("You entered an occupation: ", occupation);
}
```