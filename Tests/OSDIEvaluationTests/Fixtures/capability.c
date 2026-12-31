/* One model that uses every optional OSDI 0.4 item. It is an ABI transport oracle and not a
 * physical model: the tests know its closed-form values.
 * CAPABILITY_MODE: 0 complete, 1 negative delay, 2 finish request during setup,
 * 3 all nine Jacobian positions, of which the voltage of the last node selects a nonfinite one,
 * 4 report the complete input flag word through the first residual. */
#include "osdi_0_4.h"
#include <math.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

uint32_t OSDI_VERSION_MAJOR = 0, OSDI_VERSION_MINOR = 4;
uint32_t OSDI_NUM_DESCRIPTORS = 1, OSDI_DESCRIPTOR_SIZE = sizeof(OsdiDescriptor);
void (*osdi_log)(void *, const char *, uint32_t) = NULL;

uint32_t OSDI_LIM_TABLE_LEN = 1;
OsdiLimFunction OSDI_LIM_TABLE[] = {{"pnjlim", 2, NULL}};

#define NONE UINT32_MAX
uint32_t OSDI_ATTRIBUTES_LEN = 5;
OsdiAttribute OSDI_ATTRIBUTES[] = {
    {"abstol", ATTR_TYPE_REAL, {.real = 1e-12}},
    {"abstol", ATTR_TYPE_REAL, {.real = 1e-6}},
    {"units", ATTR_TYPE_STR, {.string = "V"}},
    {"abstol", ATTR_TYPE_REAL, {.real = 1e-9}},
    {"revision", ATTR_TYPE_INT, {.integer = 7}}
};
uint32_t OSDI_NATURES_LEN = 3;
OsdiNature OSDI_NATURES[] = {
    {"Current", NATREF_NONE, NONE, NONE, 2, 0, 1},
    {"Voltage", NATREF_NONE, NONE, NONE, NONE, 1, 2},
    {"Charge", NATREF_NATURE, 0, 0, NONE, 3, 0}
};
uint32_t OSDI_DISCIPLINES_LEN = 1;
OsdiDiscipline OSDI_DISCIPLINES[] = {{"electrical", 0, 1, DOMAIN_CONTINUOUS, 3, 1, 0, 1}};

typedef struct { double widths[2]; double offsets[3]; int32_t counts[2]; char *labels[2]; uint32_t given; } Model;
typedef struct {
    uint32_t map[3]; uint32_t state; double *resistive[6]; double *reactive;
    double f[2], q[2], limit_f[2], limit_q[2];
    double widths[2]; uint32_t given;
    double gm, vector[2], undefined; int32_t region; char *label;
    double delay, maximum_delay, g;
    double *wide_resistive[9], *wide_reactive[9]; int32_t fault;
} Instance;
#define OFFSET(member) ((uint32_t)offsetof(Instance, member))

