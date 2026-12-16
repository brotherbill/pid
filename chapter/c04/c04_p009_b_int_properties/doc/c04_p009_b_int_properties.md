**c04_p9_5_int_properties**

- .stringof name of the type
- .sizeof length of the type in bytes
- .min smallest value that the type can hold
- .max largest value that the type can hold
- .init initial value when not initialized by developer

Note that these properties can be applied to a type, as well as to a variable.

It is really intended to be used for types such as int or char.  
But D allows meaning to also have a .min or .max, which makes sense in that meaning can have values as low as meaning.min and as large as meaning.max.