#include "DiroCoreBridge.h"
#include "DiroCore.hpp"

#include <cstdlib>
#include <cstring>

extern "C" {

uint64_t diro_cpp_fibonacci(int32_t n) {
    return diro::Core::fibonacci(n);
}

int32_t diro_cpp_count_primes(int32_t limit) {
    return diro::Core::countPrimes(limit);
}

char* diro_cpp_reverse(const char* text) {
    std::string result = diro::Core::reverse(text ? text : "");
    char* out = static_cast<char*>(std::malloc(result.size() + 1));
    if (out) std::memcpy(out, result.c_str(), result.size() + 1);
    return out;
}

void diro_cpp_free(char* ptr) {
    std::free(ptr);
}

} // extern "C"
