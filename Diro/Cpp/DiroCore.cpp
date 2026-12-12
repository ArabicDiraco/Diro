#include "DiroCore.hpp"

#include <algorithm>
#include <vector>

namespace diro {

std::uint64_t Core::fibonacci(int n) {
    if (n <= 0) return 0;
    std::uint64_t a = 0, b = 1;
    for (int i = 1; i < n; ++i) {
        std::uint64_t next = a + b;
        a = b;
        b = next;
    }
    return b;
}

int Core::countPrimes(int limit) {
    if (limit < 2) return 0;
    std::vector<bool> composite(static_cast<std::size_t>(limit) + 1, false);
    int count = 0;
    for (int i = 2; i <= limit; ++i) {
        if (composite[i]) continue;
        ++count;
        for (long long j = static_cast<long long>(i) * i; j <= limit; j += i) {
            composite[static_cast<std::size_t>(j)] = true;
        }
    }
    return count;
}

std::string Core::reverse(const std::string& text) {
    return std::string(text.rbegin(), text.rend());
}

} // namespace diro
