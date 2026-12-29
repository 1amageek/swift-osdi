/* The SPICE3F5 device limiting rules with the OSDI limit-function signature.
 * Reference: SPICE3F5 devsup.c (DEVpnjlim, DEVfetlim, DEVlimvds). The initial values
 * follow the OSDI convention of ngspice. Every function is pure. */
#include "COSDI.h"
#include <math.h>
#include <stdbool.h>

static double pnjlim(bool initialize, bool *limited, double new_value, double old_value,
                     double thermal, double critical) {
    if (initialize) { *limited = true; return critical; }
    if (!(new_value > critical && fabs(new_value - old_value) > thermal + thermal)) { *limited = false; return new_value; }
    *limited = true;
    if (old_value > 0) {
        double argument = 1 + (new_value - old_value) / thermal;
        return argument > 0 ? old_value + thermal * log(argument) : critical;
    }
    return thermal * log(new_value / thermal);
}

static double fetlim(bool initialize, bool *limited, double new_value, double old_value, double threshold) {
    if (initialize) { *limited = true; return threshold + 0.1; }
    double high_step = fabs(2 * (old_value - threshold)) + 2;
    double low_step = high_step / 2 + 2;
    double triode = threshold + 3.5;
    double change = new_value - old_value;
    double result = new_value;
    if (old_value >= threshold) {
        if (old_value >= triode) {
            if (change <= 0) {
                if (new_value >= triode) { if (-change > low_step) result = old_value - low_step; }
                else result = fmax(new_value, threshold + 2);
            } else if (change >= high_step) result = old_value + high_step;
        } else result = change <= 0 ? fmax(new_value, threshold - 0.5) : fmin(new_value, threshold + 4);
    } else if (change <= 0) {
        if (-change > high_step) result = old_value - high_step;
    } else if (new_value <= threshold + 0.5) {
        if (change > low_step) result = old_value + low_step;
    } else result = threshold + 0.5;
    *limited = result != new_value;
    return result;
}

static double limvds(bool initialize, bool *limited, double new_value, double old_value) {
    if (initialize) { *limited = true; return 0.1; }
    double result = new_value;
    if (old_value >= 3.5) {
        if (new_value > old_value) result = fmin(new_value, 3 * old_value + 2);
        else if (new_value < 3.5) result = fmax(new_value, 2);
    } else result = new_value > old_value ? fmin(new_value, 4) : fmax(new_value, -0.5);
    *limited = result != new_value;
    return result;
}

const cs_osdi_limit_function *cs_osdi_spice3_limit_functions(uint32_t *out_count) {
    static const cs_osdi_limit_function functions[] = {
        {{"pnjlim", 6}, 2, (const void *)pnjlim},
        {{"fetlim", 6}, 1, (const void *)fetlim},
        {{"limvds", 6}, 0, (const void *)limvds}
    };
    if (out_count) *out_count = sizeof(functions) / sizeof(functions[0]);
    return functions;
}
