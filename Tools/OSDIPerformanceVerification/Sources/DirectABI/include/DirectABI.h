#ifndef DIRECT_ABI_H
#define DIRECT_ABI_H
#include <stdint.h>

/// One model with default parameters that is called without the SDK.
typedef struct direct_model direct_model;

/// Loads `path` and prepares its first descriptor. Returns NULL on any failure.
direct_model *direct_open(const char *path, double temperature);
/// The number of unknowns after node collapse.
uint32_t direct_unknowns(const direct_model *model);
/// Runs the callbacks of the entries layout `count` times and returns nanoseconds for one run.
///
/// Repetition `k` adds `(k & 7) * 1e-6` to the first unknown, as the SDK loop does.
double direct_run(direct_model *model, const double *unknowns, uint32_t count);
/// The resistive residual of a raw node after the last run, for comparison with the SDK.
double direct_residual(const direct_model *model, uint32_t node);
void direct_close(direct_model *model);

/// Starts counting heap allocations of the whole process.
void allocation_count_start(void);
/// Stops counting and returns the number of allocations since the start.
uint64_t allocation_count_stop(void);
#endif
