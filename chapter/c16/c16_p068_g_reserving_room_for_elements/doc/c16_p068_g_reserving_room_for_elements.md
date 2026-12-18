**c16_p68_5c_reserving_room_for_elements**

If you know how much room you will need, or can estimate it, you can avoid several cycles of expanding array sizes, each of which is expensive.

To do so, it is simple. This will allocate 1048 or more elements for the array.

```
myArray.reserve(1048);
```

If the array already has that capacity, nothing is changed.  
It has no effect on the length of the array.