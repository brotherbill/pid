**c16_p68_5b_increasing_length_can_make_it_leave_sharing**  
This has five functions that demonstrate sharing or breaking sharing.

- extendingBaseArraySmallMaintainsSharing
  - Extending the base array within capacity maintains sharing
- extendingBaseArrayLargeDoesNotMaintainSharing
  - Extending the base array beyond capacity breaks sharing
- extendingSliceDoesNotMaintainSharing
  - Extending the slice array within capacity breaks sharing
- demoExtendingSafely
  - Demonstrates workaround for extending tail slices safely
- binarySearchTest
  - Demonstrates CS101 exercise of using binary chop with slices