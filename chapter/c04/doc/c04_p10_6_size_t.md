c04_p10_6_size_t

- This is the size of the address space. Modern computers have 64 bits, but if your workstation is more than a decade old it may have 32 bits. Then there are the ancient computers with 8 bits or 16 bits. Some really old processors use only 4 bits.
  - D only supports size_t of 32 bits or 64 bits.
- size_t has an integer type that depends on the machine architecture
- size_t is used for indexing arrays