**c16_p72_7_multi-dimensional_arrays**

D supports multi-dimensional arrays.

These are also called 'jagged' arrays, as they don't have to be perfectly rectangular.  
We will demonstrate two dimensional arrays here.

To create a 4 x 3 array,

```
    int[][] array2 = [
        [1, 2, 3],
        [4, 5, 6],
        [7, 8, 9],
        [10, 11, 12]
    ];
```

Read the type from right to left.  
This is an array of an array of int.

Append an array of int:  
array2 ~= \[13, 14\];

Append an int:  
array2\[2\] ~= 13;

Create array2 from scratch:  
int\[\]\[\] ary = new int\[\]\[\](4, 3);  
ary\[0\] = \[1, 2, 3\];  
ary\[1\] = \[4, 5, 6\];

```
ary[2] = [7, 8, 9];
ary[3] = [10, 11, 12];
```