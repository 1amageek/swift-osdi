#ifndef CS_OSDI_H
#define CS_OSDI_H

#include <stdint.h>
#if __has_include(<ptrcheck.h>)
#include <ptrcheck.h>
#define CS_OSDI_COUNTED_BY(n) __counted_by(n)
#else
#define CS_OSDI_COUNTED_BY(n)
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct cs_osdi_library cs_osdi_library;

enum {
    CS_OSDI_SUCCESS = 0,
    CS_OSDI_UNSUPPORTED_HOST = 1,
    CS_OSDI_WRONG_ARCHITECTURE = 2,
    CS_OSDI_OPEN_FAILED = 3,
    CS_OSDI_MISSING_SYMBOL = 4,
    CS_OSDI_INCOMPATIBLE_ABI = 5,
    CS_OSDI_MALFORMED_DESCRIPTOR = 6,
    CS_OSDI_RESOURCE_LIMIT = 7,
    CS_OSDI_ALLOCATION_FAILED = 8,
    CS_OSDI_CLOSE_FAILED = 9,
    CS_OSDI_INVALID_ARGUMENT = 10,
    CS_OSDI_DESCRIPTOR_INDEX_OUT_OF_RANGE = 11,
    CS_OSDI_UNSUPPORTED_FEATURE = 12,
    CS_OSDI_PARAMETER_NOT_FOUND = 13,
    CS_OSDI_PARAMETER_TYPE_MISMATCH = 14,
    CS_OSDI_PARAMETER_SCOPE_MISMATCH = 15,
    CS_OSDI_SETUP_FAILED = 16,
    CS_OSDI_EVALUATION_FAILED = 17,
    CS_OSDI_NONFINITE_INPUT = 18,
    CS_OSDI_NONFINITE_OUTPUT = 19,
    CS_OSDI_DIAGNOSTIC_LIMIT = 20,
    CS_OSDI_AMBIGUOUS_PARAMETER = 21,
    CS_OSDI_LIMIT_FUNCTION_UNAVAILABLE = 22,
    CS_OSDI_LIMIT_FUNCTION_CONFLICT = 23,
    CS_OSDI_NOT_REQUESTED = 24,
    CS_OSDI_DELAY_HISTORY_REQUIRED = 25
};

typedef struct cs_osdi_limits {
    uint32_t maximum_descriptors;
    uint64_t maximum_metadata_bytes;
    /* Per-descriptor model+instance bytes plus advertised resistive/reactive
     * double-array capacities; inspection does not allocate these buffers. */
    uint64_t maximum_storage_bytes;
} cs_osdi_limits;

typedef struct cs_osdi_error {
    int32_t code;
    uint32_t descriptor_index;
    char field[80];
    char detail[256];
    char cleanup_detail[256];
    uint32_t model_flags;
    uint32_t setup_error_count;
    uint32_t setup_error_code;
    uint32_t setup_parameter_id;
} cs_osdi_error;

/* Borrowed names remain valid until the owning library closes successfully. */
typedef struct cs_osdi_descriptor_info_record {
    const char *name;
    uint64_t name_length;
    uint32_t nodes;
    uint32_t terminals;
    uint32_t jacobian_entries;
    uint32_t states;
    uint32_t collapsible;
    uint32_t parameters;
    uint32_t instance_parameters;
    uint32_t opvars;
    uint32_t noise_sources;
    uint32_t inputs;
    uint32_t delays;
    uint64_t instance_bytes;
    uint64_t model_bytes;
} cs_osdi_descriptor_info_record;

typedef struct cs_osdi_string_view { const char *data; uint64_t length; } cs_osdi_string_view;
/* A limit function has C linkage and exactly this fixed signature:
 *   double f(_Bool initialize, _Bool *limited, double new_value, double old_value,
 *            double argument_1, ..., double argument_N)
 * It must be pure, and its address must stay valid for the lifetime of the process. */
typedef struct cs_osdi_limit_function {
    cs_osdi_string_view name;
    uint32_t argument_count; /* N: excludes the four leading parameters. */
    const void *address;
} cs_osdi_limit_function;
/* The SPICE3F5 functions pnjlim(vt, vcrit), fetlim(vto) and limvds(). */
const cs_osdi_limit_function *cs_osdi_spice3_limit_functions(uint32_t *out_count);

