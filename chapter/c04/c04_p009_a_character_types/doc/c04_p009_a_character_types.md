**c04_p9_4_character_types**

A character has one of three types:

- char
  - for classic ASCII characters only
  - 8 bits wide
- wchar
  - Wide Character
  - 16 bits wide
  - Can handle Unicode-16 characters, but not Unicode-32 characters
- dchar
  - Double Wide Character
  - 32 bits wide
  - Can handle all Unicode characters (might be wrong about this)
  - Use this when you want guarantees that each index refers to an actual Unicode character.
  - Unicode is quite complex and is easy to get wrong for edge cases. Test your code.