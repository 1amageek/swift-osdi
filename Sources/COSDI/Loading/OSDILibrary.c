#include "COSDI.h"
#include "OSDICompilerPrecision.h"
#include "../ABI/osdi_0_4.h"
#include <errno.h>
#include <limits.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

#if defined(__APPLE__) && defined(__aarch64__)
#include <dlfcn.h>
#include <fcntl.h>
#include <pthread.h>
#include <mach-o/loader.h>
#include <mach-o/fat.h>
#include <sys/stat.h>
#include <unistd.h>
#endif

struct cs_osdi_library {
    void *handle;
    const unsigned char *descriptors;
    uint32_t count;
    uint64_t stride;
    cs_osdi_descriptor_info_record *information;
    int validated;
    OsdiLimFunction *limit_table;
    int limit_functions_supplied;
    cs_osdi_library_tables tables;
    const OsdiNature *natures;
    const OsdiDiscipline *disciplines;
    const OsdiAttribute *attributes;
};

typedef struct cs_validation {
    uint64_t remaining;
    uint64_t maximum_storage;
    uint32_t index;
    cs_osdi_error *error;
} cs_validation;

static __attribute__((cold)) int32_t failure(cs_osdi_error *error, int32_t code, uint32_t index,
                       const char *field, const char *format, ...) {
    if (error) {
        memset(error, 0, sizeof(*error));
        error->code = code;
        error->descriptor_index = index;
        snprintf(error->field, sizeof(error->field), "%s", field);
        va_list args;
        va_start(args, format);
        vsnprintf(error->detail, sizeof(error->detail), format, args);
        va_end(args);
    }
    return code;
}

static int32_t malformed(cs_validation *v, const char *field, const char *detail) {
    return failure(v->error, CS_OSDI_MALFORMED_DESCRIPTOR, v->index, field, "%s", detail);
}

static int32_t consume(cs_validation *v, uint64_t bytes, const char *field) {
    if (bytes > v->remaining || bytes > SIZE_MAX)
        return failure(v->error, CS_OSDI_RESOURCE_LIMIT, v->index, field, "Metadata budget exceeded");
    v->remaining -= bytes;
    return CS_OSDI_SUCCESS;
}

static int32_t table(cs_validation *v, const void *pointer, uint64_t count,
                     uint64_t size, size_t alignment, const char *field) {
    if (count > UINT64_MAX / size)
        return failure(v->error, CS_OSDI_RESOURCE_LIMIT, v->index, field, "Table size overflow");
    uint64_t bytes = count * size;
    if (bytes && (!pointer || (uintptr_t)pointer % alignment))
        return malformed(v, field, "Required table is null or misaligned");
    if (pointer && bytes > UINTPTR_MAX - (uintptr_t)pointer)
        return malformed(v, field, "Table address overflow");
    return consume(v, bytes, field);
}

/* Keep the remaining budget in the descriptor loop across consecutive
 * name, description and unit checks. Format errors on the cold path. */
static inline __attribute__((always_inline))
int32_t text(cs_validation *v, const char *string, const char *field, uint64_t *length) {
    if (!string) return malformed(v, field, "Required string is null");
    uint64_t bound = v->remaining;
    if (bound > SIZE_MAX) bound = SIZE_MAX;
    if (bound > UINTPTR_MAX - (uintptr_t)string) bound = UINTPTR_MAX - (uintptr_t)string;
    /* The live image owns this prefix. A length below bound leaves room
     * for the terminator, so the charge cannot wrap or exceed remaining. */
    size_t used = strnlen(string, (size_t)bound);
    if (used == bound) return failure(v->error, CS_OSDI_RESOURCE_LIMIT, v->index, field,
                                       "String is not terminated within the metadata budget");
    if (length) *length = used;
    v->remaining -= used + 1;
    return CS_OSDI_SUCCESS;
}

static int32_t span(cs_validation *v, uint32_t offset, uint64_t count, uint64_t size,
                    size_t alignment, uint32_t storage, int optional, const char *field) {
    if (offset == UINT32_MAX) {
        if (optional) return CS_OSDI_SUCCESS;
        return malformed(v, field, "Required offset uses the absent sentinel");
    }
    if (count > UINT64_MAX / size || offset > storage || count * size > (uint64_t)storage - offset)
        return malformed(v, field, "Instance span exceeds storage");
    if (offset % alignment) return malformed(v, field, "Instance offset is misaligned");
    return CS_OSDI_SUCCESS;
}

static int node_pair(OsdiNodePair pair, uint32_t nodes, int ground_second) {
    return pair.node_1 < nodes && (pair.node_2 < nodes || (ground_second && pair.node_2 == UINT32_MAX));
}

#define CHECK(call) do { int32_t status = (call); if (status) return status; } while (0)
#define TABLE(field, count, type) CHECK(table(v, d->field, count, sizeof(type), _Alignof(type), #field))
#define SPAN(field, count, type, optional) CHECK(span(v, d->field, count, sizeof(type), _Alignof(type), d->instance_size, optional, #field))
#define CALLBACK(field) do { if (!d->field) return malformed(v, #field, "Required callback is null"); } while (0)

