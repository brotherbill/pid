**c14_p51_5_fixed_length_arrays_vs_dynamic_arrays**  
<br/>There is a loop construct for array, both fixed and dynamic.

```
   int[5] numbers = [1, 2, 3, 4, 5];
   foreach (num; numbers)
   {
      writeln(num);
   }
```

The length of an array (fixed or dynamic) is myArray.length  
The length of a dynamic array, but not a fixed sized array, may change with  
myArray.length = newLength;  
Newly added elements are assigned to .init For integers, this is zero.  
The length of a fixed sized array may not change, period.

A dynamic array may grow or shrink in size / length at runtime.

```
   int[] dynamicArray = [1, 2, 3];
   dynamicArray ~= 4;  // [1, 2, 3, 4]
   dynamicArray ~= 5;  // [1, 2, 3, 4, 5]
   dynamicArray ~= [6, 7, 8]; // [1, 2, 3, 4, 5, 6, 7, 8]
   dynamicArray.length = 5; // [1, 2, 3, 4, 5]
   dynamicArray.length = 9; // [1, 2, 3, 4, 5, 0, 0, 0, 0]
```