static OsdiNode nodes[] = {
    {"a", "V", "A", OFFSET(f[0]), OFFSET(q[0]), OFFSET(limit_f[0]), OFFSET(limit_q[0]), false},
    {"c", "V", "A", OFFSET(f[1]), OFFSET(q[1]), OFFSET(limit_f[1]), OFFSET(limit_q[1]), false},
    {"delayed", "V", "V", NONE, NONE, NONE, NONE, false}
};
static OsdiNatureRef unknown_natures[] = {{NATREF_DISCIPLINE_POTENTIAL, 0}, {NATREF_NATURE, 1}, {NATREF_NONE, NONE}};
static OsdiNatureRef residual_natures[] = {{NATREF_DISCIPLINE_FLOW, 0}, {NATREF_NATURE, 0}, {NATREF_NONE, NONE}};
#if CAPABILITY_MODE == 3
#define WIDE(row, column) {{row, column}, OFFSET(wide_reactive[3 * row + column]), JACOBIAN_ENTRY_RESIST | JACOBIAN_ENTRY_REACT}
static OsdiJacobianEntry wide_entries[] = {
    WIDE(0, 0), WIDE(0, 1), WIDE(0, 2), WIDE(1, 0), WIDE(1, 1), WIDE(1, 2), WIDE(2, 0), WIDE(2, 1), WIDE(2, 2)
};
/* Voltages 1 to 9 select a conductance, and 11 to 19 a capacitance. Negative ones give infinity. */
static void load_wide(double *const *destination, int32_t fault) {
    for (int32_t i = 0; i < 9; ++i) *destination[i] += i + 1 == abs(fault) ? (fault < 0 ? INFINITY : NAN) : 1e300 * (i + 1);
}
#else
/* The position (0, 0) occurs twice, and only one contribution is constant. */
static OsdiJacobianEntry entries[] = {
    {{0, 0}, OFFSET(reactive), JACOBIAN_ENTRY_RESIST | JACOBIAN_ENTRY_REACT | JACOBIAN_ENTRY_REACT_CONST},
    {{0, 1}, NONE, JACOBIAN_ENTRY_RESIST | JACOBIAN_ENTRY_REACT_CONST},
    {{1, 0}, NONE, JACOBIAN_ENTRY_RESIST | JACOBIAN_ENTRY_REACT_CONST},
    {{1, 1}, NONE, JACOBIAN_ENTRY_RESIST | JACOBIAN_ENTRY_REACT_CONST},
    {{0, 2}, NONE, JACOBIAN_ENTRY_RESIST | JACOBIAN_ENTRY_RESIST_CONST | JACOBIAN_ENTRY_REACT_CONST},
    {{0, 0}, NONE, JACOBIAN_ENTRY_RESIST | JACOBIAN_ENTRY_RESIST_CONST | JACOBIAN_ENTRY_REACT_CONST}
};
#endif
static OsdiNodePair inputs[] = {{0, 1}, {2, NONE}};
static OsdiAbsDelayInfo delays[] = {{0, 1, 2, OFFSET(delay), OFFSET(maximum_delay)}};
static OsdiNoiseSource noise[] = {{"thermal", {0, 1}}, {"flicker", {0, 1}}, {"table", {0, NONE}}};
static uint32_t noise_types[] = {NOISE_TYPE_WHITE, NOISE_TYPE_FLICKER, NOISE_TYPE_TABLE};
static char *widths[] = {"widths"}, *offsets[] = {"offsets", "shift"}, *counts[] = {"counts"}, *labels[] = {"labels"};
static char *gm[] = {"gm", "transconductance"}, *region[] = {"region"}, *label[] = {"label"}, *vector[] = {"vector"},
    *undefined[] = {"undefined"};
