**c16_p67_5a_making_a_slice_longer_may_terminate_sharing**

- There is a bug report that was introduced in 2.111.0
  - <https://github.com/dlang/dmd/issues/22004>
- TL;DR
  - Making slices longer may terminate sharing, which is generally a bad thing. It makes it much harder to reason about your algorithms.
  - It can lead to Undefined Behavior (UB), which is considered bad practice.
  - Intentionally breaking sharing is a form of hacking, IMHO.
- Extending the base dynamic array up to (capacity – length) will continue to maintain sharing with derived slices.
- Extending the base dynamic array beyond (capacity – length) will make a copy of the base dynamic array and break sharing. The old base dynamic array will continue to act as the base dynamic array for existing derived slices.
- Extending a derived slice will make a copy of the derived slice and break sharing with the base array.
- The simplest workaround is simply to not make a slice longer.
  - This may sound Draconian, but it makes sense that the primary reason to use slices is for sharing. Eliminating making any slice expandable simplifies the algorithms used that expect sharing.
  - If there needs to be expansion, refresh all the slices to take advantage of the expanded values.
- The entire reason to use slicing is for reference semantics.  
  Let's look at an obvious example of detecting whether a sorted array of integers 'has' a matching integer.
  - The algorithm would be the 'binary chop'
  - Use recursion:
    - If slice is empty, return false as not found
    - If slice has one element, return true if it matches
    - Split into two slices, lowHalf and upperHalf
    - If needle < first element of upperHalf, then the upperHalf can be ignored, and we need to only search in the lowHalf.
  - Because slices only use references, this code is fast (although there are faster algorithms) as we are not repeatedly copying array elements.
  - Note that this algorithm didn't require adding elements to any slice.
  - FWIW, C# now has slices, but their version always makes a copy.
    - So you have baseArray\[0 .. \$\] syntax, but not reference semantics, rather copy semantics.