# Arena

## Purpose and Scope
Own the sole-process GMP allocator and fixed resident arena. Parent: [OSDIPrecisionWorker](../DESIGN.md). No children.

## Responsibilities and Boundaries
Aligned blocks split, merge and reallocate inside one admitted region; exhaustion exits 80 and invariant failure exits 81. GMP hooks never return NULL or longjmp.

## Related Designs
| Design | Relationship | Contract Used | Summary | Cautions |
|---|---|---|---|---|
| [OSDIPrecisionWorker](../DESIGN.md) | parent | Isolated precision execution | Owns composition and resource contract | Failure never changes accepted circuit state |

## Architecture
```text
GMP hooks -> checked arena blocks -> fixed reserved bytes
```

## Contracts and Invariants
Aligned blocks split, merge and reallocate inside one admitted region; exhaustion exits 80 and invariant failure exits 81. GMP hooks never return NULL or longjmp.

## Verification and Change Impact
Forced cold and MPFR-internal exhaustion tests establish failure isolation; sanitizer tests cover alignment, splitting/coalescing and copies. Tests: [verification tools](../../../Tools/OSDIPrecisionVerification/DESIGN.md). Changes require the parent contract and affected runtime/compiler boundaries to remain consistent.

Cold phi validation can request a synchronous temporary reservation. A missed
reservation returns a distinct unavailable result without allocation. A
successful reservation uses the same aligned first-fit blocks and counters
as ordinary allocation. Release and coalescing precede return on either
validation outcome. The visitor cannot retain the pointer, allocate, exit
nonlocally or reenter the arena. The later phi staging array is at least as
large and allocated after all cold visits. No request uses this operation.