/* With functions, every entry of the limit table of the image gets its function before
 * the owner is published. A table that already has other functions is a conflict.
 * Without functions the table is not touched, and limiting requests fail.
 * Ordinary failures leave out_library NULL. Failed cleanup returns CLOSE_FAILED and
 * a cleanup-only owner; error retains the primary cause and cleanup_detail.
 * Native initializers run only after host inspection. */
int32_t cs_osdi_open(const char *path, const cs_osdi_limits *limits,
                     const cs_osdi_limit_function *functions, uint32_t function_count,
                     cs_osdi_library **out_library, cs_osdi_error *error);
/* Close failure retains the owner and its borrowed data for an explicit retry. */
int32_t cs_osdi_close(cs_osdi_library *library, cs_osdi_error *error);
uint32_t cs_osdi_descriptor_count(const cs_osdi_library *library);
uint64_t cs_osdi_descriptor_stride(const cs_osdi_library *library);

typedef struct cs_osdi_limit_function_info { cs_osdi_string_view name; uint32_t argument_count; } cs_osdi_limit_function_info;
typedef struct cs_osdi_nature_record {
    cs_osdi_string_view name;
    uint32_t parent_kind; /* Nature-reference kind; 0 is none. */
    uint32_t parent;
    uint32_t derivative; /* Nature index or UINT32_MAX. */
    uint32_t integral;   /* Nature index or UINT32_MAX. */
    uint32_t attribute_start;
    uint32_t attribute_count;
} cs_osdi_nature_record;
/* The attributes follow each other: flow, potential, user. */
typedef struct cs_osdi_discipline_record {
    cs_osdi_string_view name;
    uint32_t flow;      /* Nature index or UINT32_MAX. */
    uint32_t potential; /* Nature index or UINT32_MAX. */
    uint32_t domain;    /* 0 not given, 1 discrete, 2 continuous. */
    uint32_t attribute_start;
    uint32_t flow_attribute_count;
    uint32_t potential_attribute_count;
    uint32_t user_attribute_count;
} cs_osdi_discipline_record;
typedef struct cs_osdi_library_tables {
    uint32_t limit_functions;
    uint32_t natures;
    uint32_t disciplines;
    uint32_t attributes;
} cs_osdi_library_tables;
int32_t cs_osdi_descriptor_info(const cs_osdi_library *library, uint32_t index,
                               cs_osdi_descriptor_info_record *out_info,
                               cs_osdi_error *error);
/* Zero bytes, an unrepresentable size, or allocation failure returns NULL. */
void *cs_osdi_allocate_zeroed(uint64_t bytes);
void cs_osdi_free(void *storage);


/* S2 point evaluation uses the pinned native model; it provides no solver. */
typedef struct cs_osdi_evaluator cs_osdi_evaluator;
typedef struct cs_osdi_value {
    uint32_t value_type; /* 0 real, 1 int32, 2 string */
    double real_value;
    int32_t integer_value;
    cs_osdi_string_view string_value;
} cs_osdi_value;
/* Library facts stay valid until the owner closes. */
void cs_osdi_library_tables_info(const cs_osdi_library *library, cs_osdi_library_tables *out_tables);
int32_t cs_osdi_limit_function_at(const cs_osdi_library *library, uint32_t index,
                                 cs_osdi_limit_function_info *out_info, cs_osdi_error *error);
int32_t cs_osdi_nature_at(const cs_osdi_library *library, uint32_t index,
                          cs_osdi_nature_record *out_nature, cs_osdi_error *error);
int32_t cs_osdi_discipline_at(const cs_osdi_library *library, uint32_t index,
                              cs_osdi_discipline_record *out_discipline, cs_osdi_error *error);
int32_t cs_osdi_attribute_at(const cs_osdi_library *library, uint32_t index,
                             cs_osdi_string_view *out_name, cs_osdi_value *out_value, cs_osdi_error *error);
