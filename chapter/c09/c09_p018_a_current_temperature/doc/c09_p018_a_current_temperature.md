**c09_p18_a_current_temperature**

- We introduce a new function, currentTemperature which returns 23.  
  It does not matter if it is Fahrenheit or Celcius for this lesson.
- We then write out two lines, one with currentTemperature using parentheses and one without parentheses.
- IMHO, it looks tighter without the parentheses.
- In some other languages, such as C#, currentTemperature would need to be a "property" to have this effect.

Reminder of using parentheses on parameterless functions.

If the parameterless function is a query, as currentTemperature is, omit parentheses as in  
auto temp = currentTemperature;  
If the parameterless function is a command, such as writeln is, include the parentheses, as in  
writeln();