static int valid_nature_reference(OsdiNatureRef reference, const cs_osdi_library_tables *tables) {
    switch (reference.ref_type) {
    case NATREF_NONE: return 1;
    case NATREF_NATURE: return reference.index < tables->natures;
    case NATREF_DISCIPLINE_FLOW:
    case NATREF_DISCIPLINE_POTENTIAL: return reference.index < tables->disciplines;
    default: return 0;
    }
}

static int32_t validate_descriptor(cs_validation *v, const OsdiDescriptor *d,
                                    const cs_osdi_library_tables *tables,
                                    cs_osdi_descriptor_info_record *info) {
    if (d->num_terminals > d->num_nodes || d->num_instance_params > d->num_params)
        return malformed(v, "counts", "Terminal or instance-parameter count exceeds its parent count");
    if ((uint64_t)d->instance_size + d->model_size > v->maximum_storage)
        return failure(v->error, CS_OSDI_RESOURCE_LIMIT, v->index, "storage", "Combined model and instance storage exceeds budget");
    CHECK(text(v, d->name, "name", &info->name_length));
    if (!info->name_length) return malformed(v, "name", "Model name is empty");
    TABLE(nodes, d->num_nodes, OsdiNode);
    TABLE(jacobian_entries, d->num_jacobian_entries, OsdiJacobianEntry);
    TABLE(collapsible, d->num_collapsible, OsdiNodePair);
    TABLE(noise_sources, d->num_noise_src, OsdiNoiseSource);
    TABLE(param_opvar, (uint64_t)d->num_params + d->num_opvars, OsdiParamOpvar);
    TABLE(inputs, d->num_inputs, OsdiNodePair);
    TABLE(unknown_nature, d->num_nodes, OsdiNatureRef);
    TABLE(residual_nature, d->num_nodes, OsdiNatureRef);
    TABLE(noise_source_type, d->num_noise_src, uint32_t);
    TABLE(absdelay_info, d->absdelay_count, OsdiAbsDelayInfo);
    SPAN(node_mapping_offset, d->num_nodes, uint32_t, 0);
    SPAN(jacobian_ptr_resist_offset, d->num_jacobian_entries, double *, 0);
    SPAN(collapsed_offset, d->num_collapsible, bool, 0);
    SPAN(state_idx_off, d->num_states, uint32_t, 0);
    SPAN(bound_step_offset, 1, double, 1);
    CALLBACK(access); CALLBACK(setup_model); CALLBACK(setup_instance); CALLBACK(eval);
    CALLBACK(load_noise); CALLBACK(load_residual_resist); CALLBACK(load_residual_react);
    CALLBACK(load_limit_rhs_resist); CALLBACK(load_limit_rhs_react);
    CALLBACK(load_spice_rhs_dc); CALLBACK(load_spice_rhs_tran);
    CALLBACK(load_jacobian_resist); CALLBACK(load_jacobian_react); CALLBACK(load_jacobian_tran);
    CALLBACK(given_flag_model); CALLBACK(given_flag_instance);
    CALLBACK(write_jacobian_array_resist); CALLBACK(write_jacobian_array_react);
    CALLBACK(load_jacobian_with_offset_resist); CALLBACK(load_jacobian_with_offset_react);
    CALLBACK(load_noise_params);
    for (uint32_t i = 0; i < d->num_nodes; ++i) {
        const OsdiNode *node = d->nodes + i;
        CHECK(text(v, node->name, "nodes.name", NULL));
        CHECK(text(v, node->units, "nodes.units", NULL));
        CHECK(text(v, node->residual_units, "nodes.residual_units", NULL));
        CHECK(span(v, node->resist_residual_off, 1, sizeof(double), _Alignof(double), d->instance_size, 1, "nodes.resist_residual_off"));
        CHECK(span(v, node->react_residual_off, 1, sizeof(double), _Alignof(double), d->instance_size, 1, "nodes.react_residual_off"));
        CHECK(span(v, node->resist_limit_rhs_off, 1, sizeof(double), _Alignof(double), d->instance_size, 1, "nodes.resist_limit_rhs_off"));
        CHECK(span(v, node->react_limit_rhs_off, 1, sizeof(double), _Alignof(double), d->instance_size, 1, "nodes.react_limit_rhs_off"));
        if (!valid_nature_reference(d->unknown_nature[i], tables) || !valid_nature_reference(d->residual_nature[i], tables))
            return malformed(v, "nature", "Nature reference has no description");
    }
    uint32_t resistive = 0, reactive = 0;
    for (uint32_t i = 0; i < d->num_jacobian_entries; ++i) {
        const OsdiJacobianEntry *entry = d->jacobian_entries + i;
        if (!node_pair(entry->nodes, d->num_nodes, 0)) return malformed(v, "jacobian_entries.nodes", "Jacobian node index is out of range");
        if (entry->flags & ~UINT32_C(15)) return malformed(v, "jacobian_entries.flags", "Unknown Jacobian flag");
        resistive += !!(entry->flags & JACOBIAN_ENTRY_RESIST);
        reactive += !!(entry->flags & JACOBIAN_ENTRY_REACT);
        CHECK(span(v, entry->react_ptr_off, 1, sizeof(double *), _Alignof(double *), d->instance_size,
                   !(entry->flags & JACOBIAN_ENTRY_REACT), "jacobian_entries.react_ptr_off"));
    }
    // Exported array capacities can retain entries eliminated after the generator counted them.
    if (resistive > d->num_resistive_jacobian_entries || reactive > d->num_reactive_jacobian_entries)
        return malformed(v, "jacobian_counts", "Jacobian capacity does not cover active entries");
    uint64_t capacity_budget = v->maximum_storage - ((uint64_t)d->instance_size + d->model_size);
    if (d->num_resistive_jacobian_entries > capacity_budget / sizeof(double))
        return failure(v->error, CS_OSDI_RESOURCE_LIMIT, v->index, "jacobian_counts", "Resistive Jacobian capacity exceeds storage budget");
    capacity_budget -= (uint64_t)d->num_resistive_jacobian_entries * sizeof(double);
    if (d->num_reactive_jacobian_entries > capacity_budget / sizeof(double))
        return failure(v->error, CS_OSDI_RESOURCE_LIMIT, v->index, "jacobian_counts", "Reactive Jacobian capacity exceeds storage budget");
    for (uint32_t i = 0; i < d->num_collapsible; ++i)
        if (!node_pair(d->collapsible[i], d->num_nodes, 1)) return malformed(v, "collapsible", "Collapse node index is out of range");
    for (uint32_t i = 0; i < d->num_inputs; ++i)
        if (!node_pair(d->inputs[i], d->num_nodes, 1)) return malformed(v, "inputs", "Input node index is out of range");
    for (uint32_t i = 0; i < d->num_noise_src; ++i) {
        CHECK(text(v, d->noise_sources[i].name, "noise_sources.name", NULL));
        if (!node_pair(d->noise_sources[i].nodes, d->num_nodes, 1)) return malformed(v, "noise_sources.nodes", "Noise node index is out of range");
        if (d->noise_source_type[i] > NOISE_TYPE_TABLE) return malformed(v, "noise_source_type", "Unknown noise-source type");
    }
    for (uint64_t i = 0, total = (uint64_t)d->num_params + d->num_opvars; i < total; ++i) {
        const OsdiParamOpvar *parameter = d->param_opvar + i;
        CHECK(table(v, parameter->name, (uint64_t)parameter->num_alias + 1, sizeof(char *), _Alignof(char *), "param_opvar.name"));
        for (uint64_t alias = 0; alias <= parameter->num_alias; ++alias)
            CHECK(text(v, parameter->name[alias], "param_opvar.name", NULL));
        CHECK(text(v, parameter->description, "param_opvar.description", NULL));
        CHECK(text(v, parameter->units, "param_opvar.units", NULL));
        uint32_t kind = parameter->flags >> 30;
        uint32_t expected = i < d->num_instance_params ? 1 : (i < d->num_params ? 0 : 2);
        if (kind != expected || (parameter->flags & PARA_TY_MASK) > PARA_TY_STR)
            return malformed(v, "param_opvar.flags", "Parameter kind or scalar type is invalid");
        uint64_t element = (parameter->flags & PARA_TY_MASK) == PARA_TY_INT ? sizeof(int32_t) : sizeof(double);
        if (parameter->len && (uint64_t)parameter->len * element > v->maximum_storage)
            return failure(v->error, CS_OSDI_RESOURCE_LIMIT, v->index, "param_opvar.len", "Parameter array exceeds storage budget");
    }
    for (uint32_t i = 0; i < d->absdelay_count; ++i) {
        const OsdiAbsDelayInfo *delay = d->absdelay_info + i;
        OsdiNodePair input = {delay->input_node_1, delay->input_node_2};
        if (!node_pair(input, d->num_nodes, 1) || delay->output_node >= d->num_nodes)
            return malformed(v, "absdelay_info.nodes", "Delay node index is out of range");
        CHECK(span(v, delay->delay_offset, 1, sizeof(double), _Alignof(double), d->instance_size, 0, "absdelay_info.delay_offset"));
        CHECK(span(v, delay->max_delay_offset, 1, sizeof(double), _Alignof(double), d->instance_size, 1, "absdelay_info.max_delay_offset"));
    }
    *info = (cs_osdi_descriptor_info_record){d->name, info->name_length, d->num_nodes, d->num_terminals,
        d->num_jacobian_entries, d->num_states, d->num_collapsible, d->num_params, d->num_instance_params,
        d->num_opvars, d->num_noise_src, d->num_inputs, d->absdelay_count, d->instance_size, d->model_size};
    return CS_OSDI_SUCCESS;
}

