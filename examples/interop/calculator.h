/* Generated from WIT package heaven:calculator, world calculator, interface api; direction: export. */
#ifndef HEAVEN_HEAVEN_CALCULATOR_API_H
#define HEAVEN_HEAVEN_CALCULATOR_API_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

int64_t hvn_heaven_calculator_api_add(int64_t hvn_arg_lhs, int64_t hvn_arg_rhs);
int32_t hvn_heaven_calculator_api_negate(int32_t hvn_arg_value);
double hvn_heaven_calculator_api_scale(float hvn_arg_value);
void hvn_heaven_calculator_api_reset(void);

#ifdef __cplusplus
}
#endif

#endif /* HEAVEN_HEAVEN_CALCULATOR_API_H */
