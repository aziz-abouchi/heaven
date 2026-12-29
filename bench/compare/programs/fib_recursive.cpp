#include <cstdint>
#include <cstdio>

#if defined(__GNUC__) || defined(__clang__)
__attribute__((noinline))
#endif
static std::uint64_t fib(std::uint64_t n) {
    if (n < 2) return n;
    return fib(n - 1) + fib(n - 2);
}

int main() {
    std::printf("%llu\n", static_cast<unsigned long long>(fib(30)));
    return 0;
}