typedef struct cs_osdi_parameter_assignment {
    cs_osdi_string_view name;
    uint32_t scope; /* 0 model/default, 1 instance override */
    /* Zero assigns a scalar from the one value; N assigns an array of length N. */
    uint32_t element_count;
    const cs_osdi_value *values;
} cs_osdi_parameter_assignment;
typedef struct cs_osdi_simulation_parameter {
    cs_osdi_string_view name;
    cs_osdi_value value; /* Only real or string is admitted. */
} cs_osdi_simulation_parameter;
typedef struct cs_osdi_evaluation_limits {
    uint64_t maximum_workspace_bytes;
    uint32_t maximum_diagnostic_count;
    uint64_t maximum_diagnostic_bytes;
    uint64_t maximum_string_bytes;
} cs_osdi_evaluation_limits;
typedef struct cs_osdi_prepare_options {
    double temperature_kelvin;
    uint32_t connected_terminal_count;
    const cs_osdi_parameter_assignment *parameters;
    uint64_t parameter_count;
    const cs_osdi_simulation_parameter *simulation_parameters;
    uint64_t simulation_parameter_count;
    uint32_t supplies_delay_history; /* The caller owns the delay rows and their history. */
    cs_osdi_evaluation_limits limits;
} cs_osdi_prepare_options;
typedef struct cs_osdi_node_info_record {
    cs_osdi_string_view name;
    cs_osdi_string_view units;
    cs_osdi_string_view residual_units;
    uint32_t is_flow;
    uint32_t unknown_nature_kind;
    uint32_t unknown_nature_index;
    uint32_t residual_nature_kind;
    uint32_t residual_nature_index;
    uint32_t has_reactive_residual;
} cs_osdi_node_info_record;
typedef struct cs_osdi_parameter_info_record {
    cs_osdi_string_view name;
    cs_osdi_string_view description;
    cs_osdi_string_view units;
    uint32_t value_type;
    uint32_t array_length;
    uint32_t kind; /* 0 model, 1 instance, 2 operating point */
    uint32_t alias_count; /* Excludes the canonical name. */
} cs_osdi_parameter_info_record;
typedef struct cs_osdi_diagnostic {
    uint32_t level; /* Native level and LOG_FMT_ERR bit are retained. */
    cs_osdi_string_view message;
} cs_osdi_diagnostic;
/* One position of the prepared Jacobian: raw equation node and raw unknown node. */
typedef struct cs_osdi_jacobian_position {
    uint32_t equation_node;
    uint32_t unknown_node;
    /* OSDI flags: 1 resistive constant, 2 reactive constant, 4 resistive, 8 reactive. */
    uint32_t structure;
} cs_osdi_jacobian_position;
typedef struct cs_osdi_evaluator_info_record {
    uint32_t node_count;
    uint32_t active_unknown_count;
    uint32_t state_count;
    const uint32_t *collapse_map; /* Dense active index or UINT32_MAX ground. */
    uint32_t diagnostic_count;
    const cs_osdi_diagnostic *diagnostics;
    uint32_t jacobian_count;
    const cs_osdi_jacobian_position *jacobian; /* Unique, in ascending row-major order. */
    uint32_t model_flags; /* Finish or stop requests of the setup. */
} cs_osdi_evaluator_info_record;
/* A pair of raw nodes; the second is UINT32_MAX for ground. */
typedef struct cs_osdi_node_pair { uint32_t positive; uint32_t negative; } cs_osdi_node_pair;
typedef struct cs_osdi_delay_info {
    cs_osdi_node_pair input;
    uint32_t output_node; /* The caller stamps this row. */
    uint32_t has_maximum;
} cs_osdi_delay_info;
typedef struct cs_osdi_delay_value { double delay; double maximum; } cs_osdi_delay_value;
/* Stable mode numbers: DC=0, AC=1, transient=2, transient IC=3, noise=4. */
typedef struct cs_osdi_evaluation_context {
    uint32_t mode;
    double time_seconds;
    double noise_frequency_hz; /* Required only for noise; zero otherwise. */
    uint32_t limiting; /* 0 disabled, 1 initializing, 2 enabled. */
    uint32_t operating_point; /* 1 calculates the operating-point values. */
    uint32_t nodeset; /* 1 adds the nodeset condition to mode 0 or 3. */
} cs_osdi_evaluation_context;
typedef struct cs_osdi_noise_source_info_record {
    cs_osdi_string_view name;
    uint32_t kind;
    uint32_t positive_node;
    uint32_t negative_node; /* UINT32_MAX ground. */
} cs_osdi_noise_source_info_record;
typedef struct cs_osdi_result_view {
    uint32_t node_count;
    uint32_t active_unknown_count;
    uint32_t state_count;
    const double *f;
    const double *q;
    const double *next_state;
    uint32_t noise_count;
    const double *noise_densities;
    uint32_t has_maximum_timestep;
    double maximum_timestep;
    uint32_t model_flags; /* Limited, finish or stop. Every other flag is a failure. */
    uint32_t diagnostic_count;
    const cs_osdi_diagnostic *diagnostics;
    const double *limit_f; /* One value for each node; NULL while limiting is disabled. */
    const double *limit_q;
    uint32_t delay_count;
    const cs_osdi_delay_value *delays;
    uint32_t jacobian_count;
    const double *jacobian_g; /* One value for each prepared position. */
    const double *jacobian_c;
} cs_osdi_result_view;

