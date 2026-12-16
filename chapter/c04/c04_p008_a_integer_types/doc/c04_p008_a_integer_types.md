**c04_p8_2_integer_types**

When adding two integer types together, the resulting integer type may surprise you.

For example, adding two byte values results in an integer.

This D source code file has some features that we haven't discussed yet.  
If you are a complete beginner, just read it, but relax, we will cover all these topics in more depth as we go through this course.

Let's first examine text file: c04_p8_2_integer_types.txt  
This shows us for each combination of types that are added together, what the resulting type will be. If we add byte + byte, we will get an int, not a byte.

On line 1, we are importing from std.stdio the function writeln.

On lines 5 – 12, we are calling functions, each with a single parameter.

On lines 15 – 22, we are declaring variables, all defaulting to .init or 0.  
s means signed, u means unsigned. The number is the number of bits in that native type.

On line 24, we have a function signature.  
The name of the function is bytePlus.  
It takes a single parameter named title, of type string.  
The void return type means that it doesn't return anything.

Line 26 should be familiar from chapter 2.

typeof takes a compile time expression and returns its type.  
It never executes the arithmetic.  
stringof takes that type's name and returns it as a string.

After it runs to completion, the console output was copied and pasted into c04_p8_2_integer_types.txt file.