**c15_p62_9a_problems_with_reading_characters**

- Since letter is char, we are limited to ASCII characters, plus another 128 characters.
- If a non-ASCII character such as 'Ğ' is read in, it won't be read in properly.

In Fedora Linux, for precise control, you can also use the Unicode input method by **pressing Ctrl+Shift+U, typing the hexadecimal code of the desired character, and then pressing Enter or Space**. For example, typing 00e1 after Ctrl+Shift+U produces "á". This method is particularly useful for characters not easily accessible through other means.

To type in Ğ, Ctrl + Shift + U, then 011E

For Windows, simply paste in the Unicode character or string.