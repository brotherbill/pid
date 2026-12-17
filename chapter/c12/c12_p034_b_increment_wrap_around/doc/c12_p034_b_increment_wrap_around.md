**c12_p34_b_increment_wrap_around**

Other than ^^ (power operator), all integer operators are the same as C, C++, C#, Java, etc.

Just like a car odometer, integers can "roll over" or wrap around.  
In real programs, this is rarely a bug, unless the integer size is too small.  
See Arianne 5 rocket explosion.

This example demonstrates the wrap around effect.  
This behavior is at the machine level, so it is the same for C, C++, C#, etc.

int.max is 2147483647  
Incrementing that results in -2147483648, which demonstrates the wraparound effect.

Wrapping around is considered normal behavior, so no exceptions are thrown.  
There is a way to catch wraparound behavior, which we will cover later.

If you need a larger int, then long and ulong are available, supporting much larger integers.