static OsdiParamOpvar parameters[] = {
    {widths, 0, "Instance array", "m", PARA_TY_REAL | PARA_KIND_INST, 2},
    {offsets, 1, "Residual offsets", "A", PARA_TY_REAL | PARA_KIND_MODEL, 3},
    {counts, 0, "Integer array", "", PARA_TY_INT | PARA_KIND_MODEL, 2},
    {labels, 0, "String array", "", PARA_TY_STR | PARA_KIND_MODEL, 2},
    {gm, 1, "Slope", "S", PARA_TY_REAL | PARA_KIND_OPVAR, 0},
    {region, 0, "Region", "", PARA_TY_INT | PARA_KIND_OPVAR, 0},
    {label, 0, "Label", "", PARA_TY_STR | PARA_KIND_OPVAR, 0},
    {vector, 0, "Vector", "V", PARA_TY_REAL | PARA_KIND_OPVAR, 2},
    {undefined, 0, "Undefined ratio", "", PARA_TY_REAL | PARA_KIND_OPVAR, 0}
};
static void *access_value(void *instance_, void *model_, uint32_t id, uint32_t flags) {
    Instance *instance = instance_; Model *model = model_;
    int own = (flags & ACCESS_FLAG_INSTANCE) != 0;
    if ((flags & ACCESS_FLAG_SET) && id < 4) { if (own) instance->given |= 1u << id; else model->given |= 1u << id; }
    switch (id) {
    case 0: return own ? instance->widths : model->widths;
    case 1: return model->offsets;
    case 2: return model->counts;
    case 3: return model->labels;
    case 4: return &instance->gm;
    case 5: return &instance->region;
    case 6: return &instance->label;
    case 7: return instance->vector;
    case 8: return &instance->undefined;
    default: return NULL;
    }
}
static uint32_t given_model(void *model, uint32_t id) { return ((Model *)model)->given >> id & 1; }
static uint32_t given_instance(void *instance, uint32_t id) { return ((Instance *)instance)->given >> id & 1; }
static void setup_model(void *handle, void *model_, OsdiSimParas *paras, OsdiInitInfo *result) {
    (void)handle; (void)paras;
    Model *model = model_;
    if (!(model->given & 8)) { model->labels[0] = "first"; model->labels[1] = "second"; }
    *result = (OsdiInitInfo){.flags = CAPABILITY_MODE == 2 ? EVAL_RET_FLAG_FINISH : 0};
}
static void setup_instance(void *handle, void *instance_, void *model_, double temperature, uint32_t terminals,
                           OsdiSimParas *paras, OsdiInitInfo *result) {
    (void)handle; (void)temperature; (void)terminals; (void)paras;
    Instance *instance = instance_; Model *model = model_;
    if (!(instance->given & 1)) memcpy(instance->widths, model->widths, sizeof(instance->widths));
    *result = (OsdiInitInfo){0};
}
static uint32_t evaluate(void *handle, void *instance_, void *model_, OsdiSimInfo *info) {
    (void)handle;
    Instance *instance = instance_; Model *model = model_;
    double v = info->prev_solve[instance->map[0]] - info->prev_solve[instance->map[1]];
    double limited = v; uint32_t result = 0;
    if (info->flags & ENABLE_LIM) {
        double (*limit)(bool, bool *, double, double, double, double) = OSDI_LIM_TABLE[0].func_ptr;
        bool changed = false;
        limited = limit((info->flags & INIT_LIM) != 0, &changed, v, info->prev_state[instance->state], 0.025, 0.6);
        if (changed) result |= EVAL_RET_FLAG_LIM;
    }
    info->next_state[instance->state] = limited;
    double g = info->flags & ANALYSIS_NODESET ? 4 : 2, c = 3;
    double current = g * limited + info->prev_solve[instance->map[2]] + model->offsets[2] + model->counts[1] + instance->widths[1];
    instance->g = g; instance->fault = (int32_t)info->prev_solve[instance->map[2]];
    instance->f[0] = CAPABILITY_MODE == 4 ? (double)info->flags : current; instance->f[1] = -g * limited;
    instance->q[0] = c * limited; instance->q[1] = 0;
    if (info->flags & CALC_RESIST_LIM_RHS) { instance->limit_f[0] = g * (limited - v); instance->limit_f[1] = -g * (limited - v); }
    if (info->flags & CALC_REACT_LIM_RHS) { instance->limit_q[0] = c * (limited - v); instance->limit_q[1] = 0; }
    if (info->flags & CALC_OP) {
        instance->gm = g; instance->region = v > 0 ? 1 : -1; instance->label = model->labels[1];
        instance->vector[0] = v; instance->vector[1] = limited; instance->undefined = 0.0 / 0.0;
        /* Select exceptional observations without changing the circuit equations. */
        if (instance->fault == 71) instance->vector[1] = NAN;
        if (instance->fault == 72) instance->vector[1] = INFINITY;
        if (instance->fault == 73) instance->vector[1] = -INFINITY;
    }
    instance->delay = CAPABILITY_MODE == 1 ? -1e-9 : 1e-9 * (1 + fabs(v)); instance->maximum_delay = 5e-9;
    if (v > 10) result |= EVAL_RET_FLAG_FINISH;
    if (v < -10) result |= EVAL_RET_FLAG_STOP;
    return result;
}
static void load_jacobian(void *instance_, void *model) {
    (void)model; Instance *instance = instance_; double g = instance->g;
#if CAPABILITY_MODE == 3
    load_wide(instance->wide_resistive, instance->fault); return;
#endif
    *instance->resistive[0] += g - 0.5; *instance->resistive[1] -= g; *instance->resistive[2] -= g;
    *instance->resistive[3] += g; *instance->resistive[4] += 1; *instance->resistive[5] += 0.5;
}
static void load_reactive(void *instance_, void *model, double alpha) {
    (void)model; Instance *instance = instance_;
#if CAPABILITY_MODE == 3
    int32_t fault = instance->fault;
    load_wide(instance->wide_reactive, fault > 10 ? fault - 10 : fault < -10 ? fault + 10 : 0); return;
#endif
    *instance->reactive += 3 * alpha;
}
static void load_noise(void *instance, void *model, double frequency, double *destination) {
    (void)instance; (void)model;
    destination[0] = -4e-21; destination[1] = 1e-12 / pow(frequency, 1.25); destination[2] = 1 / (1 + frequency);
}
static void noise_parameters(void *instance, void *model, double *power, double *exponent) {
    (void)model;
    int fault = ((Instance *)instance)->fault;
    power[0] = -4e-21; exponent[0] = 0;
    power[1] = fault == 81 ? NAN : 1e-12;
    exponent[1] = fault == 82 ? INFINITY : 1.25;
    /* Table slots have no law and must not participate in the finite check. */
    power[2] = NAN; exponent[2] = NAN;
}
/* The coverage table marks the callbacks below as derived. The SDK must never call them. */
static void residual(void *instance, void *model, double *destination) { (void)instance; (void)model; (void)destination; abort(); }
static void rhs(void *instance, void *model, double *destination, double *previous) {
    (void)instance; (void)model; (void)destination; (void)previous; abort();
}
static void rhs_transient(void *instance, void *model, double *destination, double *previous, double alpha) {
    (void)instance; (void)model; (void)destination; (void)previous; (void)alpha; abort();
}
static void jacobian_transient(void *instance, void *model, double alpha) { (void)instance; (void)model; (void)alpha; abort(); }
static void jacobian_offset(void *instance, void *model, size_t offset) { (void)instance; (void)model; (void)offset; abort(); }