#if defined(__APPLE__) && defined(__aarch64__)
/* Reads an optional exported table. Both symbols or neither must exist. */
static int32_t exported_table(cs_validation *v, void *handle, const char *table_symbol, const char *length_symbol,
                              uint64_t size, size_t alignment, const void **out, uint32_t *count) {
    const void *entries = dlsym(handle, table_symbol);
    const uint32_t *length = dlsym(handle, length_symbol);
    *out = NULL; *count = 0;
    if (!entries && !length) return CS_OSDI_SUCCESS;
    if (!entries || !length || (uintptr_t)length % _Alignof(uint32_t))
        return malformed(v, table_symbol, "Table and length must be exported together");
    CHECK(table(v, entries, *length, size, alignment, table_symbol));
    *out = entries; *count = *length;
    return CS_OSDI_SUCCESS;
}

static int nature_index(uint32_t index, uint32_t count) { return index == UINT32_MAX || index < count; }
static int attribute_range(uint32_t start, uint64_t count, uint32_t total) {
    return !count || (uint64_t)start + count <= total;
}

static int32_t validate_tables(cs_validation *v, cs_osdi_library *library) {
#define EXPORTED(symbol, type, out, count) CHECK(exported_table(v, library->handle, symbol, symbol "_LEN", \
        sizeof(type), _Alignof(type), (const void **)(out), (count)))
    cs_osdi_library_tables *t = &library->tables;
    EXPORTED("OSDI_LIM_TABLE", OsdiLimFunction, &library->limit_table, &t->limit_functions);
    EXPORTED("OSDI_NATURES", OsdiNature, &library->natures, &t->natures);
    EXPORTED("OSDI_DISCIPLINES", OsdiDiscipline, &library->disciplines, &t->disciplines);
    EXPORTED("OSDI_ATTRIBUTES", OsdiAttribute, &library->attributes, &t->attributes);
