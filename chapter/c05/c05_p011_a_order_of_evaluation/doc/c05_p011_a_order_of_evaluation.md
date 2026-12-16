**c05_p11_2_order_of_evaluation**

Let's run it.

On line 5, we explicitly create a 32 bit integer variable named a, with initial value of 10.  
On line 6, we write it out.

On line 8, we implicitly create a 32 bit integer variable named b, with initial value of 20.  
On line 9, we write it out.

On line 11, we assign the value of b to a.  
As both a and b are "value" types, this means that the contents of b, which is 20 is assigned or copied to a.  
<br/>On line 12, we have proof that both a and b both have the value of 20.

This is known as imperative programming.