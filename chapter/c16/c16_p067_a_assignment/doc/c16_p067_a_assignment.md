**c16_p67_4_assignment**

- Assignment of fixed arrays requires types and sizes to be the same.
- Assignment to array breaks sharing.

```
     int[] a = [1, 2, 3];
     int[] b = a;  // b is slice of a
  a = a ~ 4;    // b is still [1, 2, 3], but no longer shared with a
                   // a is now [1, 2, 3, 4], no longer shared with b
```

Changing a slice changes what it refers to.  
int\[\] odds = \[1, 3, 5, 7, 9, 11\];  
int\[\] evens = \[2, 4, 6, 8, 10\];  
int\[\] slice; // not initialized, not shared with anything  
<br/>slice = odds\[1 .. \$\]; // shared with odds \[3, 5, 7, 9, 11\]  
slice = evens\[0 .. \$-1\] // shared with evens \[2, 4, 6, 8\]