#undef EXPORTED
    for (uint32_t i = 0; i < t->limit_functions; ++i)
        CHECK(text(v, library->limit_table[i].name, "OSDI_LIM_TABLE.name", NULL));
    for (uint32_t i = 0; i < t->natures; ++i) {
        const OsdiNature *nature = library->natures + i;
        CHECK(text(v, nature->name, "OSDI_NATURES.name", NULL));
        if (!valid_nature_reference((OsdiNatureRef){nature->parent_type, nature->parent}, t)
            || !nature_index(nature->ddt, t->natures) || !nature_index(nature->idt, t->natures)
            || !attribute_range(nature->attr_start, nature->num_attr, t->attributes))
            return malformed(v, "OSDI_NATURES", "Nature refers to an absent description");
    }
    for (uint32_t i = 0; i < t->disciplines; ++i) {
        const OsdiDiscipline *discipline = library->disciplines + i;
        CHECK(text(v, discipline->name, "OSDI_DISCIPLINES.name", NULL));
        uint64_t count = (uint64_t)discipline->num_flow_attr + discipline->num_potential_attr + discipline->num_user_attr;
        if (!nature_index(discipline->flow, t->natures) || !nature_index(discipline->potential, t->natures)
            || discipline->domain > DOMAIN_CONTINUOUS || !attribute_range(discipline->attr_start, count, t->attributes))
            return malformed(v, "OSDI_DISCIPLINES", "Discipline has an unknown domain or refers to an absent description");
    }
    for (uint32_t i = 0; i < t->attributes; ++i) {
        const OsdiAttribute *attribute = library->attributes + i;
        CHECK(text(v, attribute->name, "OSDI_ATTRIBUTES.name", NULL));
        if (attribute->value_type > ATTR_TYPE_REAL) return malformed(v, "OSDI_ATTRIBUTES", "Unknown attribute type");
        if (attribute->value_type == ATTR_TYPE_STR) CHECK(text(v, attribute->value.string, "OSDI_ATTRIBUTES.value", NULL));
    }
    return CS_OSDI_SUCCESS;
}

static const cs_osdi_limit_function *matching_function(const OsdiLimFunction *entry,
        const cs_osdi_limit_function *functions, uint32_t count) {
    size_t length = strlen(entry->name);
    for (uint32_t i = 0; i < count; ++i)
        if (functions[i].argument_count == entry->num_args && functions[i].name.length == length
            && !memcmp(functions[i].name.data, entry->name, length)) return functions + i;
    return NULL;
}

/* Loads of one kept file share the image and its table. The process-wide lock makes the
 * comparison and the writes one step, so no load sees a partial set, and a refused load
 * changes nothing. Generated code reads an entry only for a limiting request, which needs
 * an owner that completed this step. */
