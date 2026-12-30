/* The direct callbacks of one model, without the SDK, as the reference of PRF-1. */
#include "DirectABI.h"
#include "osdi_0_4.h"
#include <dlfcn.h>
#include <malloc/malloc.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

struct direct_model {
    void *library, *model, *instance;
    const OsdiDescriptor *descriptor;
    double *solve, *previous, *next, *resistive, *reactive;
    uint32_t active;
    OsdiSimParas parameters;
};

static void log_message(void *handle, const char *message, uint32_t level) {
    (void)handle;
    if (message && !(level & LOG_FMT_ERR)) free((void *)message);
}
static uint32_t root(const uint32_t *parent, uint32_t index) { while (parent[index] != index) index = parent[index]; return index; }

direct_model *direct_open(const char *path, double temperature) {
    static char *names[] = {NULL}; static double values[] = {0};
    direct_model *m = calloc(1, sizeof(*m));
    if (!m) return NULL;
    m->library = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!m->library) { free(m); return NULL; }
    const OsdiDescriptor *d = m->descriptor = dlsym(m->library, "OSDI_DESCRIPTORS");
    void (**logger)(void *, const char *, uint32_t) = dlsym(m->library, "osdi_log");
    if (!d) { direct_close(m); return NULL; }
    if (logger) *logger = log_message;
    uint32_t n = d->num_nodes, entries = d->num_jacobian_entries;
    m->model = calloc(1, d->model_size); m->instance = calloc(1, d->instance_size);
    m->solve = calloc(n + 1, sizeof(double)); m->previous = calloc(d->num_states + 1, sizeof(double));
    m->next = calloc(d->num_states + 1, sizeof(double));
    m->resistive = calloc(entries + 1, sizeof(double)); m->reactive = calloc(entries + 1, sizeof(double));
    uint32_t *parent = malloc((n + 1) * sizeof(uint32_t)), *slot = calloc(n + 1, sizeof(uint32_t));
    if (!m->model || !m->instance || !m->solve || !m->previous || !m->next || !m->resistive || !m->reactive || !parent || !slot) {
        free(parent); free(slot); direct_close(m); return NULL;
    }
    m->parameters = (OsdiSimParas){names, values, names, names};
    OsdiInitInfo info = {0};
    d->setup_model(NULL, m->model, &m->parameters, &info);
    if (!info.num_errors) d->setup_instance(NULL, m->instance, m->model, temperature, d->num_terminals, &m->parameters, &info);
    if (info.num_errors || info.flags) { free(parent); free(slot); direct_close(m); return NULL; }
    /* Collapse with the lowest node as the root and ground (n) as the highest priority. */
    for (uint32_t i = 0; i <= n; ++i) parent[i] = i;
    const bool *collapsed = (const bool *)((char *)m->instance + d->collapsed_offset);
    for (uint32_t i = 0; i < d->num_collapsible; ++i) if (collapsed[i]) {
        uint32_t a = root(parent, d->collapsible[i].node_1);
        uint32_t b = root(parent, d->collapsible[i].node_2 == UINT32_MAX ? n : d->collapsible[i].node_2);
        if (a == n) parent[b] = n; else if (b == n) parent[a] = n; else if (a < b) parent[b] = a; else parent[a] = b;
    }
    uint32_t *map = (uint32_t *)((char *)m->instance + d->node_mapping_offset);
    for (uint32_t i = 0; i < n; ++i) if (root(parent, i) == i) slot[i] = ++m->active;
    for (uint32_t i = 0; i < n; ++i) { uint32_t r = root(parent, i); map[i] = r == n ? 0 : slot[r]; }
    free(parent); free(slot);
    double **pointers = (double **)((char *)m->instance + d->jacobian_ptr_resist_offset);
    for (uint32_t i = 0; i < entries; ++i) {
        pointers[i] = m->resistive + i;
        uint32_t offset = d->jacobian_entries[i].react_ptr_off;
        if (offset != UINT32_MAX) *(double **)((char *)m->instance + offset) = m->reactive + i;
    }
    uint32_t *state = (uint32_t *)((char *)m->instance + d->state_idx_off);
    for (uint32_t i = 0; i < d->num_states; ++i) state[i] = i;
    return m;
}
uint32_t direct_unknowns(const direct_model *m) { return m->active; }

double direct_run(direct_model *m, const double *unknowns, uint32_t count) {
    const OsdiDescriptor *d = m->descriptor;
    OsdiSimInfo info = {.paras = m->parameters, .prev_solve = m->solve, .prev_state = m->previous, .next_state = m->next,
        .flags = CALC_RESIST_RESIDUAL | CALC_REACT_RESIDUAL | CALC_RESIST_JACOBIAN | CALC_REACT_JACOBIAN | ANALYSIS_TRAN};
    uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    for (uint32_t k = 0; k < count; ++k) {
        memcpy(m->solve + 1, unknowns, m->active * sizeof(double));
        m->solve[1] += (k & 7) * 1e-6;
        /* The load functions add to their destinations, so every caller must clear them. */
        memset(m->resistive, 0, d->num_jacobian_entries * sizeof(double));
        memset(m->reactive, 0, d->num_jacobian_entries * sizeof(double));
        d->eval(NULL, m->instance, m->model, &info);
        d->load_jacobian_resist(m->instance, m->model);
        d->load_jacobian_react(m->instance, m->model, 1);
    }
    return (double)(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / count;
}
double direct_residual(const direct_model *m, uint32_t node) {
    uint32_t offset = m->descriptor->nodes[node].resist_residual_off;
    return offset == UINT32_MAX ? 0 : *(double *)((char *)m->instance + offset);
}
void direct_close(direct_model *m) {
    if (!m) return;
    free(m->model); free(m->instance); free(m->solve); free(m->previous); free(m->next); free(m->resistive); free(m->reactive);
    dlclose(m->library); free(m);
}

/* libmalloc calls this hook for every allocation and deallocation, also for those that a
 * later deallocation balances. Bit 1 of the type marks an allocation. */
typedef void (*allocation_hook)(uint32_t type, uintptr_t a, uintptr_t b, uintptr_t c, uintptr_t result, uint32_t skip);
extern allocation_hook malloc_logger;
static _Atomic uint64_t allocations;
static void count_allocation(uint32_t type, uintptr_t a, uintptr_t b, uintptr_t c, uintptr_t result, uint32_t skip) {
    (void)a; (void)b; (void)c; (void)result; (void)skip;
    if (type & 2) atomic_fetch_add_explicit(&allocations, 1, memory_order_relaxed);
}
void allocation_count_start(void) { atomic_store(&allocations, 0); malloc_logger = count_allocation; }
uint64_t allocation_count_stop(void) { malloc_logger = NULL; return atomic_load(&allocations); }
