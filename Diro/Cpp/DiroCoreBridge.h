// Plain C interface over the C++ core, so Swift can call it.
#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

uint64_t diro_cpp_fibonacci(int32_t n);
int32_t  diro_cpp_count_primes(int32_t limit);

/// Returns a newly allocated UTF-8 string; release it with diro_cpp_free.
char*    diro_cpp_reverse(const char* text);
void     diro_cpp_free(char* ptr);

#ifdef __cplusplus
}
#endif
