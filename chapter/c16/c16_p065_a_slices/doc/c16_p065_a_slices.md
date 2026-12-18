**c16_p65_1_slices**

- Fixed size arrays and Dynamic arrays contain their elements in a linear, contiguous chunk of memory.
- Slices are a way to share part or all of that memory.
- Slices are a key feature of Go language and work the same way there.
- For example, consider a fixed size array monthDays that has 12 integer elements, each containing the number of days in that month in a non-leap year.
  1. A calendar year is divided by quarters, so we may share the following:
     - firstQuarter is the first three months of the year.
     - We can represent this as monthDays\[0 .. 3\], where 0 is the index of the first element of firstQuarter slice.
     - The 3 is the index of the element that is just past the last element of the slice. So element at index 3 is not part of firstQuarter.
     - The indexes in firstQuarter are 0, 1 and 2.
  2. Similarly, secondQuarter is monthDays\[3 .. 6\], and so forth.
  3. An empty slice is where the start and justAfter index are the same, such as fourthQuarter\[1 .. 1\]
  4. Slices can be based on fixed size arrays, dynamic size arrays or other slices.
  5. When a slice is created, it shares the same elements as its parent.
     - Let's examine fourthQuarter\[0\] which is shared with monthDays\[9\]. When fourthQuarter\[0\] = 4; that changes the shared element that is monthDays\[9\]

If you assign a slice to a fixed size array, it loses its shared, slicing power.  
At that point, it is no longer a slice, it is just a copy to a fixed size array.  
This is rarely done, so you will not likely see this in the wild.

You should know about this, so you use slices properly.