static int32_t bind_limit_functions(cs_osdi_library *library, const cs_osdi_limit_function *functions,
                                    uint32_t count, cs_osdi_error *error) {
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    if (!count) return CS_OSDI_SUCCESS;
    if (!functions) return failure(error, CS_OSDI_INVALID_ARGUMENT, UINT32_MAX, "limit_functions", "Limit functions are null");
    for (uint32_t i = 0; i < count; ++i)
        if (!functions[i].address || !functions[i].name.data || !functions[i].name.length)
            return failure(error, CS_OSDI_INVALID_ARGUMENT, UINT32_MAX, "limit_functions", "A limit function needs a name and an address");
    int32_t status = CS_OSDI_SUCCESS;
    if (pthread_mutex_lock(&lock))
        return failure(error, CS_OSDI_OPEN_FAILED, UINT32_MAX, "limit_functions", "Limit-table lock is unavailable");
    for (uint32_t i = 0; !status && i < library->tables.limit_functions; ++i) {
        OsdiLimFunction *entry = library->limit_table + i;
        const cs_osdi_limit_function *function = matching_function(entry, functions, count);
        if (!function)
            status = failure(error, CS_OSDI_LIMIT_FUNCTION_UNAVAILABLE, UINT32_MAX, "limit_functions",
                "No function %.120s with %u arguments was supplied", entry->name, entry->num_args);
        else if (entry->func_ptr && entry->func_ptr != function->address)
            status = failure(error, CS_OSDI_LIMIT_FUNCTION_CONFLICT, UINT32_MAX, "limit_functions",
                "The shared image already uses another function %.120s", entry->name);
    }
    for (uint32_t i = 0; !status && i < library->tables.limit_functions; ++i) {
        OsdiLimFunction *entry = library->limit_table + i;
        if (!entry->func_ptr) entry->func_ptr = (void *)matching_function(entry, functions, count)->address;
    }
    pthread_mutex_unlock(&lock);
    if (!status) library->limit_functions_supplied = 1;
    return status;
}

static uint32_t big32(const unsigned char *bytes) {
    return (uint32_t)bytes[0] << 24 | (uint32_t)bytes[1] << 16 | (uint32_t)bytes[2] << 8 | bytes[3];
}
static uint64_t big64(const unsigned char *bytes) { return (uint64_t)big32(bytes) << 32 | big32(bytes + 4); }

static int32_t inspect_header(struct mach_header_64 header, cs_osdi_error *error) {
    if (header.magic != MH_MAGIC_64 || header.cputype != CPU_TYPE_ARM64
        || (header.cpusubtype & ~CPU_SUBTYPE_MASK) != CPU_SUBTYPE_ARM64_ALL)
        return failure(error, CS_OSDI_WRONG_ARCHITECTURE, UINT32_MAX, "architecture", "A native arm64 Mach-O slice is required");
    if (header.filetype != MH_DYLIB && header.filetype != MH_BUNDLE)
        return failure(error, CS_OSDI_OPEN_FAILED, UINT32_MAX, "image", "Image is not a loadable dynamic library or bundle");
    return CS_OSDI_SUCCESS;
}

static int32_t inspect_image(const char *path, const cs_osdi_limits *limits, cs_osdi_error *error) {
    int fd = open(path, O_RDONLY);
    if (fd < 0) return failure(error, CS_OSDI_OPEN_FAILED, UINT32_MAX, "path", "%s", strerror(errno));
    struct stat st;
    /* One aligned local owns the initial read. Inspect a universal prefix
     * only after eight bytes and a native header only after a complete read. */
    struct mach_header_64 native;
    const unsigned char *header = (const unsigned char *)&native;
    ssize_t received;
    int32_t result;
    if (fstat(fd, &st) || st.st_size < 8 || (received = pread(fd, &native, sizeof(native), 0)) < 8) {
        result = failure(error, CS_OSDI_OPEN_FAILED, UINT32_MAX, "image", "Image header is unavailable");
    } else if (big32(header) == FAT_MAGIC || big32(header) == FAT_MAGIC_64) {
        uint32_t count = big32(header + 4);
        uint64_t entry_size = big32(header) == FAT_MAGIC ? sizeof(struct fat_arch) : sizeof(struct fat_arch_64);
        uint64_t bytes = (uint64_t)count * entry_size;
        if (bytes > limits->maximum_metadata_bytes || bytes > (uint64_t)st.st_size - 8) {
            result = failure(error, CS_OSDI_RESOURCE_LIMIT, UINT32_MAX, "fat_arch", "Universal architecture table exceeds image or metadata budget");
        } else {
            result = failure(error, CS_OSDI_WRONG_ARCHITECTURE, UINT32_MAX, "architecture", "Universal image has no native arm64 slice");
            for (uint32_t i = 0; i < count; ++i) {
                unsigned char entry[sizeof(struct fat_arch_64)];
                if (pread(fd, entry, (size_t)entry_size, (off_t)(8 + (uint64_t)i * entry_size)) != (ssize_t)entry_size) {
                    result = failure(error, CS_OSDI_OPEN_FAILED, UINT32_MAX, "fat_arch", "Truncated architecture entry"); break;
                }
                if (big32(entry) != CPU_TYPE_ARM64 || (big32(entry + 4) & ~CPU_SUBTYPE_MASK) != CPU_SUBTYPE_ARM64_ALL) continue;
                uint64_t offset = entry_size == sizeof(struct fat_arch) ? big32(entry + 8) : big64(entry + 8);
                uint64_t size = entry_size == sizeof(struct fat_arch) ? big32(entry + 12) : big64(entry + 16);
                if (offset > (uint64_t)st.st_size || size > (uint64_t)st.st_size - offset)
                    result = failure(error, CS_OSDI_OPEN_FAILED, UINT32_MAX, "fat_arch", "Architecture slice exceeds image");
                else if (size < sizeof(native) || pread(fd, &native, sizeof(native), (off_t)offset) != sizeof(native))
                    result = failure(error, CS_OSDI_OPEN_FAILED, UINT32_MAX, "image", "Truncated Mach-O header");
                else result = inspect_header(native, error);
                break;
            }
        }
    } else if (st.st_size < (off_t)sizeof(native) || received != sizeof(native)) {
        result = failure(error, CS_OSDI_OPEN_FAILED, UINT32_MAX, "image", "Truncated Mach-O header");
    } else result = inspect_header(native, error);
    if (close(fd) && result == CS_OSDI_SUCCESS)
        result = failure(error, CS_OSDI_OPEN_FAILED, UINT32_MAX, "path", "Image inspection close failed: %s", strerror(errno));
    return result;
}
#endif

