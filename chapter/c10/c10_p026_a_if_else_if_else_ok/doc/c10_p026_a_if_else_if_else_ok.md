**c10_p25_4d_if_else_if_else_ok**

If you are familiar with if – else if – else statements from C, C++, JavaScript or C#, the rest of the chapter has nothing new for you other than review.

We finally get down to a single level of if – else if – else nirvana.

It is easy to read.

- Coffee at home? Drink it there
- Bicycle available? Ride to good place
- Neighbor home? Have coffee with neighbor
- Booby prize: Walk to bad place

This is ideal way of writing extended if – else if – else code, if it follows this pattern.

Note when debugging, that the compiler "optimized" away the if statement, as it knows that the three bool variables were declared and never changed. Thus, the compiler knows that line 15 is the only line of code that really matters!