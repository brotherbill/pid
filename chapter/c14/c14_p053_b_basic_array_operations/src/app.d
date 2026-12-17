import std.stdio;
import std.algorithm; // For array manipulation functions

void main()
{
	writeln("Copying fixed-length arrays");
	int[5] source = [10, 20, 30, 40, 50];
	int[5] destination;
	// source ~= 60;  // Uncommenting this line will cause a compile-time error since fixed-length arrays cannot be resized

	destination = source; // Copying fixed-length array
	writeln(__LINE__, " Source     : ", source);
	writeln(__LINE__, " Destination: ", destination);
	writeln();

	writeln("Adding elements to dynamic array");
	int[] array;
	array ~= 7;
	array ~= 360;
	array ~= [30, 40];
	writeln(__LINE__, " array: ", array, " Length: ", array.length, " Capacity: ", array.capacity);
	writeln();

	writeln("Removing element from dynamic array");
	// Note need to reassign the array after removal
	int[] array2 = [10, 20, 30, 40];
	array2 = array2.remove(1); // Remove element at index 1
	writeln(__LINE__, " array2 after removal: ", array2, " Length: ", array2.length, " Capacity: ", array2.capacity);
	writeln();

	writeln("Removing element with lambda function");
	int[] array3 = [10, 20, 30, 40, 20, 50];
	// Note: ! is use of macro expansion.
	array3 = array3.remove!(a => a == 20); // Remove all elements equal to 20
	writeln(__LINE__, " array3 after removal: ", array3, " Length: ", array3.length, " Capacity: ", array3.capacity);
	writeln();

	writeln("Combining arrays");
	int[10] first = 1; // Fixed-length array initialized with 1 to all elements
	int[5] second = 2; // Fixed-length array initialized with 2 to all elements
	int[15] combinedFixed = first ~ second; // Concatenating fixed-length arrays.  Length must exactly match first.length + second.length.
	writeln(__LINE__, " First array            : ", first);
	writeln(__LINE__, " Second array           : ", second);
	writeln(__LINE__, " Combined array         : ", combinedFixed, " Length: ", combinedFixed.length, " Capacity: ", combinedFixed.capacity);

	int[] result = first ~ second; // Concatenating fixed-length arrays into a dynamic array
	writeln(__LINE__, " Resulting dynamic array: ", result, " Length: ", result.length, " Capacity: ", result.capacity);
	writeln();

	writeln("Sorting the elements in place");
	int[] numbers = [5, 3, 8, 1, 2, 4];
	sort(numbers);
	writeln(__LINE__, " Sorted numbers  : ", numbers, " Length: ", numbers.length, " Capacity: ", numbers.capacity);
	writeln();

	writeln("Reversing the elements in place");
	int[] numbers2 = [5, 3, 8, 1, 2, 4];
	reverse(numbers2);
	writeln(__LINE__, " Original numbers: ", numbers2, " Length: ", numbers2.length, " Capacity: ", numbers2.capacity);
	numbers2.reverse; // Reversing again to restore original order, with fluent syntax
	writeln(__LINE__, " Reversed numbers: ", numbers2, " Length: ", numbers2.length, " Capacity: ", numbers2.capacity);
}
