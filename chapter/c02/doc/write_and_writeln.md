## 2 writeln and write

- write
  - takes zero or more arguments
  - writes each argument to the console
  - doesn't add space between arguments
  - may not immediately write to console, as it is buffered
- writeln
  - similar to write
  - adds new line after all the arguments are written to the console
  - may omit parentheses if no arguments.  
    writeln; // skips a line on the console
    - However, D Style Guidelines require that Commands always have empty parentheses after a parameterless function, whereas Queries may omit the empty parentheses.
    - This helps distinguish between Commands and Queries
    - A Command is a function/method that changes state. Examples are: washDishes, pushItemToStack, prepareFood, hireEmployee.
    - A Query is a function/method that provides information without changing state. Examples are: currentTemperature, count, employeeSalary.
    - Command/Query separation. A function or method should be a Command or a Query, but not both. This simplifies reasoning, and simplifies your code.
    - D language does not directly support Command/Query separation. Many functions do both, for performance reasons.
    - If you use Command/Query separation, your code will be easier to understand.
    - If you insist of having a Command that is also a Query, do also have a Query that works without the Command. This provides a compromise that the Command is "efficient" as one call does work and tells you what it did.
    - Computer example. The Command is to read up to 80 bytes of a file. If it reads 80 bytes, it returns 80, in addition to storing those 80 bytes somewhere. If it returns 20, that means it read the last 20 bytes of the file, and there is no need to read any more of the file.
