c04_p9_5_properties_of_types

- .stringof is similar to C# nameof
  - int.stringof == "int"
  - myVariable.stringof == "myVariable"
- .sizeof is how many bytes it occupied in memory
- .min is the minimum value it can have
- .max is the maximum value it can have
- .init is the "initial value" or "default value" when no value is assigned when declared.
  - bool is false
  - integer is 0
  - floating point is nan (Not a number), not 0.0
  - character types are not 0x00.  
    All of these are invalid Unicode characters.
    - char is 0xFF
    - wchar is 0xFFFF
    - dchar is 0x0000FFFF