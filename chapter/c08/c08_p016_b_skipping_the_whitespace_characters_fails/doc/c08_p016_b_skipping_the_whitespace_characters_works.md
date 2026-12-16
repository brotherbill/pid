**c08_p16_1b_skipping_the_whitespace_characters_works**

In this case, a small change fixes the issue.

Add a single space before the %s is the string, so it is " %s".

Do this in both places.

This fixes the issue.

Best practice: When reading integers with readf, pattern/template should have single space before %s.

Note: Although %s works, using %d is preferred as we are reading in an integer.