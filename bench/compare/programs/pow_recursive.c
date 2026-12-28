#include <stdint.h>
#include <stdio.h>
static int64_t pow_i64(int64_t base, int64_t exponent) {
    if (exponent == 0) return 1;
    return base * pow_i64(base, exponent - 1);
}
int main(void) {
    printf("%lld\n", (long long)pow_i64(3, 30));
    return 0;
}
