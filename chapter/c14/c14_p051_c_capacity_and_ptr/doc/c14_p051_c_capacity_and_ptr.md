**c14_p51_6_capacity_and_ptr**  
<br/>Dynamic arrays may grow and shrink. In this example, we start with an empty dynamic array, and add 20 elements to it one by one.

When we start out, goldBarIds has length of 0, capacity of 0, has an address and its ptr is null. The length of 0 means no elements or items exist in this dynamic array. To not waste space, a dynamic array has set member ptr to null. Observe that you can always request the length of an array, including an empty array.

It is best to read this document while running the associated program.

When we add our first id to our goldBarIds dynamic array:

- length increases to 1 as expected
- capacity increases to 3 to allow expansion without need to reallocate ptr
- &goldBarIds doesn't change
- &goldBarIds\[0\] is same as goldBarIds.ptr

When we add items with ids 2 and 3, nothing exciting occurs, because the capacity is 3, so there is room for both ids.

But when we add id 4, the capacity is exhausted, so D reallocates ptr to a larger heap space with room for 11 items, then copies the existing 3 items with ids 1, 2 and 3, and then the old heap space containing ids 1, 2 and 3 becomes garbage and will be unceremoniously recycled by the garbage collector. Then id is added to the new and improved heap space pointed to by ptr.

The key to this lesson is that &goldBarIds never changes, but &goldBarIds\[0\] or goldBarIds.ptr can and will change as capacity is breached.