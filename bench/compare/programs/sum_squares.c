#include <stdint.h>
#include <stdio.h>
static int64_t sum_squares(int64_t n) {
    int64_t acc = 0;
    for (int64_t i = n; i > 0; --i) acc += i * i;
    return acc;
}
int main(void) {
    int64_t acc = 0;
    for (int64_t n = 3000000; n > 2999984; n -= 2)
        acc += sum_squares(n) - sum_squares(n - 1);
    printf("%lld\n", (long long)acc);
    return 0;
}
