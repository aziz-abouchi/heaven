#include <stdint.h>
#include <stdio.h>
int main(void) {
    volatile int64_t n = 3000000;
    int64_t acc = 0;
    for (int64_t i = n; i > 0; --i) acc += i * i;
    printf("%lld\n", (long long)acc);
    return 0;
}
