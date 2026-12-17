**c10_p25_3_if_else_no_braces**

If you are familiar with if – else if – else statements from C, C++, JavaScript or C#, the rest of the chapter has nothing new for you other than review.

In general, use braces for both the if block and the else block.

- Let's add an extra statement to the unbraced else block and see what happens.

Here is the code. I intentionally fought the auto-indenter.

```
import std.stdio;
void main()
{
    bool existsCoffee = true;
    // This is a code smell.  Should use braces for clarity.
    if (existsCoffee)
        writeln("Drink coffee");
    else
        writeln("Drink tea");
        writeln("Have a great day!");
}
```

It looks good at first glance, but examine the output:

```
Drink coffee
Have a great day!
```

Why is this happening? First of all, unlike Python language, D doesn't care about indenting. Since existsCoffee is true, the if block executes writing out "Drink coffee", and ignores the else block.

But the else block is only ONE LINE, which is writeln("Drink tea");

The next line to execute is writeln("Have a great day!");

Let's format app.d so it is properly formatted.

```
import std.stdio;
void main()
{
    bool existsCoffee = true;
    // This is a code smell.  Should use braces for clarity.
    if (existsCoffee)
        writeln("Drink coffee");
    else
        writeln("Drink tea");
    writeln("Have a great day!");
}
```

Now it is more obvious that the else block has only a single like of code.

If you insist on not using braces, the single line should be to the right of the if or else keywords.  
But the auto-formatter will reject this approach.

Here is what it looks like with this approach:  
import std.stdio;

```
void main()
{
    bool existsCoffee = true;
    // This is a code smell.  Should use braces for clarity.
    if (existsCoffee) writeln("Drink coffee");
    else writeln("Drink tea");
    writeln("Have a great day!");
}
```

Unless you have a need to shrink space, just use braces everywhere, even it only contains a single line of code. The maintenance programmers, or you in six months, will thank you.

Modern programmers tend to ALWAYS use braces even for a single line if or else block. It ensures that adding additional source code will respect the existing braces block.