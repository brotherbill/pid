**c16_p71_6_operations_on_all_elements**

D supports array operations similar to FORTRAN.

For array operations, variable is appended with brackets: \[ \]  
For slice operations, variable has no brackets, may be appended with \[0 .. \$\] or similar index boundaries

initially

```
a: [ 1,  2,  3]
b: [10, 20, 30]
c: [ 0,  0,  0]
```

c\[\] = a\[\] + b\[\]; c: \[ 11, 22, 33\] (element-wise addition, all must be same type, same length)

a\[\] \*= 100; a: \[100, 200, 300\] (multiplication by scalar to each element)

a\[\] = 5; a: \[ 5, 5, 5\] (assignment of scalar to each element)

a\[\] = b\[\]; a: \[ 10, 20, 30\] (element-wise assignment - preferred syntax)

a\[\] = b; a: \[ 10, 20, 30\] (element-wise assignment – not preferred syntax)

a = b\[0 .. \$\]; a: \[ 10, 20, 30\] (slice of b - preferred syntax)

a = b; a: \[ 10, 20, 30\] (slice of b – not preferred syntax)  
a = b\[\]; a: \[ 10, 20, 30\] (slice of b – not preferred syntax)

These syntax examples are element wise, with copy semantics.  
Note that they all start with a\[\] before the equal sign.

- c\[\] = a\[\] + b\[\]; element wise arithmetic, then copy to c
- c\[\] = a\[\]; element wise copy to c
- a\[\] \*= 100; element wise operation with scaler, copied to a
- a\[\] = b; element wise copy of array b to array a. (syntax not preferred)

These syntax examples are for slices.  
Note that they all start with a before the equal sign.

- a = b\[0 .. \$\]; a is a slice of b, with full sharing and reference semantics.  
  This is preferred syntax, as it screams: a is a slice of all of b.

- a = b\[\]; a is a slice of b, with full sharing and reference semantics.  
  This syntax is a bit too terse, for my liking.

- a = b; a is a slice of b, with full sharing and reference semantics.  
  This syntax is a bit too terse, for my liking.

You will see all of these alternative syntaxes in the "wild", so you should be able to recognize whether these are element-wise operations or slices.  
<br/>