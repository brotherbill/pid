**c12_p35_g_subtraction_uint**

Other than ^^ (power operator), all integer operators are the same as C, C++, C#, Java, etc.

Subtraction of unsigned integers can lead to overflow or wraparound.

This simple example demonstrates this.

10 – 20 = -10, but uint doesn't support negative numbers.  
So the answer wraps around to 4294967286, which is not what was expected.

This is common to C, C++, C# and all other languages using two's complement arithmetic.