int32_t cs_osdi_open(const char *path, const cs_osdi_limits *limits,
                     const cs_osdi_limit_function *functions, uint32_t function_count,
                     cs_osdi_library **out_library, cs_osdi_error *error) {
    if (error) memset(error, 0, sizeof(*error));
    if (out_library) *out_library = NULL;
    if (!path || !limits || !out_library)
        return failure(error, CS_OSDI_INVALID_ARGUMENT, UINT32_MAX, "arguments", "Path, limits and owner output are required");
#if defined(__APPLE__) && defined(__aarch64__)
    int32_t status = inspect_image(path, limits, error);
    if (status) return status;
    cs_osdi_library *library = calloc(1, sizeof(*library));
    if (!library) return failure(error, CS_OSDI_ALLOCATION_FAILED, UINT32_MAX, "owner", "Owner allocation failed");
    library->handle = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!library->handle) {
        status = failure(error, CS_OSDI_OPEN_FAILED, UINT32_MAX, "dlopen", "%s", dlerror());
        free(library); return status;
    }
    const uint32_t *major = dlsym(library->handle, "OSDI_VERSION_MAJOR");
    const uint32_t *minor = dlsym(library->handle, "OSDI_VERSION_MINOR");
    const uint32_t *count = dlsym(library->handle, "OSDI_NUM_DESCRIPTORS");
    const uint32_t *stride = dlsym(library->handle, "OSDI_DESCRIPTOR_SIZE");
    library->descriptors = dlsym(library->handle, "OSDI_DESCRIPTORS");
    if (!major || !minor || !count || !stride || !library->descriptors) {
        status = failure(error, CS_OSDI_MISSING_SYMBOL, UINT32_MAX, "symbols", "Required OSDI export is missing"); goto failed;
    }
    if ((uintptr_t)major % _Alignof(uint32_t) || (uintptr_t)minor % _Alignof(uint32_t)
        || (uintptr_t)count % _Alignof(uint32_t) || (uintptr_t)stride % _Alignof(uint32_t)) {
        status = failure(error, CS_OSDI_INCOMPATIBLE_ABI, UINT32_MAX, "symbols", "OSDI scalar export is misaligned"); goto failed;
    }
    if (*major != 0 || *minor != 4 || *stride < sizeof(OsdiDescriptor) || *stride % _Alignof(OsdiDescriptor)
        || (uintptr_t)library->descriptors % _Alignof(OsdiDescriptor)) {
        status = failure(error, CS_OSDI_INCOMPATIBLE_ABI, UINT32_MAX, "version_or_stride", "Expected aligned OSDI 0.4 descriptors with sufficient exported stride"); goto failed;
    }
    library->count = *count;
    library->stride = *stride;
    if (*count > limits->maximum_descriptors) {
        status = failure(error, CS_OSDI_RESOURCE_LIMIT, UINT32_MAX, "descriptor_count", "Descriptor count exceeds budget"); goto failed;
    }
    cs_validation validation = {limits->maximum_metadata_bytes, limits->maximum_storage_bytes, UINT32_MAX, error};
    status = table(&validation, library->descriptors, *count, *stride, _Alignof(OsdiDescriptor), "descriptors");
    if (status) goto failed;
    status = validate_tables(&validation, library);
    if (status) goto failed;
    status = consume(&validation, (uint64_t)*count * sizeof(cs_osdi_descriptor_info_record), "inspection_records");
    if (status) goto failed;
    if (*count) {
        library->information = calloc(*count, sizeof(*library->information));
        if (!library->information) { status = failure(error, CS_OSDI_ALLOCATION_FAILED, UINT32_MAX, "inspection_records", "Inspection allocation failed"); goto failed; }
    }
    for (uint32_t i = 0; i < *count; ++i) {
        validation.index = i;
        const OsdiDescriptor *descriptor = (const OsdiDescriptor *)(library->descriptors + (uint64_t)i * *stride);
        status = validate_descriptor(&validation, descriptor, &library->tables, library->information + i);
        if (status) goto failed;
    }
    status = bind_limit_functions(library, functions, function_count, error);
    if (status) goto failed;
    library->validated = 1;
    *out_library = library;
    return CS_OSDI_SUCCESS;
failed:
    if (dlclose(library->handle)) {
        const char *secondary = dlerror();
        if (error) snprintf(error->cleanup_detail, sizeof(error->cleanup_detail), "%s", secondary ? secondary : "dlclose failed");
        *out_library = library;
        return CS_OSDI_CLOSE_FAILED;
    }
    free(library->information); free(library);
    return status;
