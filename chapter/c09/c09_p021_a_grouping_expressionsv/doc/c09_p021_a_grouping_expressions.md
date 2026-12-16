**c09_p21_2_grouping_expressions**

- If you are familiar with logical grouping expressions, there is nothing new here.
- Many get confused with the precedence of || (logical or) and && (logical and)
  - true || false && false
    - Is this: true || (false && false), which is true || false, which is true?
    - Or is this: (true || false) && false, which is true && false, which is false?

It turns out that the first one is the way D (and C) works, which is that && 'binds' tighter than ||, or that && evaluates before ||.

- Because not every developer has mastered this subtle detail, it is better for the developer to use parentheses to remove all doubts as to which logical expressions are evaluated first.