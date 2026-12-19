#pragma once
#include <stdint.h>
int meter_begin(uint32_t device, char *error, int size);
void meter_end(void);
uint64_t meter_take(void);
uint64_t meter_ticks(void);
void meter_simulate(void);
