#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
int main(void) {
    const size_t n = 16000000;
    volatile int64_t *values = (volatile int64_t *)malloc(n * sizeof(*values));
    if (!values) return 2;
    for (size_t i = 0; i < n; ++i) values[i] = (int64_t)i;
    int64_t sum = 0;
    for (size_t i = 0; i < n; ++i) sum += values[i];
    free((void *)values);
    printf("%lld\n", (long long)sum);
    return 0;
}
