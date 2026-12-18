**c17_p80_9_comparing_strings_case_ignorant**

- D uses icmp(a, b) from std.string to perform a case ignorant string compare.
  - icmp("Bob", "bob") is 0 as they are equivalent, case ignorant
  - icmp("amy", "Cathy") is negative as "amy" < "Cathy", case ignorant
  - icmp("Cathy", "amy") is positive as "Cathy" > "amy", case ignorant