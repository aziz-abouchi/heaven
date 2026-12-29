#include <cstdint>
#include <cstdio>

int main() {
    std::uint64_t sum = 0;
    for (std::uint64_t i = 1; i <= 3'000'000; ++i) {
        sum += i * i;
    }
    std::printf("%llu\n", static_cast<unsigned long long>(sum));
    return 0;
}
