**c14_p49_1_definition**

- D natively supports fixed size arrays
  1. The array size is set at 'compile time'
     - The size must be one of the following
       - A literal zero or positive number
         - 0, 10, 30
         - A fixed size empty array has limited usage  
           char arrayA\[10\];  
           int arrayB\[0\]; // empty array
       - A const integer, such as
         - const size_t arraySize = 9;  
           int arrayC\[arraySize\];
       - An immutable integer, such as
         - immutable uint studentCount = 30;  
           string arrayD\[studentCount\];
       - An enum, such as
         - enum arraySizeEnum = 7;  
           double arrayE\[arraySizeEnum\];
     - We will cover 'const', 'immutable' and 'enum' later in this course
  2. Array indexes start at zero, and continue to array.length – 1
  3. Once created, the fixed size array may not be resized or set to null.
  4. Later, we will explore reading and writing to array elements.
  5. Fixed sized arrays live on the stack, not the heap.