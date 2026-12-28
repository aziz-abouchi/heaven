#include <cstdint>
#include <cstdlib>
#include <iostream>

int main(int argc, char **argv) {
    const std::uint64_t n = argc > 1 ? std::strtoull(argv[1], nullptr, 10) : 3000000ULL;
    std::uint64_t acc = 0;
    for (std::uint64_t i = n; i != 0; --i) acc += i * i;
    std::cout << acc << '\n';
}
