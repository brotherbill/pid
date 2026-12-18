**c18_p83_3_redirecting_both_standard_streams**

- If you are familiar with redirecting console input, nothing new here
- Open cmd on Windows or Terminal on Linux
- The following is based on Linux…
- Navigate to .\\temp\\c18_p83_3_redirecting_both_standard_streams
- \> dub build
  - This creates c18_p83_3_redirecting_both_standard_streams
- \> dub run
  - This runs it normally from the console
- \> cp c18_p83_3_redirecting_both_standard_streams one_tenth
- \> ./one_tenth &lt; by_two_result.txt &gt; one_tenth_result.txt
  - by_two_result.txt file has 2.4 in it. Feel free to change to any other number.
  - The input is read from the file by_two_result.txt
  - The output is written to file one_tenth_result.txt
- \> cat one_tenth_result.txt
  - Result is: 0.24