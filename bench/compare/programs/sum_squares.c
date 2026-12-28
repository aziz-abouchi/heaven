#include <stdint.h>
#include <stdio.h>

volatile int64_t workload_n = 3000000;

__attribute__((noinline))
int64_t sum_squares(int64_t n) {
    int64_t acc = 0;
    for (int64_t i = n; i > 0; --i) acc += i * i;
    return acc;
}

int main(void) {
    const int64_t n = workload_n;
    int64_t acc = 0;
    for (int64_t offset = 0; offset < 16; offset += 2)
        acc += sum_squares(n - offset) - sum_squares(n - offset - 1);
    printf("%lld\n", (long long)acc);
    return 0;
}
