**c12_p36_i_division_remainder_int**

Other than ^^ (power operator), all integer operators are the same as C, C++, C#, Java, etc.

Integer division has an integer quotient and an integer remainder.  
Remainder is also called modulus or modulo.

Let's examine division of +/- 7 by +/- 2

```
 7 /  2 =  3    7 %  2 =  1
 7 / -2 = -3    7 % -2 =  1
-7 /  2 = -3   -7 %  2 = -1
-7 / -2 =  3   -7 % -2 =  1
```

The first line and last line are equivalent as the two negative signs cancel each other out, so they properly have the same results.

Case 1: The numerator and denominator are both positive or both negative.  
If both negative, the signs cancel out, so equivalent to both positive.  
<br/>2 divides 7 into 3 parts of 2, with 1 left over.  
7 = (2 \* 3) + 1

Case 2: Numerator is positive, denominator is negative.  
<br/>\-2 divides 7 into -3 parts, with 1 left over.  
7 = (-2 \* -3) + 1

Case 3: Numerator is negative, denominator is positive

2 divides -7 into -3 parts, with -1 left over.  
7 = (2 \* -3) + -1

Case 1 is the most common case, but you need to understand cases 2 and 3 also.