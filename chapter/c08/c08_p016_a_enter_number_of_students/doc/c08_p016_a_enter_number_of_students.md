**c08_p16_a_enter_number_of_students**

There is an associated document that goes into more detail.  
I don't want to waste your time reading it aloud to you. You are no longer a toddler or a child.  
This is the one exception.  
You are encouraged to read the associated document or documents.  
Enough said. On to the code.

Sometimes it is good to learn the wrong way first, so when the right way comes along, you have greater appreciation for it.

In this lesson, we declare studentCount as an int, and want to read an integer from the stdin stream.

Be aware that stdin is quite fragile, and putting in a bad value such as "thirty" may result in a crash, or failing with an exception (to be discussed later in the course).

"%s" is the pattern or template guiding readf into expecting to read in a value.  
&studentCount means take the address of studentCount.  
<br/>D is smart. As compile time, D knows that &studentCount means the address of an int, so readf will attempt to read an integer into studentCount.

A "Happy Path" is where everything goes right. In this case, the user types in "nice" values.

Attempt 1: type in: 30 with no spaces before or after, then press Enter  
Success

Attempt 2: type in: 30 with a leading space, then press Enter  
Crash!

Attempt 3: type in: 30 with a trailing space, then press Enter  
Success

Attempt 4: type in: thirty, then press Enter  
Crash

Attempt 5: type in: 30.999 with trailing spaces, then press Enter  
Success, the fractional part is ignored

To sum up, success occurs if the user types in an integer with no spaces before, but possibly spaces after, then Enter key. If decimal number entered, only integer part is used.

The next lessons will attempt to make readf more forgiving.