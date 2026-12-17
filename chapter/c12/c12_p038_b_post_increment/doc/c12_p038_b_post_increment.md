**c12_p38_n_post_increment**

Other than ^^ (power operator), all integer operators are the same as C, C++, C#, Java, etc.

post increment is a code smell. Many developers don't get it right. Don't write it in your own code, as it is challenging for other developers to understand it.

- Post increment does two things
  - First it increments the value of the variable
  - Second, the value of the post increment expression is the OLD value of the variable.
    - This can be quite confusing to your readers.
- Sure, it saves typing, and the compiler doesn't get confused.
- You should understand the post increment operator, as it might be asked in a technical interview. If you use it, add a comment that assists the reader that you are being "too clever, by half".
- If you don't assign the value of the post increment, it is equivalent to the pre increment. In both cases, the variable is incremented. This is safe.
- In production code, I never use the post increment where I am assigning the expression value to another variable, if only for avoiding wasting precious minutes in a code review. You do have code reviews, right?

The post decrement is the same except it decrements instead of increments.  
Other than that, it has the same hornet's nest of issues.