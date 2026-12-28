#include <cstdint>
#include <cstdlib>
#include <iostream>

int main() {
    constexpr std::size_t n = 1000000;
    volatile std::uint64_t *values = new volatile std::uint64_t[n];
    for (std::size_t i = 0; i < n; ++i) values[i] = i;
    std::uint64_t sum = 0;
    for (std::size_t i = 0; i < n; ++i) sum += values[i];
    delete[] values;
    std::cout << sum << '\n';
}