#else
    (void)functions; (void)function_count;
    return failure(error, CS_OSDI_UNSUPPORTED_HOST, UINT32_MAX, "host", "Only macOS arm64 is qualified");
#endif
}

int32_t cs_osdi_close(cs_osdi_library *library, cs_osdi_error *error) {
    if (error) memset(error, 0, sizeof(*error));
    if (!library) return failure(error, CS_OSDI_INVALID_ARGUMENT, UINT32_MAX, "owner", "Owner is null");
#if defined(__APPLE__) && defined(__aarch64__)
    if (dlclose(library->handle)) {
        const char *detail = dlerror();
        return failure(error, CS_OSDI_CLOSE_FAILED, UINT32_MAX, "dlclose", "%s", detail ? detail : "dlclose failed");
    }
    free(library->information); free(library);
    return CS_OSDI_SUCCESS;
#else
    return failure(error, CS_OSDI_UNSUPPORTED_HOST, UINT32_MAX, "host", "Only macOS arm64 is qualified");
#endif
}

uint32_t cs_osdi_descriptor_count(const cs_osdi_library *library) { return library && library->validated ? library->count : 0; }
uint64_t cs_osdi_descriptor_stride(const cs_osdi_library *library) { return library && library->validated ? library->stride : 0; }
int32_t cs_osdi_descriptor_info(const cs_osdi_library *library, uint32_t index,
                               cs_osdi_descriptor_info_record *out_info, cs_osdi_error *error) {
    if (error) memset(error, 0, sizeof(*error));
    if (!library || !out_info || !library->validated)
        return failure(error, CS_OSDI_INVALID_ARGUMENT, UINT32_MAX, "owner", "A validated owner and output are required");
    if (index >= library->count)
        return failure(error, CS_OSDI_DESCRIPTOR_INDEX_OUT_OF_RANGE, index, "descriptor_index", "Descriptor index is out of range");
    *out_info = library->information[index];
    return CS_OSDI_SUCCESS;
}
int cs_osdi_limiting_available(const cs_osdi_library *library) {
    return !library->tables.limit_functions || library->limit_functions_supplied;
}
static cs_osdi_string_view view(const char *string) { return (cs_osdi_string_view){string, (uint64_t)strlen(string)}; }
void cs_osdi_library_tables_info(const cs_osdi_library *library, cs_osdi_library_tables *out) {
    if (out) *out = library && library->validated ? library->tables : (cs_osdi_library_tables){0};
}
/* Refuses an absent entry, output or validated owner. */
static int32_t entry_status(const cs_osdi_library *library, const void *out, uint32_t index, uint32_t count, cs_osdi_error *error) {
    if (error) memset(error, 0, sizeof(*error));
    if (!library || !library->validated || !out || index >= count)
        return failure(error, CS_OSDI_INVALID_ARGUMENT, UINT32_MAX, "table", "A validated owner, an output and an existing entry are required");
    return CS_OSDI_SUCCESS;
}
int32_t cs_osdi_limit_function_at(const cs_osdi_library *library, uint32_t index,
                                 cs_osdi_limit_function_info *out, cs_osdi_error *error) {
    int32_t status = entry_status(library, out, index, library ? library->tables.limit_functions : 0, error);
    if (!status) *out = (cs_osdi_limit_function_info){view(library->limit_table[index].name), library->limit_table[index].num_args};
    return status;
}
int32_t cs_osdi_nature_at(const cs_osdi_library *library, uint32_t index, cs_osdi_nature_record *out, cs_osdi_error *error) {
    int32_t status = entry_status(library, out, index, library ? library->tables.natures : 0, error);
    if (status) return status;
    const OsdiNature *n = library->natures + index;
    *out = (cs_osdi_nature_record){view(n->name), n->parent_type, n->parent, n->ddt, n->idt, n->attr_start, n->num_attr};
    return CS_OSDI_SUCCESS;
}
int32_t cs_osdi_discipline_at(const cs_osdi_library *library, uint32_t index, cs_osdi_discipline_record *out, cs_osdi_error *error) {
    int32_t status = entry_status(library, out, index, library ? library->tables.disciplines : 0, error);
    if (status) return status;
    const OsdiDiscipline *d = library->disciplines + index;
    *out = (cs_osdi_discipline_record){view(d->name), d->flow, d->potential, d->domain, d->attr_start,
        d->num_flow_attr, d->num_potential_attr, d->num_user_attr};
    return CS_OSDI_SUCCESS;
}
int32_t cs_osdi_attribute_at(const cs_osdi_library *library, uint32_t index, cs_osdi_string_view *out_name,
                             cs_osdi_value *out, cs_osdi_error *error) {
    int32_t status = entry_status(library, out_name ? out : NULL, index, library ? library->tables.attributes : 0, error);
    if (status) return status;
    const OsdiAttribute *a = library->attributes + index;
    *out_name = view(a->name); *out = (cs_osdi_value){0};
    switch (a->value_type) {
    case ATTR_TYPE_STR: out->value_type = PARA_TY_STR; out->string_value = view(a->value.string); break;
    case ATTR_TYPE_INT: out->value_type = PARA_TY_INT; out->integer_value = a->value.integer; break;
    default: out->value_type = PARA_TY_REAL; out->real_value = a->value.real; break;
    }
    return CS_OSDI_SUCCESS;
}
void *cs_osdi_allocate_zeroed(uint64_t bytes) { return bytes && bytes <= SIZE_MAX ? calloc(1, (size_t)bytes) : NULL; }
void cs_osdi_free(void *storage) { free(storage); }

