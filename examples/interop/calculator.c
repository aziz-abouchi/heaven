#include "calculator.h"

int64_t hvn_heaven_calculator_api_add(int64_t lhs, int64_t rhs) {
    return lhs + rhs;
}

int32_t hvn_heaven_calculator_api_negate(int32_t value) {
    return -value;
}

double hvn_heaven_calculator_api_scale(float value) {
    return (double)value;
}

void hvn_heaven_calculator_api_reset(void) {
}
