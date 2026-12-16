**c04_p10_6_size_t**

- size_t.stringof name of the type: "ulong", not "size_t"
- size_t.sizeof length of the type in bytes: 8
- size_t.min smallest value that the type can hold: 0
- size_t.max largest value that the type can hold:  
  18_446_744_073_709_551_615
- size_t.init initial value when not initialized by developer: 0

size_t varies depending on the number of bits in your machines CPU.  
Modern computers have 64 bit architecture, so size_t.sizeof would be 8.  
Older computers have 32 bit or 16 bit or 8 bit or even 4 bit architectures.  
D supports only 32 bit or 64 bit architectures.  
It will likely be a while before we have Nintendo 128, for a 128 bit architecture.

Note that size_t.stringof is "ulong", not "size_t".  
Also note that size_t may not have negative values.  
Zero is the smallest size_t value.

size_t is typically used for an index into an array, or for counting items.

As toddlers, we started counting at 1, then 2, then 3, etc.  
Zero meant there wasn't any.  
If you went to an avocado tree and grabbed a handful of avocadoes, you could count them one by one and determine that you had three avocadoes.  
It took mathematicians thousands of years to provide meaning for -3 avocadoes as: you owe me three avocadoes.