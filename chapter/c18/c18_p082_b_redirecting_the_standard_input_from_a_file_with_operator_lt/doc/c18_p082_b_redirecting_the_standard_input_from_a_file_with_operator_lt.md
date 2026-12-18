**c18_p82_2_redirecting_the_standard_input_from_a_file_with_operator_lt**

- If you are familiar with redirecting console input, nothing new here
- Open cmd on Windows or Terminal on Linux
- Will do Linux below…
- Navigate to .\\temp\\c18_p82_2_redirecting_the_standard_input_from_a_file_with_operator_lt
- \> dub build
  - This creates c18_p82_2_redirecting_the_standard_input_from_a_file_with_operator_lt
- \> dub run
  - This runs it with console input and console output
  - There is no prompt, so just type in your number, then print enter
  - This divides the number by 10 and prints it to the console
- \> cp c18_2_redirecting_the_standard_input_from_a_file_with_operator_lt one_tenth
- \> ./one_tenth < by_two_result.txt
  - by_two_result.txt file has 2.4 in it. Feel free to change to any other number.
  - The input is read from the file by_two_result.txt
  - The output is written to the console as 0.24