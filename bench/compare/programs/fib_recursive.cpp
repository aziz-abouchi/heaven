#include <cstdint>
#include <iostream>
static std::uint64_t fib(std::uint64_t n) {
    if (n < 2) return n;
    return fib(n - 1) + fib(n - 2);
}
int main() {
    std::cout << fib(30) << '\n';
}
