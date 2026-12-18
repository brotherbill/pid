**c18_p82_1_redirecting_the_standard_output_to_a_file_with_operator_gt**

- If you are familiar with redirecting console output, nothing new here
- Open cmd on Windows or Terminal on Linux
- Navigate to C:\\temp\\c18_p82_1_redirecting_the_standard_output_to_a_file_with_operator_gt
- \> dub build
  - This creates c18_1_redirecting_the_standard_output_to_a_file_with_operator_gt.exe  
    (on Windows) or  
    c18_1_redirecting_the_standard_output_to_a_file_with_operator_gt  
    (on Linux)
- \> dub run
  - This runs it with console input and console output
  - There is no prompt, so just type in your number, then print enter
- \> c18_1_redirecting_the_standard_output_to_a_file_with_operator_gt.exe > by_two_result.txt (on Windows) or  
  (on Linux)  
  \> cp c18_1_redirecting_the_standard_output_to_a_file_with_operator_gt by_two  
  \> ./by_two > by_two_result.txt
  - The user enters the number on the console without prompting
    - The output is written to the file by_two_result.txt
  - \> cat by_two_result.txt
    - Result is: 50