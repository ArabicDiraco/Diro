#pragma once

#include <cstdint>
#include <string>

namespace diro {

class Core {
public:
    static std::uint64_t fibonacci(int n);
    static int countPrimes(int limit);
    static std::string reverse(const std::string& text);
};

} // namespace diro
