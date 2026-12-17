**c10_p24_1_simple_if**

- The source code shows what predicate value are truthy and which are falsey, similar to C, C++ and JavaScript, and unlike C#
- Truthy
  - bool true
  - int other than zero
  - float other than zero
  - char other than NUL character (0x00)
  - all non-null strings, including empty string
- Falsey
  - bool false
  - int 0
  - float 0.0
  - char NUL (0x00)
  - null strings

The sample project from the book shows that when existsCoffee is true, that is executes the following block, which writes: "Drink coffee", then writes: "Wash the cup".

If you are familiar with if – else if – else statements from C, C++, JavaScript or C#, the rest of the chapter has nothing new for you other than review.