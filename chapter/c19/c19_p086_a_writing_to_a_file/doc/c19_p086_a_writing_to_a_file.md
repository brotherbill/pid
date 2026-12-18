**c19_p86_2a_writing_to_a_file**

- We open a file on line 5
- file.writeln is similar to writeln, but writes to a file instead of the console.
- It is polite to close files when you are done reading or writing to them.
- In this case, the file is a sibling to source/app.d

```
import std.stdio : File, writeln;
void main()
{
    // w means write mode (creates a new file or first clears an existing file)
    File file = File("student_records.txt", "w");
    file.writeln("Name  : ", "Zafer");
    file.writeln("Number: ", 123);
    file.writeln("Class : ", "1A");
    File.close();
    writeln("File written successfully!");
}
```