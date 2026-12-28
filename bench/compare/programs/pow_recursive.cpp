#include <cstdint>
#include <iostream>
static std::int64_t pow_i64(std::int64_t base, std::int64_t exponent) {
    if (exponent == 0) return 1;
    return base * pow_i64(base, exponent - 1);
}
int main() {
    std::cout << pow_i64(3, 30) << '\n';
}
