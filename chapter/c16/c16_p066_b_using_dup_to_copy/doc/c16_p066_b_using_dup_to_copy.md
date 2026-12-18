**c16_p66_3_using_dup_to_copy**

.dup is used to create a 'shallow' copy of the base array.  
The copy is mutable.  
The copy does not share any slicing behavior of the base array.

- Examples
  - int\[3\] baseArray = \[10, 20, 30\];  
    int\[\] duplicatedArray = baseArray.dup;