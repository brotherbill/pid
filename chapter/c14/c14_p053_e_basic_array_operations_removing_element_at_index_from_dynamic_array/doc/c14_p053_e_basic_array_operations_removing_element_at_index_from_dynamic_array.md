**c14_p53_9c_basic_array_operations_removing_element_at_index_from_dynamic_array**

Let's remove an item at index 1 from a slice using the first wrong way.

On line 17, we start with a dynamic array with 4 items, 10 thru 40.

On line 19, we remove element at index 1 directly.  
Note that element 1 was removed, but array still has old length of 4.  
The first three elements in array are correct, but array didn't resize as we would expect.

Let's remove an item at index 1 from a slice using the second wrong way.

On line 25, we start with another dynamic array2 with 4 items, also 10 thru 40.

On line 27, we assign to temp, array2.remove(1)  
Slice temp has correct slice of 3 elements, and the correct length of 3 items.  
We will cover slices in chapter 16. In brief, array2 removes item at index 1, with the left shift of items at indexes 2 and 3, and leaves the array length unchanged, as a feature.  
The slice temp references the first three items of array2.

Finally, to remove an item at index 1, let's do it the Mother Dee approved way.  
This is the way you should do it from now on, so you code like a D programmer.

On line 35, we start with another dynamic array3 with 4 items, also 10 thru 40.

On line 39, we assign the result of array3.remove(1) to array3.  
Now we observe that array3 has 3 items of 10, 30 and 40, with item 1 of 20, removed.

Let's remove items 1 and 3 in place using the library function remove with variadic list of indexes to remove.

On line 52, array starts as \[ 10, 20, 30, 40 \]

On line 56, we write the code in the modern, correct way, with a list of indexes in ascending order, without duplicates and correctly get \[10, 30\]

Let's remove items 1 and 3 in place using our helper function removeItemsAtIndexes on line 82.  
<br/>When creating this lesson, I used a deprecated version of remove that had a bug.  
I put the time in to build a workaround, and feel that sharing that with you would be useful, not to correct a library bug, but to show the steps involved in writing quality code.

On line 70, array starts as \[ 10, 20, 30, 40 \]

On line 75, we drop into removeItemsAtIndexes, passing in array and indexesToRemove to delete items 1 and 3.

We will exercise Design by Contract here.  
On line 81, we have a private int slice named \_removeItemsAtIndexes_old_array  
We start the naming with a single underbar, which by convention means private (to the module or file).  
Names starting with two underbars are reserved for D language to define, such as \__LINE_\_.  
Then the name of the function that is tracking the old value of a parameter.  
Then another underbar, followed by "old", followed by another underbar.  
Then the name of the parameter that we are capturing on entry to the function, which is array.  
The private keyword indicates that outside this module or file, that this variable is not exported, that is, it is private to this module or file.

On line 82, note that array parameter has ref keyword. This allows us to assign to the array parameter and have that stick with the calling array argument.

On lines 83 – 88, we have our precondition checking. These are the predicates or business rules that the caller must observe.  
In this case, array may not be null, and the indexes in indexesToRemove must be in ascending order with no duplicates. (We aren't checking that all indexes are in range)

On lines 89 – 93, our postcondition is that the resulting array's length will shrink by the length of indexesToRemove.

On line 94, we intentionally and by convention add the optional do keyword, which in this case has nothing to do with while loops, and explicitly states that the do block is where work gets done.

On line 96, we import remove from std.algorithm.mutation.  
On line 98, we capture the original array, with .dup so this is locked in as the array on entry to the function. This will be used in the postcondition. Unfortunately, we can't use .idup as \_removeItemsAtIndexes on line 82 is and must be mutable. Making \_removeItemsAtIndexes const or immutable will prevent later changes to it. We are left with having a value that must not be mutated being "protected" by a comment.

On line 100, we get to use the foreach_reverse, removing the items first from the slice's tail, moving towards the slice's head. As before the .. is inclusive of the 0 and exclusive for indexesToRemove.length. As the length of array starts at 4, the foreach_reverse loop will iterate through indexes 3, 2, 1, 0.

On line 105, we return the modified array, so that this function may be used for chaining.  
We will exercise chaining later in this chapter.