/* Internal borrows are protected by the caller's library/evaluator lease. */
int32_t cs_osdi_borrow_descriptor(const cs_osdi_library *library, uint32_t index,
                                 const OsdiDescriptor **out, cs_osdi_error *error) {
    if (!library || !library->validated || !out)
        return failure(error, CS_OSDI_INVALID_ARGUMENT, UINT32_MAX, "owner", "A validated owner and descriptor output are required");
    if (index >= library->count)
        return failure(error, CS_OSDI_DESCRIPTOR_INDEX_OUT_OF_RANGE, index, "descriptor_index", "Descriptor index is out of range");
    *out = (const OsdiDescriptor *)(library->descriptors + (uint64_t)index * library->stride);
    return CS_OSDI_SUCCESS;
}
int32_t cs_osdi_bind_logger(cs_osdi_library *library,
                            void (*logger)(void *, const char *, uint32_t), cs_osdi_error *error) {
#if defined(__APPLE__) && defined(__aarch64__)
    if (!library || !library->validated || !logger)
        return failure(error, CS_OSDI_INVALID_ARGUMENT, UINT32_MAX, "owner", "A validated owner and logger are required");
    void (**slot)(void *, const char *, uint32_t) = dlsym(library->handle, "osdi_log");
    if (!slot || (uintptr_t)slot % _Alignof(void *))
        return failure(error, CS_OSDI_MISSING_SYMBOL, UINT32_MAX, "osdi_log", "A writable native logger slot is required for execution");
    /* Evaluators share this slot. Write it once, so that no write can overlap a callback of another evaluator:
     * every evaluator binds the logger before its first callback. */
    void (*previous)(void *, const char *, uint32_t) = __atomic_load_n(slot, __ATOMIC_ACQUIRE);
    while (previous != logger
           && !__atomic_compare_exchange_n(slot, &previous, logger, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {}
    return CS_OSDI_SUCCESS;
#else
    (void)library; (void)logger;
    return failure(error, CS_OSDI_UNSUPPORTED_HOST, UINT32_MAX, "host", "Only macOS arm64 is qualified");
#endif
}

int32_t cs_osdi_precision_program_view(cs_osdi_library *library, uint32_t index,
    uint64_t maximum_bytes, const unsigned char **program, uint64_t *bytes, cs_osdi_error *error) {
    if (program) *program = NULL;
    if (bytes) *bytes = 0;
    if (!library || !library->validated || !program || !bytes || index >= library->count)
        return failure(error, CS_OSDI_INVALID_ARGUMENT, index, "precision", "Invalid program request");
#if defined(__APPLE__) && defined(__aarch64__)
    const uint32_t *count = dlsym(library->handle, "OSDI_PRECISION_V1_COUNT");
    const CSOsdiPrecisionExportV1 *records = dlsym(library->handle, "OSDI_PRECISION_V1");
    if (!count || !records)
        return failure(error, CS_OSDI_UNSUPPORTED_FEATURE, index, "precision", "Optional precision export is absent");
    if ((uintptr_t)count % _Alignof(uint32_t) || (uintptr_t)records % _Alignof(CSOsdiPrecisionExportV1)
        || *count > library->count)
        return failure(error, CS_OSDI_MALFORMED_DESCRIPTOR, index, "precision", "Invalid precision export table");
    const CSOsdiPrecisionExportV1 *selected = NULL;
    for (uint32_t i = 0; i < *count; ++i) {
        const CSOsdiPrecisionExportV1 *record = &records[i];
        if (record->version != 1 || record->record_bytes != sizeof(*record) || record->reserved
            || record->descriptor_index >= library->count)
            return failure(error, CS_OSDI_MALFORMED_DESCRIPTOR, index, "precision", "Invalid precision export record");
        if (record->descriptor_index == index) {
            if (selected) return failure(error, CS_OSDI_MALFORMED_DESCRIPTOR, index, "precision", "Duplicate precision descriptor");
            selected = record;
        }
    }
    if (!selected) return failure(error, CS_OSDI_UNSUPPORTED_FEATURE, index, "precision", "Descriptor has no precision program");
    if (!selected->program || selected->program_bytes < sizeof(CSOsdiPrecisionProgramHeader)
        || selected->program_bytes > maximum_bytes || selected->program_bytes > SIZE_MAX
        || selected->program_bytes > UINTPTR_MAX - (uintptr_t)selected->program)
        return failure(error, CS_OSDI_RESOURCE_LIMIT, index, "precision", "Invalid or oversized precision program");
    *program = selected->program; *bytes = selected->program_bytes;
    return 0;
#else
    (void)maximum_bytes;
    return failure(error, CS_OSDI_UNSUPPORTED_HOST, index, "precision", "Precision requires native Apple arm64");
#endif
}