OsdiDescriptor OSDI_DESCRIPTORS[] = {{
    .name = "capability", .num_nodes = 3, .num_terminals = 2, .nodes = nodes,
#if CAPABILITY_MODE == 3
    .num_jacobian_entries = 9, .jacobian_entries = wide_entries, .jacobian_ptr_resist_offset = OFFSET(wide_resistive),
    .num_resistive_jacobian_entries = 9, .num_reactive_jacobian_entries = 9,
#else
    .num_jacobian_entries = 6, .jacobian_entries = entries, .jacobian_ptr_resist_offset = OFFSET(resistive),
    .num_resistive_jacobian_entries = 6, .num_reactive_jacobian_entries = 1,
#endif
    .num_noise_src = 3, .noise_sources = noise,
    .num_params = 4, .num_instance_params = 1, .num_opvars = 5, .param_opvar = parameters,
    .node_mapping_offset = OFFSET(map), .num_states = 1,
    .state_idx_off = OFFSET(state), .bound_step_offset = NONE, .instance_size = sizeof(Instance), .model_size = sizeof(Model),
    .access = access_value, .setup_model = setup_model, .setup_instance = setup_instance, .eval = evaluate,
    .load_noise = load_noise, .load_residual_resist = residual, .load_residual_react = residual,
    .load_limit_rhs_resist = residual, .load_limit_rhs_react = residual, .load_spice_rhs_dc = rhs,
    .load_spice_rhs_tran = rhs_transient, .load_jacobian_resist = load_jacobian, .load_jacobian_react = load_reactive,
    .load_jacobian_tran = jacobian_transient, .given_flag_model = given_model, .given_flag_instance = given_instance,
    .write_jacobian_array_resist = residual, .write_jacobian_array_react = residual,
    .num_inputs = 2, .inputs = inputs,
    .load_jacobian_with_offset_resist = jacobian_offset, .load_jacobian_with_offset_react = jacobian_offset,
    .unknown_nature = unknown_natures, .residual_nature = residual_natures, .noise_source_type = noise_types,
    .load_noise_params = noise_parameters, .absdelay_count = 1, .absdelay_info = delays
}};