int32_t cs_osdi_node_info(const cs_osdi_library *library, uint32_t descriptor,
                          uint32_t node, cs_osdi_node_info_record *out_info, cs_osdi_error *error);
int32_t cs_osdi_parameter_info(const cs_osdi_library *library, uint32_t descriptor,
                               uint32_t parameter, cs_osdi_parameter_info_record *out_info, cs_osdi_error *error);
int32_t cs_osdi_parameter_alias(const cs_osdi_library *library, uint32_t descriptor,
                                uint32_t parameter, uint32_t alias, cs_osdi_string_view *out_alias,
                                cs_osdi_error *error);
/* The caller's library lease must outlive the evaluator. Several evaluators can share
 * one library. Calls on different evaluators can run at the same time; the caller
 * serializes calls on one evaluator. All inputs are borrowed only for this call;
 * prepared string/simulation values are copied. */
int32_t cs_osdi_prepare(cs_osdi_library *library, uint32_t descriptor,
                        const cs_osdi_prepare_options *options,
                        cs_osdi_evaluator **out_evaluator, cs_osdi_error *error);
int32_t cs_osdi_evaluator_info(const cs_osdi_evaluator *evaluator,
                              cs_osdi_evaluator_info_record *out_info, cs_osdi_error *error);
int32_t cs_osdi_evaluator_parameter(cs_osdi_evaluator *evaluator, uint32_t parameter,
                                   uint32_t scope, uint32_t element, cs_osdi_value *out_value,
                                   uint32_t *out_model_given, uint32_t *out_instance_given,
                                   cs_osdi_error *error);
/* The immutable catalog selects the field. Instance values exist only for instance parameters.
 * The caller owns count initialized rows for this call and discards all of them on failure. */
typedef struct cs_osdi_numeric_scalar {
    double real_value;
    int32_t integer_value;
    uint32_t given;
} cs_osdi_numeric_scalar;
typedef struct cs_osdi_numeric_pair {
    cs_osdi_numeric_scalar model;
    cs_osdi_numeric_scalar instance;
} cs_osdi_numeric_pair;
int32_t cs_osdi_evaluator_numeric_parameters(cs_osdi_evaluator *evaluator,
                                            uint32_t first, uint32_t count,
                                            cs_osdi_numeric_pair *CS_OSDI_COUNTED_BY(count) rows,
                                            cs_osdi_error *error);
#undef CS_OSDI_COUNTED_BY
/* Reads one value of the latest evaluation, which must have calculated the
 * operating point. `variable` counts from the first operating-point value. */
int32_t cs_osdi_evaluator_operating_point(cs_osdi_evaluator *evaluator, uint32_t variable,
                                         uint32_t element, cs_osdi_value *out_value, cs_osdi_error *error);
/* Reads power and exponent of a white or flicker source after a noise evaluation. */
int32_t cs_osdi_evaluator_noise_parameters(cs_osdi_evaluator *evaluator, uint32_t source,
                                          double *out_power, double *out_exponent, cs_osdi_error *error);
/* Always loads F, Q, G and C. Views expire on the next evaluation or destruction.
 * Failure clears the output view and initializes error. Success does not write error. */
int32_t cs_osdi_evaluate_context(cs_osdi_evaluator *evaluator,
                                const cs_osdi_evaluation_context *context,
                                const double *active_values, uint64_t active_count,
                                const double *previous_state, uint64_t state_count,
                                cs_osdi_result_view *out_result, cs_osdi_error *error);
int32_t cs_osdi_noise_source_info(const cs_osdi_library *library, uint32_t descriptor,
                                 uint32_t source, cs_osdi_noise_source_info_record *out_info,
                                 cs_osdi_error *error);
int32_t cs_osdi_input_info(const cs_osdi_library *library, uint32_t descriptor,
                           uint32_t input, cs_osdi_node_pair *out_pair, cs_osdi_error *error);
int32_t cs_osdi_delay_info_at(const cs_osdi_library *library, uint32_t descriptor,
                              uint32_t delay, cs_osdi_delay_info *out_info, cs_osdi_error *error);
void cs_osdi_evaluator_destroy(cs_osdi_evaluator *evaluator);

#ifdef __cplusplus
}
#endif
#include "OSDICompilerPrecision.h"
#include "OSDIPrecisionProcess.h"
#endif
