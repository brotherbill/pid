**c16_p66_2_using_dollar_instead_of_array_length**

Within array or slice brackets, the symbol \$ may be used to mean baseArray.length.

- Examples
  - int\[3\] baseArray = \[10, 20, 30\];  
    auto thirdElement = baseArray\[\$ - 1\];  
    auto firstTwoElementSlice = baseArray\[0 .. \$-1\];