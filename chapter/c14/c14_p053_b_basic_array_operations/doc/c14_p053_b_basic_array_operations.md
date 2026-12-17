**c14_p53_9_basic_array_operations**

This is an app that does all of section 9, so it has a comprehensive source of basic array operations.

Each section will have its own tutorial video, to allow you to cherry pick the videos you want to watch.

**Copying arrays**  
The source and destination arrays must have the same size for this technique.

```
    int[5] source = [10, 20, 30, 40, 50];
    int[5] destination;
```

&nbsp; destination = source; // Declarative. No loops.  
<br/>**Adding elements to a dynamic array**

```
    int[] array;
    array ~= 7;
    array ~= 360;
    array ~= [30, 40];
```

**Remove an element by index from a dynamic array**

```
    int[] array2 = [10, 20, 30, 40];
    array2 = array2.remove(1); // Remove element at index 1
```

**Remove all elements matching a predicate from a dynamic array**  
This uses a lambda function, which we haven't introduced yet.

```
int[] array3 = [10, 20, 30, 40, 20, 50];

// Remove all elements equal to 20
array3 = array3.remove!(a => a == 20);
```

**Combine arrays**  
Use the append operator (~)

```
    // Fixed-length array initialized with 1 to all elements
    int[10] first = 1;
    // Fixed-length array initialized with 2 to all elements
    int[5] second = 2;
    // Concatenating fixed-length arrays.
    // Length must exactly match first.length + second.length.
    int[15] combinedFixedArray = first ~ second;
    // Concatenating fixed-length arrays into dynamic array
    int[] combinedDynamicArray = first ~ second;
```

**Sorting array elements in place**

```
    int[] numbers = [5, 3, 8, 1, 2, 4];
    sort(numbers);
   numbers.sort;   // fluent way
```

**Reversing array elements in place**

```
    int[] numbers = [5, 3, 8, 1, 2, 4];
    reverse(numbers);
   numbers.reverse;  // fluent way
```

**Debugging with Watch pane**

See debug_watch_examples_student.md in lesson: c14_p55_9f_basic_array_operations_sorting_the_elements

To watch numbers\[2\], type in: numbers.ptr + 2, 1  
To watch numbers\[2 .. 5\], type in: numbers.ptr + 2, (5 – 2)  
or simplified to: numbers.ptr + 2, 3  
which means starting with numbers\[2\], display count = 3 elements, which are numbers\[2\], \[3\], \[4\].