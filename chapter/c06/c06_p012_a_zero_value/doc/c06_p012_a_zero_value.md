**c06_p12_a_zero_value**

If a variable is declared and not assigned an initial value, it will be assigned its .init value.

- bool is false
- integer family is 0
- float family is nan (Not a Number)
- character family is (all these are invalid Unicode characters)
  - char 0xFF
  - wchar 0xFFFF
  - dchar 0x0000_FFFF

On line 7, studentCount defaults to int.init or 0.

On line 8, jeopardy defaults to nan, not 0.  
It is typical to initialize a float variable to 0.

On line 9, garbage is not initialized, but has whatever garbage was in that memory location. This is a low level hack to trade safety for performance. Use this when there is no need for an initial value as you are certain tat it will later be assigned a valid value.  
Note that the D compiler will not validate that it will be later assigned a valid value.

On lines 12 – 14, we write out the variables' values.