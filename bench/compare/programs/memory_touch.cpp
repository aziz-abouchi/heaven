#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <new>

int main() {
    constexpr std::size_t n = 1'000'000;
    auto* values = new (std::nothrow) std::int64_t[n];
    if (values == nullptr) return 2;

    for (std::size_t i = 0; i < n; ++i) {
        values[i] = static_cast<std::int64_t>(i);
    }

    std::int64_t sum = 0;
    for (std::size_t i = 0; i < n; ++i) {
        sum += values[i];
    }

    std::printf("%lld\n", static_cast<long long>(sum));
    delete[] values;
    return 0;
}
