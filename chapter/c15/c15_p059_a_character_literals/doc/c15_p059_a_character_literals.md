**c15_p59_4_character_literals**

- Unicode characters come in three lengths
  - char for classic ASCII characters written with 8 bits
  - dchar for Unicode-16 characters written with 16 bits
  - wchar for Unicode-32 characters written with 32 bits
- D characters can be written as:
  - Single quoted characters, such as 'a'
  - HTML symbols, such as '\\&euro;'
  - Octal, such as '\\77'
  - Hexadecimal, such as '\\x3f'
  - Unicode, such as '\\u011e' (lowercase u)
  - Unicode, such as '\\U0000_011e' (Uppercase U)

In Windows 11, the debug window will correctly show Unicode characters, but the TERMHINAL window shows garbage characters instead.

In Linux, the TERMINAL window shows the correct Unicode characters.