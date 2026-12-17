**c10_p25_4a_if_else_if_else**

If you are familiar with if – else if – else statements from C, C++, JavaScript or C#, the rest of the chapter has nothing new for you other than review.

In this example our early riser checks first if existsCoffee. If so, Drink coffee at home.

If not, if existsBicycle, ride to the good place.  
Otherwise, walk to the bad place.

Another way to examine this is as follows:

1. Is there coffee at home? If yes, drink it at home and done.
2. Is there a bicycle? If yes, ride it to the good place and done.
3. Booby prize. Walk to the bad place.

Even though the steps are in order, the code is nested, emphasizing the first step, then indenting to the next step. This results in more code complexity than is required. We will deal with this in subsequent lessons.

Let's build a truth table:

- existsCoffee is false and existsBicycle is false: Walk to the bad place
- existsCoffee is false and existsBicycle is true: Ride to the good place
- existsCoffee is true and existsBicycle is false: Drink coffee at home
- existsCoffee is true and existsBicycle is true: Drink coffee at home